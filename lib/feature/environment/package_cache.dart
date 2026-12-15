import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:archive/archive_io.dart' hide ZLibDecoder;
import 'package:crypto/crypto.dart';

typedef Download = Future<void> Function(Package, File, TaskContext);

class PackageCache {
  PackageCache(this.paths, {this.download = downloadHttps});
  final PortablePaths paths;
  final Download download;

  String _entry(Package package) =>
      'cache/downloads/${package.key}/${package.filename}';

  File file(Package package) => File(paths.inside(_entry(package)));

  Future<void> revalidate(Package package) async {
    if (!await _matches(file(package).path, package)) {
      throw StateError(
        'Cached package changed after verification. Retry the download.',
      );
    }
  }

  Future<File> obtain(
    Package package,
    TaskContext context, {
    File? local,
  }) async {
    final uri = Uri.parse(package.url);
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(package.sha256) ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        package.bytes <= 0 ||
        !RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]+$').hasMatch(package.filename)) {
      throw const FormatException('Untrusted dependency definition.');
    }
    final cached = file(package);
    final name = package.filename;
    context.log('${package.url}\nSHA-256 ${package.sha256}');
    if (local == null && await cached.exists()) {
      context.step('Checking cached $name');
      if (await _matches(cached.path, package)) {
        context.check();
        context.log('Verified cached copy');
        return cached;
      }
      context.check();
      // A failed download never becomes an installable cache entry.
      await file(package).delete();
      context.log('Invalid cached digest. Reacquiring $name.');
    }
    await cached.parent.create(recursive: true);
    final temp = '${_entry(package)}.${context.task.id}.part';
    final partial = File(paths.inside(temp));
    await partial.create(exclusive: true);
    try {
      context.check();
      if (local != null) {
        context.step('Reading local $name');
        await _receive(local.openRead(), partial, package, context);
      } else {
        context.step('Downloading $name');
        await download(package, partial, context);
      }
      context.step('Verifying SHA-256 · $name');
      if (!await _matches(paths.inside(temp), package)) {
        throw StateError(
          'SHA-256 or size mismatch for $name. Check the source and retry.',
        );
      }
      context.check();
      return await partial.rename(file(package).path);
    } finally {
      if (await File(paths.inside(temp)).exists()) await partial.delete();
    }
  }

  static Future<bool> _matches(String path, Package package) =>
      Isolate.run(() async {
        final file = File(path);
        return await file.length() == package.bytes &&
            (await sha256.bind(file.openRead()).first).toString() ==
                package.sha256;
      });

  static Future<void> _receive(
    Stream<List<int>> input,
    File output,
    Package package,
    TaskContext context,
  ) async {
    final handle = await output.open(mode: FileMode.write);
    try {
      var count = 0;
      await for (final chunk in input.timeout(const Duration(seconds: 30))) {
        context.check();
        count += chunk.length;
        if (count > package.bytes) {
          throw StateError('Download exceeds expected size.');
        }
        await handle.writeFrom(chunk);
        context.progress(count, package.bytes);
      }
      await handle.flush();
    } finally {
      await handle.close();
    }
  }

  static Future<void> downloadHttps(
    Package package,
    File output,
    TaskContext context,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..autoUncompress = false;
    context.abort = () => client.close(force: true);
    try {
      var url = Uri.parse(package.url);
      for (var hop = 0; hop < 6; hop++) {
        context.check();
        final request = await client.getUrl(url);
        request.followRedirects = false;
        final response = await request.close().timeout(
          const Duration(seconds: 30),
        );
        if (response.isRedirect) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null) throw StateError('Missing redirect location.');
          final next = url.resolve(location);
          final host = next.host;
          final origin = Uri.parse(package.url).host;
          if (next.scheme != 'https' ||
              next.port != 443 ||
              next.userInfo.isNotEmpty ||
              !(host == origin ||
                  (origin == 'github.com' &&
                      host == 'release-assets.githubusercontent.com') ||
                  (origin == 'downloads.sourceforge.net' &&
                      host.endsWith('.dl.sourceforge.net')))) {
            throw StateError('Unapproved download redirect. Check the source.');
          }
          url = next;
          await response.listen(null).cancel();
          continue;
        }
        if (response.statusCode != 200) {
          throw StateError(
            'HTTP ${response.statusCode} from ${url.host}. Retry or use a local file.',
          );
        }
        await _receive(response, output, package, context);
        return;
      }
      throw StateError('Too many redirects.');
    } finally {
      context.abort = null;
      client.close(force: true);
    }
  }
}

/// Inspect every file and ancestor before creating any output. A prebuilt
/// ZIP has no trusted digest. Never deserialize its launcher metadata.
typedef ZipSummary = ({int bytes, int files});

