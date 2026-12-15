import 'dart:io';
import 'dart:math';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:path/path.dart' as p;

class InstanceRepository {
  InstanceRepository(this.store);

  final YamlStore store;
  PortablePaths get paths => store.paths;
  bool migrated = false;
  final _embeddedIds = <String>{};

  static String newId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static String inferRoot(ServerEntity s) {
    for (final path in [
      s.worldServerPath,
      s.authServerPath,
      s.worldServerConfig,
      s.authServerConfig,
    ]) {
      if (path.isEmpty) continue;
      var dir = p.dirname(path);
      if (p.basename(dir).toLowerCase() == 'configs') dir = p.dirname(dir);
      if (const ['core', 'bin'].contains(p.basename(dir).toLowerCase())) {
        dir = p.dirname(dir);
      }
      return dir;
    }
    if (s.mysqldPath.isNotEmpty) return p.dirname(s.mysqldPath);
    // A client-only profile has no server root. Several realms can share it.
    return '';
  }

  static String identity(ServerEntity s) {
    if (s.root.isNotEmpty) return PortablePaths.key(s.root);
    if (s.clientPath.isEmpty) return '';
    return '${PortablePaths.key(s.clientPath)}|${s.realmList.toLowerCase()}';
  }

  /// Convert edited and legacy inputs to native absolute paths at the boundary.
  ServerEntity normalize(ServerEntity s, {String? legacyBase}) {
    final root = paths.resolve(s.root);
    final base = legacyBase ?? (root.isEmpty ? paths.root : root);
    String resolve(String value) => paths.resolve(value.trim(), base: base);
    final result = s.copyWith(
      id: s.id ?? newId(),
      root: root,
      mysqldPath: resolve(s.mysqldPath),
      authServerPath: resolve(s.authServerPath),
      authServerConfig: resolve(s.authServerConfig),
      authServerLog: resolve(s.authServerLog),
      worldServerPath: resolve(s.worldServerPath),
      worldServerConfig: resolve(s.worldServerConfig),
      worldServerLog: resolve(s.worldServerLog),
      clientPath: resolve(s.clientPath),
    );
    result.mysqlConfig = resolve(s.mysqlConfig);
    result.mysqlData = resolve(s.mysqlData);
    result.sourcePath = resolve(s.sourcePath);
    result.buildPath = resolve(s.buildPath);
    if (root.isEmpty) result.root = inferRoot(result);
    return result;
  }

  Document profile(ServerEntity s) {
    Object ref(String value) =>
        paths.encode(value, base: s.root.isEmpty ? null : s.root);
    Document service(String exe, String config, String log, int? port) => {
      'executable': ref(exe),
      'config': ref(config),
      if (log.isNotEmpty) 'log': ref(log),
      if (port != null) 'port': port,
    };
    return {
      'schema_version': 1,
      'id': s.id,
      'name': s.name,
      'description': s.description,
      'version': s.version,
      'local': s.local,
      'adapter': s.adapter,
      'mode': s.mode.name,
      if (s.mode == InstanceMode.source) 'source_policy': s.sourcePolicy,
      if (s.mode == InstanceMode.source && s.catalog != null)
        'catalog': s.catalog!.toJson(),
      'paths': {
        if (s.mode == InstanceMode.source) 'source': ref(s.sourcePath),
        if (s.mode == InstanceMode.source) 'build': ref(s.buildPath),
        'mysql_data': ref(s.mysqlData),
        'client': ref(s.clientPath),
      },
      'services': {
        'mysql': service(s.mysqldPath, s.mysqlConfig, '', s.mysqlPort),
        'auth': service(
          s.authServerPath,
          s.authServerConfig,
          s.authServerLog,
          s.authPort,
        ),
        'world': service(
          s.worldServerPath,
          s.worldServerConfig,
          s.worldServerLog,
          s.worldPort,
        ),
      },
      'client': {'realm_list': s.realmList, 'clear_cache': s.clearCache},
    };
  }

