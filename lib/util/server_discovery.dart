import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/emulator/azeroth_core.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

class ServerDiscoveryResult {
  ServerDiscoveryResult(this.server);
  final ServerEntity server;
  final warnings = <String>[];
  final candidates = <String, List<String>>{};
  SourceEvidence source = SourceEvidence();
}

/// A bounded scan, with deterministic ranking independent of filesystem order.
/// Callers can reselect a candidate and recompute dependent config/log paths.
class ServerDiscovery {
  ServerDiscovery({AzerothCore? adapter}) : _adapter = adapter ?? AzerothCore();
  final AzerothCore _adapter;

  static const _excluded = {
    '.git',
    '.arcane',
    'build',
    'backup',
    'backups',
    'staging',
    'cache',
    'instances',
    'code',
    'modules',
    'node_modules',
    'data',
    'logs',
    'deps-portable',
  };
  static const _clients = [
    'wow.exe',
    'wow-64.exe',
    'wowclassic.exe',
    'wowclassic_retail.exe',
    'wow_beta.exe',
  ];
  static const _services = [
    'mysqld',
    'mysqld.exe',
    'authserver',
    'authserver.exe',
    'worldserver',
    'worldserver.exe',
    'authserver.conf',
    'authserver.conf.dist',
    'worldserver.conf',
    'worldserver.conf.dist',
  ];