Future<ZipSummary> inspectZip(
  String filename,
  int maxBytes, {
  String? destination,
  bool prebuilt = false,
}) => Isolate.run(() {
  final stream = InputFileStream(filename);
  try {
    final dir = ZipDirectory()..read(stream);
    final headers = dir.fileHeaders;
    if (headers.isEmpty ||
        headers.length > 100000 ||
        headers.length != dir.totalCentralDirectoryEntries ||
        dir.numberOfThisDisk != 0) {
      throw const FormatException('Invalid or incomplete ZIP directory.');
    }
    final names = <String>{};
    final files = <String, ZipFileHeader>{};
    final folders = <String>{};
    final seen = <String, bool>{};
    var total = 0;
    for (final h in headers) {
      final path = h.filename
          .replaceAll(r'\', '/')
          .replaceFirst(RegExp(r'/$'), '');
      final type = (h.externalFileAttributes >> 16) & 0xf000;
      final folder =
          h.filename.endsWith('/') ||
          h.filename.endsWith(r'\') ||
          type == 0x4000;
      final parts = path.split('/');
      total += h.uncompressedSize;
      if (total > maxBytes ||
          h.uncompressedSize < 0 ||
          h.compressedSize < 0 ||
          ![0, 0x4000, 0x8000].contains(type) ||
          h.externalFileAttributes & 0x400 != 0 ||
          h.file?.filename != h.filename ||
          h.file!.flags & 1 != 0 ||
          h.generalPurposeBitFlag & 1 != 0 ||
          ![0, 8].contains(h.compressionMethod) ||
          (folder && h.uncompressedSize != 0) ||
          !names.add(path.toLowerCase()) ||
          parts.length > 96 ||
          parts.any(
            (part) =>
                part.isEmpty ||
                part.endsWith('.') ||
                part.endsWith(' ') ||
                (prebuilt && part.toLowerCase() == '.arcane') ||
                RegExp(
                  r'[\x00-\x1f:*?"<>|]|^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³]) *(\.|$)',
                  caseSensitive: false,
                ).hasMatch(part),
          )) {
        throw FormatException('Unsafe or unsupported ZIP entry', path);
      }
      var prefix = '';
      for (final (i, part) in parts.indexed) {
        prefix += prefix.isEmpty
            ? part.toLowerCase()
            : '/${part.toLowerCase()}';
        final isDir = i < parts.length - 1 || folder;
        if ((seen[prefix] ??= isDir) != isDir) {
          throw FormatException('ZIP path collision', path);
        }
      }
      if (folder) {
        folders.add(path);
      } else {
        files[path] = h;
      }
    }
    if (files.isEmpty) throw const FormatException('Empty ZIP.');
    if (destination != null) {
      final paths = PortablePaths(destination);
      for (final name in folders) {
        Directory(paths.inside(name)).createSync(recursive: true);
      }
      for (final file in files.entries) {
        final h = file.value;
        final output = File(paths.inside(file.key));
        output.parent.createSync(recursive: true);
        output.createSync(exclusive: true);
        final sink = _ZipOutput(output.openSync(mode: FileMode.writeOnly), h);
        try {
          final input = h.file!.getStream(decompress: false);
          final writer = h.compressionMethod == 8
              ? ZLibDecoder(raw: true).startChunkedConversion(sink)
              : sink;
          while (!input.isEOS) {
            final bytes = input
                .readBytes(input.length.clamp(1, 65536))
                .toUint8List();
            if (bytes.isEmpty) throw const FormatException('Truncated ZIP.');
            writer.add(bytes);
          }
          writer.close();
          if (sink.count != h.uncompressedSize || sink.crc != h.crc32) {
            throw FormatException('ZIP checksum or size mismatch', file.key);
          }
        } finally {
          sink.file.closeSync();
        }
      }
    }
    return (bytes: total, files: files.length);
  } finally {
    stream.closeSync();
  }
});

class _ZipOutput implements Sink<List<int>> {
  _ZipOutput(this.file, this.header);
  final RandomAccessFile file;
  final ZipFileHeader header;
  int count = 0, crc = 0;
  @override
  void add(List<int> bytes) {
    count += bytes.length;
    if (count > header.uncompressedSize) {
      throw const FormatException('ZIP exceeds declared size.');
    }
    crc = getCrc32(bytes, crc);
    file.writeFromSync(bytes);
  }

  @override
  void close() {}
}

Future<void> unpackZip(
  String filename,
  String destination,
  int maxBytes,
) async {
  await inspectZip(filename, maxBytes, destination: destination);
}
