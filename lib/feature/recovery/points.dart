part of 'recovery.dart';

enum BackupKind {
  configuration('Configuration'),
  deployment('Deployment'),
  data('Extracted data'),
  full('Server and database'),
  safety('Before restore'),
  unknown('Unverified');

  const BackupKind(this.label);
  final String label;
}

class BackupEntry {
  const BackupEntry(
    this.folder,
    this.kind,
    this.created,
    this.bytes,
    this.count,
    this.version,
    this.problem,
  );
  final String folder, version;
  final BackupKind kind;
  final DateTime created;
  final int bytes, count;
  final String? problem;
}

class BackupPlan {
  BackupPlan._(
    this.server,
    this.binding,
    this.files,
    this.bytes,
    this.database,
    this.dbHash,
  );
  final ServerEntity server;
  final String binding;
  final Hashes files;
  final int bytes;
  final ColdDatabase? database;
  final String? dbHash;
  String get digest =>
      taskDigest([binding, hashMap(files), bytes, database?.schemas, dbHash]);
}

final _idPattern = RegExp(
  r'^(?:snapshot-|extract-)?[a-f0-9]{24}$|^config-[0-9]{15,20}-[0-9]+$',
);

String _folder(String id) {
  if (!_idPattern.hasMatch(id)) throw StateError('Unrecognized backup folder.');
  return 'backups/$id';
}

bool _configPath(ServerEntity s, String name) {
  final path = PortablePaths(s.root).inside(name);
  if (!name.toLowerCase().endsWith('.conf')) return false;
  for (final selected in [s.worldServerConfig, s.authServerConfig]) {
    if (selected.isEmpty) continue;
    if (p.equals(path, selected) || p.equals('$path.dist', selected)) {
      return true;
    }
  }
  final base = s.worldServerConfig.isEmpty
      ? p.join(s.root, 'core', 'configs')
      : p.dirname(s.worldServerConfig);
  return p.equals(p.dirname(path), p.join(base, 'modules'));
}

bool _serverPath(ServerEntity s, String name) {
  final root = PortablePaths(s.root);
  final path = root.inside(name);
  if (_configPath(s, name)) return true;
  if (name == moduleFile || name == deploymentFile) return true;
  if (name.startsWith('database/') &&
      (p.equals(path, s.mysqlConfig) ||
          const {
            'database/admin.cnf',
            'database/service.cnf',
          }.contains(name))) {
    return true;
  }
  if (name.startsWith('core/') && BuildTarget.all.allows(name.substring(5))) {
    return true;
  }
  if (name.startsWith('core/configs/') &&
      RegExp(r'^core/configs/([\w.-]+/)?[\w.-]+\.conf(\.dist)?$')
          .hasMatch(name)) {
    return true;
  }
  return [
    s.worldServerPath,
    s.authServerPath,
  ].any((e) => e.isNotEmpty && p.equals(e, path));
}