  Future<ServerDiscoveryResult> discover({
    required String serverDir,
    required String clientDir,
    ServerEntity? mapped,
    Map<String, String> selected = const {},
    Iterable<String> otherRoots = const [],
  }) async {
    final root = serverDir.isEmpty ? '' : PortablePaths.absolute(serverDir);
    final server =
        mapped?.copyWith() ??
        ServerEntity(root: root, name: root.isEmpty ? '' : p.basename(root));
    final result = ServerDiscoveryResult(server);
    final warnings = result.warnings;
    final skip = otherRoots
        .where((s) => s.isNotEmpty)
        .map(PortablePaths.key)
        .toSet();

    Future<List<String>> scan(String dir, int depth, List<String> names) async {
      final hits = <String>[];
      Future<void> visit(Directory folder, int level) async {
        try {
          await for (final entity in folder.list(followLinks: false)) {
            final name = p.basename(entity.path).toLowerCase();
            if (entity is File && names.contains(name)) hits.add(entity.path);
            if (entity is! Directory ||
                level <= 1 ||
                _excluded.contains(name) ||
                name.startsWith('cmake-build-') ||
                name.startsWith('backup-') ||
                File(p.join(entity.path, '.arcane', 'instance.yaml'))
                    .existsSync() ||
                (skip.isNotEmpty &&
                    skip.contains(PortablePaths.key(entity.path)))) {
              continue;
            }
            await visit(entity, level - 1);
          }
        } on FileSystemException {
          warnings.add('Cannot inspect ${folder.path}');
        }
      }

      await visit(Directory(dir), depth);
      return hits;
    }

    String pick(
      String field,
      Iterable<String> hits,
      int Function(String) rank, {
      String? explicit,
    }) {
      final preferred =
          selected[field] ?? explicit ?? mapped?.paths[field] ?? '';
      final chosen =
          preferred.isNotEmpty &&
              !File(preferred).existsSync() &&
              hits.isNotEmpty
          ? ''
          : preferred;
      if (preferred != chosen) {
        warnings.add('Missing $preferred. Review the suggested replacement.');
      }
      final sorted = hits.toList()
        ..sort((a, b) {
          final order = rank(a).compareTo(rank(b));
          return order != 0
              ? order
              : a.toLowerCase().compareTo(b.toLowerCase());
        });
      final options = {if (chosen.isNotEmpty) chosen, ...sorted}.toList();
      result.candidates[field] = options;
      return options.firstOrNull ?? '';
    }

    if (root.isNotEmpty && !Directory(root).existsSync()) {
      warnings.add('Server directory does not exist: $serverDir');
    } else if (root.isNotEmpty) {
      result.source = await _adapter.inspect(server, warnings);
      final files = await scan(root, 5, _services);
      String name(String file) => p.basename(file).toLowerCase();
      int rank(String file) {
        final rel = p.split(p.relative(file, from: root));
        final first = rel.first.toLowerCase();
        if (first == 'core' && rel.length == 2) return 0;
        if (rel.length == 1) return 1;
        if ((first == 'bin' && rel.length == 2) || first == 'database') {
          return 2;
        }
        return 10 + rel.length;
      }

      String exe(String field, String binary) => pick(
        field,
        files.where((f) => name(f) == binary || name(f) == '$binary.exe'),
        rank,
      );
      server.worldServerPath = exe('world_server_path', 'worldserver');
      server.authServerPath = exe('auth_server_path', 'authserver');
      server.mysqldPath = exe('mysqld_path', 'mysqld');
      if (mapped == null &&
          [server.worldServerPath, server.authServerPath].any(
            (s) =>
                s.isNotEmpty &&
                p.basename(p.dirname(s)).toLowerCase() == 'core',
          )) {
        server.adapter = 'azerothcore';
      }
      if (mapped != null) {
        server.mode = mapped.mode;
        server.adapter = mapped.adapter;
        if (mapped.sourcePath.isNotEmpty) server.sourcePath = mapped.sourcePath;
        if (mapped.buildPath.isNotEmpty) server.buildPath = mapped.buildPath;
      }

      Future<(String, String, Map<String, String>)> service(
        String kind,
        String path,
        String log,
      ) async {
        final runtime = path.isEmpty ? root : p.dirname(path);
        final field = '${kind}_server_config';
        final changed = selected.containsKey('${kind}_server_path');
        final conf = pick(
          field,
          files.where(
            (f) =>
                name(f) == '${kind}server.conf' ||
                name(f) == '${kind}server.conf.dist',
          ),
          (f) {
            final dir = p.dirname(f);
            final score = p.equals(dir, p.join(runtime, 'configs'))
                ? 0
                : p.equals(dir, runtime)
                ? 1
                : 100 + rank(f);
            return score + (name(f).endsWith('.dist') ? 10 : 0);
          },
          explicit: changed ? '' : null,
        );
        final values = await _adapter.config(conf, warnings);
        final override = changed || selected.containsKey(field)
            ? ''
            : mapped?.paths['${kind}_server_log'] ?? '';
        return (
          conf,
          override.isEmpty ? _adapter.logPath(values, runtime, log) : override,
          values,
        );
      }

      final world = await service('world', server.worldServerPath, 'Server');
      final auth = await service('auth', server.authServerPath, 'Auth');
      server.worldServerConfig = world.$1;
      server.worldServerLog = world.$2;
      server.worldPort =
          int.tryParse(world.$3['WorldServerPort'] ?? '') ?? mapped?.worldPort;
      server.authServerConfig = auth.$1;
      server.authServerLog = auth.$2;
      server.authPort =
          int.tryParse(auth.$3['RealmServerPort'] ?? '') ?? mapped?.authPort;
      final bind = auth.$3['BindIP'] ?? '';
      if (mapped == null && bind.isNotEmpty && bind != '0.0.0.0') {
        server.realmList = bind;
      }
      await _adapter.inspectDatabase(server, warnings);
      if (mapped != null && !selected.containsKey('mysqld_path')) {
        if (mapped.mysqlData.isNotEmpty) server.mysqlData = mapped.mysqlData;
        if (mapped.mysqlConfig.isNotEmpty) {
          server.mysqlConfig = mapped.mysqlConfig;
        }
        server.mysqlPort = mapped.mysqlPort ?? server.mysqlPort;
      }
      if (server.adapter == 'azerothcore') {
        warnings.add(
          'Deployed version, compiled modules and SQL source are unverified.',
        );
      }
      if (server.mysqldPath.isEmpty) {
        warnings.add(
          'MySQL (mysqld) not found; specify it in Advanced settings',
        );
      }
      if (server.worldServerPath.isEmpty) {
        warnings.add(
          'World Server (worldserver) not found; specify it in Advanced settings',
        );
      }
      if (server.authServerPath.isEmpty) {
        warnings.add(
          'Auth Server (authserver) not found; specify it in Advanced settings',
        );
      }
    }
    final client = clientDir.isNotEmpty
        ? PortablePaths.absolute(clientDir)
        : root.isEmpty
        ? ''
        : PortablePaths(root).inside('client');
    if (client.isNotEmpty && Directory(client).existsSync()) {
      final matches = await scan(client, 2, _clients);
      server.clientPath = pick(
        'client_path',
        matches,
        (f) => _clients.indexOf(p.basename(f).toLowerCase()),
        explicit: clientDir.isEmpty ? null : '',
      );
      if (server.clientPath.isEmpty) {
        warnings.add(
          'Client executable (Wow.exe) not found; specify it in Advanced settings',
        );
      }
    } else if (clientDir.isNotEmpty) {
      warnings.add('Client directory does not exist: $clientDir');
    }
    return result;
  }
}
