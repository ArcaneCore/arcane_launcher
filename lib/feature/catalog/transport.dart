import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/installation/checkout.dart';
import 'package:path/path.dart' as p;

import 'catalog.dart';
import 'manifest.dart';

typedef CatalogDownload = Future<List<int>> Function(
  Uri uri,
  int limit,
  TaskContext ctx,
);

class CatalogTransport {
  CatalogTransport(this.environment, {this.download = _download});
  final EnvironmentManager environment;
  final CatalogDownload download;

  static String normalize(SourceType type, String input, String ref) {
    final address = input.trim();
    if (type == SourceType.official) {
      if (address != catalogueUrl) {
        throw const FormatException('Invalid official source.');
      }
      return address;
    }
    if (type == SourceType.git) {
      if (ref.isEmpty) {
        throw const FormatException('Enter a branch or full commit.');
      }
      InstallSource.validateBranch(ref);
    } else if (ref.isNotEmpty || type == SourceType.bundled) {
      throw const FormatException('Invalid source type or revision.');
    }
    if (type == SourceType.local ||
        type == SourceType.git && p.isAbsolute(address)) {
      return PortablePaths.absolute(address);
    }
    final uri = catalogHttps(address);
    if (type == SourceType.https &&
        (uri.path.isEmpty || uri.path.endsWith('/'))) {
      return uri.resolve('catalog.yaml').toString();
    }
    return uri.toString();
  }

  Future<(CatalogSnapshot, String?)> fetch(
    SourceType type,
    String address,
    String ref,
    TaskContext ctx,
  ) async {
    ctx.step('Reading ${type.label} index');
    switch (type) {
      case SourceType.local:
        final root = PortablePaths(address);
        if (FileSystemEntity.typeSync(address, followLinks: false) !=
            FileSystemEntityType.directory) {
          throw StateError('Choose a local directory without links.');
        }
        final snapshot = await CatalogSnapshot.read((path, limit) async {
          final file = File(root.inside(path));
          if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
              FileSystemEntityType.file) {
            throw StateError('Missing catalog file · $path');
          }
          return _receive(file.openRead(), limit, ctx);
        });
        return (snapshot, null);
      case SourceType.git:
        return _git(address, ref, ctx);
      case SourceType.https:
      case SourceType.official:
        final index = Uri.parse(address);
        final snapshot = await CatalogSnapshot.read((path, limit) {
          ctx.check();
          final url = path == 'catalog.yaml' || type == SourceType.official
              ? index
              : index.resolve(path);
          return download(url, limit, ctx);
        }, official: type == SourceType.official);
        return (snapshot, null);
      case SourceType.bundled:
        throw StateError('The built-in catalog ships with Arcane.');
    }
  }

  static Future<List<int>> _receive(
    Stream<List<int>> stream,
    int limit,
    TaskContext ctx,
  ) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in stream.timeout(const Duration(seconds: 20))) {
      ctx.check();
      if (chunk.length + bytes.length > limit) {
        throw const FormatException('Catalog response exceeds the size limit.');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  static Future<List<int>> _download(
    Uri uri,
    int limit,
    TaskContext ctx,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    ctx.abort = () => client.close(force: true);
    try {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 25),
      );
      if (response.statusCode != 200 || response.contentLength > limit) {
        throw StateError(
          'Check ${uri.host} · HTTP ${response.statusCode} or oversized file.',
        );
      }
      return await _receive(response, limit, ctx);
    } finally {
      ctx.abort = null;
      client.close(force: true);
    }
  }

  /// Fetch into a disposable bare repository. No checkout, submodules, filters,
  /// or working-tree files. Only regular blobs from FETCH_HEAD are readable.
  Future<(CatalogSnapshot, String)> _git(
    String address,
    String ref,
    TaskContext ctx,
  ) async {
    final git = await environment.installer.tools.find(
      Component.git,
      ctx,
      selected: environment.preference(
        EnvironmentManager.shared,
        Component.git,
      ),
    );
    if (!git.ready) throw StateError('Check Git in Settings → Environment.');
    final paths = environment.store.paths;
    final name = 'cache/catalog/staging/${ctx.task.id}';
    final dir = Directory(paths.inside(name));
    if (dir.existsSync()) throw StateError('Staging directory in use.');
    await dir.create(recursive: true);
    Future<String> run(
      List<String> args, {
      BytesBuilder? output,
      int limit = 4096,
    }) => runTool(
      ctx,
      git.path,
      [
        '--no-optional-locks',
        '-c',
        'core.hooksPath=NUL',
        '-c',
        'protocol.allow=never',
        '-c',
        'protocol.${p.isAbsolute(address) ? "file" : "https"}.allow=always',
        '-c',
        'http.followRedirects=false',
        '-c',
        'credential.helper=',
        ...args,
      ],
      environment: const {
        'GIT_TERMINAL_PROMPT': '0',
        'GCM_INTERACTIVE': 'Never',
        'GIT_CONFIG_NOSYSTEM': '1',
        'GIT_CONFIG_GLOBAL': 'NUL',
        'GIT_NO_LAZY_FETCH': '1',
      },
      quiet: true,
      directory: dir.path,
      stdoutBytes: output,
      captureLimit: limit,
      timeout: const Duration(minutes: 2),
    );
    try {
      final pinned = RegExp(r'^[a-f0-9]{40}$').hasMatch(ref);
      await run(['init', '--bare', '--template=']);
      await run([
        'fetch',
        '--depth=1',
        '--no-tags',
        '--no-recurse-submodules',
        '--',
        address,
        pinned ? ref : 'refs/heads/$ref',
      ]);
      final commit = await run([
        'rev-parse',
        '--verify',
        'FETCH_HEAD^{commit}',
      ]);
      if (!RegExp(r'^[a-f0-9]{40}$').hasMatch(commit) ||
          pinned && ref != commit) {
        throw StateError('Unexpected Git revision.');
      }
      final snapshot = await CatalogSnapshot.read((path, limit) async {
        final info = await run(['ls-tree', '-l', commit, '--', path]);
        final match = RegExp(r'^100(644|755) blob ([a-f0-9]{40}) +(\d+)\t(.+)$')
            .firstMatch(info);
        if (match == null || match[4] != path || int.parse(match[3]!) > limit) {
          throw FormatException(
            'Missing, linked or oversized Git file · $path',
          );
        }
        final output = BytesBuilder(copy: false);
        await run(
          ['cat-file', 'blob', match[2]!],
          output: output,
          limit: limit,
        );
        return output.takeBytes();
      });
      return (snapshot, commit);
    } finally {
      await Directory(paths.inside(name)).delete(recursive: true);
    }
  }
}