void _safePath(String name) {
  final lower = name.toLowerCase();
  if (name.contains(r'\') ||
      lower.startsWith('backups/') ||
      lower.startsWith('code/') ||
      lower.startsWith('.git/') ||
      lower.startsWith('.arcane/') &&
          !{deploymentFile, moduleFile}.contains(name)) {
    throw StateError('Unsupported backup destination.');
  }
}

Future<({Hashes hashes, int bytes})> _captureLive(
  ServerEntity s,
  bool full,
) => Isolate.run(() {
  final root = PortablePaths(s.root);
  final files = <String, String>{};
  var size = 0;
  void add(String name) {
    _safePath(name);
    final path = root.inside(name);
    if (files.containsKey(name)) return;
    if (!(full ? _serverPath(s, name) : _configPath(s, name))) {
      throw StateError('Unsupported configuration or service path.');
    }
    final file = File(path);
    if (!file.existsSync()) throw StateError('Missing required file · $name');
    files[name] = hashFile(file);
    size += file.lengthSync();
  }

  for (final conf in [s.authServerConfig, s.worldServerConfig]) {
    if (conf.isEmpty) continue;
    final path = conf.toLowerCase().endsWith('.conf.dist')
        ? conf.substring(0, conf.length - 5)
        : conf;
    if (File(path).existsSync() || full) add(relative(path, s.root));
  }
  final modulePath = s.worldServerConfig.isEmpty
      ? 'core/configs/modules'
      : relative(p.join(p.dirname(s.worldServerConfig), 'modules'), s.root);
  final modules = Directory(root.inside(modulePath));
  if (modules.existsSync()) {
    for (final item in modules.listSync(followLinks: false)) {
      if (item is Link) throw StateError('Linked module configuration.');
      if (item is File && item.path.toLowerCase().endsWith('.conf')) {
        add(relative(item.path, s.root));
      }
    }
  }
  if (full) {
    for (final f in [s.worldServerPath, s.authServerPath, s.mysqlConfig]) {
      add(relative(f, s.root));
    }
    for (final file in [
      deploymentFile,
      moduleFile,
      'database/admin.cnf',
      'database/service.cnf',
    ]) {
      if (File(root.inside(file)).existsSync()) add(file);
    }
    for (final f in BuildTarget.all.requiredFiles) {
      if (File(root.inside('core/$f')).existsSync()) add('core/$f');
    }
    for (final name in ['core/configs', 'core/sql-source']) {
      final dir = Directory(root.inside(name));
      if (!dir.existsSync()) continue;
      for (final f in dir.listSync(recursive: true, followLinks: false)) {
        if (f is Link) throw StateError('Linked configuration or SQL file.');
        if (f is File && _serverPath(s, relative(f.path, s.root))) {
          add(relative(f.path, s.root));
        }
      }
    }
    final deployed = readJson(root, deploymentFile);
    if (deployed != null) {
      requireMatch(deployed['instance'], s.id, 'Deployment owner');
      for (final e in Hashes.from(deployed['files']).entries) {
        add('core/${e.key}');
        requireMatch(
          files['core/${e.key}'],
          e.value,
          'Deployed program or SQL',
        );
      }
    }
    for (final conf in [s.authServerConfig, s.worldServerConfig]) {
      final cfg = ConfigDocument.parseBytes(File(conf).readAsBytesSync());
      final source = cfg.unique('SourceDirectory')?.displayValue;
      if (source != null &&
          (source.isEmpty ||
              !Directory(root.inside('core/sql-source')).existsSync() ||
              !p.equals(
                p.normalize(p.join(p.dirname(s.worldServerPath), source)),
                root.inside('core/sql-source'),
              ))) {
        throw StateError(
          'Verify the corresponding SQL in core/sql-source before creating a paired backup.',
        );
      }
    }
  }
  if (files.isEmpty) {
    throw StateError('No active configuration files in this instance.');
  }
  return (hashes: files, bytes: size);
});

/// Logical destinations and physical sources are separate. None of the
/// historical formats may authorize arbitrary writes outside the profile.
class _Point {
  _Point(this.id, this.kind, this.created);
  final String id;
  final BackupKind kind;
  final DateTime created;
  final files = <String, String>{}, sources = <String, String>{};
  final absent = <String>{};
  final dataSets = <String, String>{};
  final guards = <String, String>{};
  Hashes? database;
  List<String> schemas = [];
  String? data;
  String version = '';
  String manifest = '';
  int bytes = 0;
  bool get paired => database != null;
  String get folder => _folder(id);
  BackupEntry get entry => BackupEntry(
    id,
    kind,
    created,
    bytes,
    files.length + (database?.length ?? 0),
    version,
    null,
  );
  String get digest => taskDigest([
    id,
    manifest,
    hashMap(files),
    absent.toList()..sort(),
    hashMap(guards),
    hashMap(dataSets),
    data,
    database == null ? null : hashMap(database!),
    schemas,
  ]);

  static _Point read(ServerEntity s, String id, {bool verify = true}) {
    final root = PortablePaths(s.root);
    final folder = _folder(id);
    final config = id.startsWith('config-'),
        extract = id.startsWith('extract-'),
        manual = id.startsWith('snapshot-');
    final name =
        '$folder/${config
            ? "changes"
            : extract
            ? "data"
            : "manifest"}.json';
    final doc = readJson(root, name);
    if (doc == null || doc['instance'] != s.id) {
      throw StateError('Missing or mismatched backup metadata.');
    }
    final hash = fileHash(root, name)!;
    final op = (!config && !extract && !manual)
        ? readJson(root, '.arcane/operations/$id.json')
        : null;
    if (op != null &&
        (op['operation'] != id ||
            op['instance'] != s.id ||
            op['backup'] != hash)) {
      throw StateError('Deployment receipt mismatch.');
    }
    final kind = config
        ? BackupKind.configuration
        : extract
        ? BackupKind.data
        : !manual
        ? BackupKind.deployment
        : BackupKind.values.byName(doc['kind']);
    final point = _Point(
      id,
      kind,
      DateTime.parse(doc['created'] ?? op?['created']),
    )..manifest = hash;
    final seen = <String>{};
    void add(String path, String? digest, String? file) {
      _safePath(path);
      root.inside(path);
      if (!seen.add(path.toLowerCase())) {
        throw StateError('Duplicate restore target.');
      }
      if (digest == null) {
        point.absent.add(path);
        return;
      }
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
          file == null ||
          !file.startsWith('$folder/')) {
        throw StateError('Invalid backup member.');
      }
      final source = File(root.inside(file));
      if (verify) requireMatch(hashFile(source), digest, 'Backup $path');
      point.files[path] = digest;
      point.sources[path] = file;
      point.bytes += source.lengthSync();
    }

    if (config) {
      if (!{
        'complete',
        'rolled back',
        'writing',
        'prepared',
        'recovery needed',
      }.contains(doc['status'])) {
        throw StateError('Unknown configuration status.');
      }
      for (final (i, row) in (doc['files'] as List).indexed) {
        final path = row['path'];
        if (path is! String || !_configPath(s, path)) {
          throw StateError('Rebind the configuration before restoring.');
        }
        final file = '$folder/$i-${p.posix.basename(path)}';
        if (row['before'] != null) {
          requireMatch(row['backup'], file, 'Configuration backup path');
        }
        add(path, row['before'], file);
      }
    } else if (extract) {
      requireMatch(doc['id'], id.substring(8), 'Data backup');
      final dest = doc['dest'] as String;
      _checkDataDir(s, dest);
      for (final item in Hashes.from(doc['before']).entries) {
        _checkSet(item.key);
        final src = '$folder/${item.key}';
        final inventory = tree(root.inside(src));
        requireMatch(hashMap(inventory), item.value, 'Extracted data');
        point.dataSets['$dest/${item.key}'] = item.value;
        for (final e in inventory.entries) {
          add('$dest/${item.key}/${e.key}', e.value, '$src/${e.key}');
        }
      }
    } else {
      if (manual) {
        if (!{
          BackupKind.configuration,
          BackupKind.safety,
          BackupKind.full,
        }.contains(kind)) {
          throw StateError('Unsupported snapshot.');
        }
        final receipt = readJson(root, '.arcane/operations/$id.json');
        if (receipt?['instance'] != s.id ||
            receipt?['manifest'] != hash ||
            receipt?['folder'] != id) {
          throw StateError('Missing snapshot receipt.');
        }
        requireMatch(doc['operation'], id.substring(9), 'Snapshot identity');
        point.dataSets.addAll(Hashes.from(doc['datasets'] ?? {}));
        for (final dir in point.dataSets.keys) {
          _checkSet(p.posix.basename(dir));
          _checkDataDir(s, p.posix.dirname(dir));
        }
      } else if (op == null ||
          doc['operation'] != id ||
          hashMap(Hashes.from(doc['before'])) != op['baseline']) {
        throw StateError('Missing original deployment receipt.');
      }
      final before = Hashes.from(doc['before']);
      final absent = manual
          ? List<String>.from(doc['absent'])
          : Hashes.from(doc['after']).keys
                .where((k) => !before.containsKey(k))
                .toList();
      if (!manual && !before.containsKey(deploymentFile)) {
        absent.add(deploymentFile);
      }
      if (doc['data'] != null) {
        requireMatch(
          doc['data'],
          relative(s.mysqlData, s.root),
          'MySQL data folder',
        );
        point.data = doc['data'];
        point.schemas = List<String>.from(doc['schemas']);
        point.database = Hashes.from(doc['database']);
        if (point.schemas.toSet().length < 3 ||
            !point.database!.keys.toSet().containsAll([
              'auto.cnf',
              'ibdata1',
              'mysql.ibd',
            ])) {
          throw StateError('Incomplete paired database.');
        }
        if (verify) {
          requireMatch(
            hashMap(tree(root.inside('$folder/database'))),
            hashMap(point.database!),
            'Database backup',
          );
        }
        final displaced = Directory(root.inside('$folder/displaced/database'))
            .existsSync();
        for (final path in point.database!.keys) {
          final size = File(root.inside('$folder/database/$path')).lengthSync();
          point.bytes += size;
          if (displaced) point.bytes += size;
        }
      } else if (kind == BackupKind.full || op?['server'] == true) {
        throw StateError('Missing paired database.');
      }
      for (final key in [...before.keys, ...absent]) {
        if (!manual &&
            key.startsWith('code/') &&
            key.endsWith('.sql') &&
            before[key] != null) {
          if (verify) {
            requireMatch(fileHash(root, key), before[key], 'Legacy SQL');
          }
          point.guards[key] = before[key]!;
          continue;
        }
        final isData = point.dataSets.keys.any(
          (dir) => key.startsWith('$dir/'),
        );
        final valid = kind == BackupKind.configuration
            ? _configPath(s, key)
            : isData || _serverPath(s, key);
        if (!valid) throw StateError('File outside approved restore scope.');
        add(key, before[key], '$folder/files/$key');
      }
      if (verify) {
        requireMatch(
          hashMap(tree(root.inside('$folder/files'))),
          hashMap(before),
          'Snapshot files',
        );
      }
      if (before.containsKey(deploymentFile)) {
        final previous = readJson(root, '$folder/files/$deploymentFile');
        requireMatch(previous?['instance'], s.id, 'Previous deployment');
        point.version = previous?['build'] ?? '';
      }
    }
    if (point.files.isEmpty && point.absent.isEmpty && point.dataSets.isEmpty) {
      throw StateError('No backed up files.');
    }
    requireMatch(fileHash(root, name), hash, 'Backup metadata');
    return point;
  }
}

