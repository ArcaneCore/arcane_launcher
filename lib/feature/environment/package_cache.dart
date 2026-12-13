import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:archive/archive_io.dart';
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

/// Only a digest-pinned ZIP is accepted by the installer. Validate the entire
/// directory before opening any output, including Windows aliases and ADS.
Future<void> unpackZip(String filename, String destination, int maxBytes) =>
    Isolate.run(() {
      final stream = InputFileStream(filename);
      try {
        final decoder = ZipDecoder();
        final archive = decoder.decodeStream(stream);
        if (archive.isEmpty ||
            archive.length > 100000 ||
            decoder.directory.fileHeaders.length != archive.length) {
          throw const FormatException('Invalid or duplicate ZIP entries.');
        }
        final seen = <String>{};
        final paths = PortablePaths(destination);
        var total = 0;
        final names = <String>[];
        for (final entry in archive) {
          final path = entry.name
              .replaceAll(r'\', '/')
              .replaceFirst(RegExp(r'/$'), '');
          total += entry.size;
          if (total > maxBytes ||
              entry.size < 0 ||
              entry.isSymbolicLink ||
              !seen.add(path.toLowerCase()) ||
              path
                  .split('/')
                  .any(
                    (part) =>
                        part.isEmpty ||
                        part.endsWith('.') ||
                        part.endsWith(' ') ||
                        RegExp(
                          r'[\x00-\x1f:*?"<>|]|^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
                          caseSensitive: false,
                        ).hasMatch(part),
                  )) {
            throw FormatException('Unsafe ZIP entry', path);
          }
          paths.inside(path);
          names.add(path);
        }
        for (final (i, entry) in archive.indexed) {
          final target = paths.inside(names[i]);
          if (entry.isDirectory) {
            Directory(target).createSync(recursive: true);
            continue;
          }
          final output = File(target);
          output.parent.createSync(recursive: true);
          output.createSync(exclusive: true);
          final sink = OutputFileStream(target, bufferSize: 32768);
          try {
            entry.writeContent(sink);
          } finally {
            sink.closeSync();
          }
          if (output.lengthSync() != entry.size) {
            throw FormatException('Truncated ZIP entry', entry.name);
          }
        }
      } finally {
        stream.closeSync();
      }
    });