  ServerEntity parseProfile(Document data, String root) {
    final id = data['id'] as String;
    YamlStore.profile(id);
    if (data['schema_version'] != 1 ||
        (data['update'] as Map?)?['auto_deploy'] == true) {
      throw FormatException('Unsupported instance profile $id');
    }
    String resolve(Object? value) =>
        paths.decode(value, base: root.isEmpty ? null : root);
    final locations = data['paths'] as Map? ?? {};
    final services = data['services'] as Map? ?? {};
    final mysql = services['mysql'] as Map? ?? {};
    final auth = services['auth'] as Map? ?? {};
    final world = services['world'] as Map? ?? {};
    final adapter = data['adapter'] as String? ?? 'generic';
    if (!const {'generic', 'azerothcore'}.contains(adapter)) {
      throw FormatException('Unsupported adapter $adapter');
    }
    return ServerEntity(
      id: id,
      root: root,
      name: data['name'] as String,
      description: data['description'] as String? ?? '',
      version: data['version'] as String? ?? '',
      local: data['local'] as bool? ?? true,
      adapter: adapter,
      mode: InstanceMode.values.byName(data['mode'] as String),
      sourcePolicy: data['source_policy'] as String? ?? 'developer',
      catalog: data['catalog'] == null
          ? null
          : CatalogBinding.read(data['catalog'] as Map),
      sourcePath: resolve(locations['source']),
      buildPath: resolve(locations['build']),
      mysqlData: resolve(locations['mysql_data']),
      clientPath: resolve(locations['client']),
      clearCache: (data['client'] as Map?)?['clear_cache'] as bool? ?? false,
      realmList:
          (data['client'] as Map?)?['realm_list'] as String? ?? '127.0.0.1',
      mysqldPath: resolve(mysql['executable']),
      mysqlConfig: resolve(mysql['config']),
      mysqlPort: mysql['port'] as int?,
      authServerPath: resolve(auth['executable']),
      authServerConfig: resolve(auth['config']),
      authServerLog: resolve(auth['log']),
      authPort: auth['port'] as int?,
      worldServerPath: resolve(world['executable']),
      worldServerConfig: resolve(world['config']),
      worldServerLog: resolve(world['log']),
      worldPort: world['port'] as int?,
    );
  }

  Future<ServerEntity?> embedded(String root) async {
    if (root.isEmpty || !Directory(root).existsSync()) return null;
    final files = YamlStore(PortablePaths(root));
    if (!files.exists('.arcane/instance.yaml')) return null;
    final data = await files.read('.arcane/instance.yaml');
    return data == null ? null : parseProfile(data, root);
  }

  Future<List<ServerEntity>> load() async {
    final index = await store.read(YamlStore.index);
    _embeddedIds.clear();
    if (index == null) {
      migrated = false;
      return [];
    }
    if (index['migration_version'] != null && index['migration_version'] != 1) {
      throw const FormatException(
        'Unsupported migration version. Upgrade Arcane.',
      );
    }
    migrated = index['migration_version'] == 1;
    final servers = <ServerEntity>[];
    for (final row in (index['instances'] as List).cast<Document>()) {
      final id = row['id'] as String;
      final root = paths.readEntry('root', row);
      final file = YamlStore.profile(id);
      final local = row['profile'] == 'instance'
          ? null
          : await store.read(file);
      if (row['profile'] != null &&
          row['profile'] != 'launcher' &&
          row['profile'] != 'instance') {
        throw FormatException('Unknown profile location for $id');
      }
      if (row['profile'] == null &&
          local != null &&
          root.isNotEmpty &&
          File(p.join(root, '.arcane', 'instance.yaml')).existsSync()) {
        throw FormatException(
          'Conflicting profiles for $id. Select launcher or instance in the index.',
        );
      }
      if (row['profile'] == 'instance' ||
          (row['profile'] == null && local == null)) {
        _embeddedIds.add(id);
      }
      final server = _embeddedIds.contains(id)
          ? await embedded(root)
          : local == null
          ? null
          : parseProfile(local, root);
      if (server == null || server.id != id) {
        throw FormatException('Missing or mismatched profile $file');
      }
      server.active = id == index['active_id'];
      servers.add(server);
    }
    validate(servers);
    return servers;
  }

  void validate(List<ServerEntity> servers) {
    final ids = <String>{};
    final roots = <String>{};
    for (final s in servers) {
      if (!ids.add(s.id!.toLowerCase())) {
        throw StateError('Duplicate instance ID ${s.id}');
      }
      final key = identity(s);
      if (key.isNotEmpty && !roots.add(key)) {
        throw StateError(
          'Already registered. Edit the existing instance instead.',
        );
      }
    }
    if (servers.where((s) => s.active).length > 1) {
      throw StateError('Multiple active instances');
    }
  }

  /// Imports use a local profile even when the selected directory is writable.
  /// Unregistering only changes the index. Existing profiles are retained.
  Future<void> save(
    List<ServerEntity> servers, {
    Iterable<ServerEntity> changed = const [],
    Map<String, Document> extra = const {},
    bool migrating = false,
  }) async {
    validate(servers);
    final updates = {
      for (final s in changed) YamlStore.profile(s.id!): profile(s),
    };
    await store.commit({
      ...extra,
      ...updates,
      YamlStore.index: {
        'schema_version': 1,
        if (migrated || migrating) 'migration_version': 1,
        'active_id': servers.where((s) => s.active).firstOrNull?.id,
        'instances': [
          for (final s in servers)
            {
              'id': s.id,
              ...paths.entry('root', s.root),
              'profile':
                  _embeddedIds.contains(s.id) &&
                      !updates.containsKey(YamlStore.profile(s.id!))
                  ? 'instance'
                  : 'launcher',
            },
        ],
      },
    });
    _embeddedIds.removeAll(changed.map((s) => s.id!));
    if (migrating) migrated = true;
  }
}