void _checkSet(String name) {
  if (!DataSet.values.any((set) => set.folder == name)) {
    throw StateError('Unknown data set.');
  }
}

void _checkDataDir(ServerEntity s, String dest) {
  final root = PortablePaths(s.root);
  final conf = File(root.inside(relative(s.worldServerConfig, s.root)));
  final dir = ConfigDocument.parseBytes(conf.readAsBytesSync())
      .unique('DataDir')
      ?.displayValue;
  if (dir == null ||
      !p.equals(
        root.inside(dest),
        p.normalize(p.join(p.dirname(s.worldServerPath), dir)),
      )) {
    throw StateError('DataDir changed. Review the active configuration.');
  }
}

Future<List<BackupEntry>> _history(ServerEntity s) => Isolate.run(() {
  final dir = Directory(PortablePaths(s.root).inside('backups'));
  final result = <BackupEntry>[];
  if (!dir.existsSync()) return result;
  for (final folder in dir.listSync(followLinks: false)) {
    if (folder is! Directory) continue;
    final name = p.basename(folder.path);
    try {
      result.add(_Point.read(s, name, verify: false).entry);
    } catch (_) {
      result.add(
        BackupEntry(
          name,
          BackupKind.unknown,
          folder.statSync().modified,
          0,
          0,
          '',
          'Missing, incompatible or unverified manifest. Preserved.',
        ),
      );
    }
  }
  result.sort((a, b) => b.created.compareTo(a.created));
  return result;
});

Future<_Point> _load(ServerEntity s, String folder) =>
    Isolate.run(() => _Point.read(s, folder));

Future<void> _copy(PortablePaths root, String folder, Hashes files) =>
    Isolate.run(() {
      final base = Directory(root.inside('$folder/files'));
      if (base.existsSync()) throw StateError('Snapshot already exists.');
      base.createSync(recursive: true);
      for (final item in files.entries) {
        final copy = File(root.inside('$folder/files/${item.key}'));
        copy.parent.createSync(recursive: true);
        copy.createSync(exclusive: true);
        File(root.inside(item.key)).copySync(copy.path);
        requireMatch(hashFile(copy), item.value, 'Safety copy');
        requireMatch(fileHash(root, item.key), item.value, 'Original file');
      }
    });

Future<_Point> _snapshot(
  ServerEntity s,
  String operation,
  Hashes files,
  Set<String> absent, {
  ColdDatabase? db,
  String? expectedDatabase,
  bool safety = false,
  Hashes datasets = const {},
}) async {
  final root = PortablePaths(s.root);
  final id = 'snapshot-${checkedId(operation)}';
  final folder = _folder(id);
  if (Directory(root.inside(folder)).existsSync()) {
    throw StateError('Backup folder exists.');
  }
  final created = DateTime.now().toUtc().toIso8601String();
  await _copy(root, folder, files);
  final database = await db?.backup(folder);
  if (database != null) {
    requireMatch(hashMap(database), expectedDatabase, 'MySQL data');
  }
  saveJson(root, '$folder/manifest.json', {
    'instance': s.id,
    'operation': operation,
    'created': created,
    'before': files,
    'absent': absent.toList(),
    'kind':
        (safety
                ? BackupKind.safety
                : db == null
                ? BackupKind.configuration
                : BackupKind.full)
            .name,
    'datasets': datasets,
    'data': db?.data,
    'schemas': db?.schemas,
    'database': database,
  });
  saveJson(root, '.arcane/operations/$id.json', {
    'instance': s.id,
    'folder': id,
    'created': created,
    'manifest': fileHash(root, '$folder/manifest.json'),
  });
  return _load(s, id);
}
