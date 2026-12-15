part of 'recovery.dart';

class RestorePlan {
  RestorePlan._(
    this.server,
    this._target,
    this._current,
    this._absent,
    this._datasets,
    this._database,
    this._binding,
    this._config,
    this._pending,
    this.differences,
  );
  final ServerEntity server;
  final _Point _target;
  final Hashes _current, _datasets;
  final Set<String> _absent;
  final String? _database, _config;
  final String _binding;
  final Json? _pending;
  final List<String> differences;
  String get folder => _target.id;
  BackupEntry get entry => _target.entry;
  bool get paired => _target.paired;
  List<String> get schemas => _target.schemas;
  bool get interrupted => _pending != null || _config != null;
  String get digest => taskDigest([
    _binding,
    _target.digest,
    hashMap(_current),
    _absent.toList()..sort(),
    hashMap(_datasets),
    _database,
    _config,
    _pending,
  ]);
}

String? pendingConfig(PortablePaths root, String id) {
  final op = readJson(root, configPending);
  if (op == null) return null;
  requireMatch(op['instance'], id, 'Configuration operation');
  final path = op['journal'] as String;
  final key = p.posix.basename(p.posix.dirname(path));
  if (!key.startsWith('config-') || path != '${_folder(key)}/changes.json') {
    throw StateError('Unrecognized pending configuration.');
  }
  return key;
}

class _Restore {
  _Restore(this.manager, this.s) : root = PortablePaths(s.root);
  final RecoveryManager manager;
  final PortablePaths root;
  final ServerEntity s;

  Future<RestorePlan> preview(String id) async {
    manager._writable(s);
    final pending = readJson(root, restorePending);
    final config = pendingConfig(root, s.id!);
    _guardPending(root, config: config != null, resume: pending != null);
    if (config != null && config != id) {
      throw StateError('Recover the interrupted configuration first.');
    }
    final target = await _load(s, id);
    if (pending != null) {
      requireMatch(pending['instance'], s.id, 'Restore owner');
      requireMatch(pending['target'], id, 'Pending restore');
      requireMatch(pending['digest'], target.digest, 'Pending backup');
      requireMatch(
        pending['binding'],
        manager._binding(s),
        'Recovery location',
      );
    }
    await manager._stopped(
      s,
      database: target.paired,
      interrupted: pending != null,
    );
    final paths = {...target.files.keys, ...target.absent};
    final datasets = <String, String>{};
    for (final dir in target.dataSets.keys) {
      final path = root.inside(dir);
      final live = Directory(path).existsSync()
          ? await inspectTree(path)
          : <String, String>{};
      datasets[dir] = hashMap(live);
      for (final name in live.keys) {
        paths.add('$dir/$name');
      }
    }
    if (pending != null) {
      final safety = await _load(s, pending['safety']);
      requireMatch(safety.digest, pending['saved'], 'Safety snapshot');
      paths.addAll([...safety.files.keys, ...safety.absent]);
      if (safety.paired != target.paired || safety.kind != BackupKind.safety) {
        throw StateError('Invalid recovery pair.');
      }
      for (final path in paths) {
        final live = fileHash(root, path);
        if (live != safety.files[path] && live != target.files[path]) {
          throw StateError(
            'External change during recovery · $path. Preserve the current files.',
          );
        }
      }
    } else if (target.paired) {
      final db = await ColdDatabase.inspect(s, forBackup: true);
      requireMatch(
        taskDigest(db.schemas),
        taskDigest(target.schemas),
        'Database schemas',
      );
      final active = readJson(root, deploymentFile);
      if (active != null) {
        requireMatch(active['instance'], s.id, 'Current deployment');
        for (final item in Hashes.from(active['files']).entries) {
          final key = 'core/${item.key}';
          if (!_serverPath(s, key)) {
            throw StateError('Unrecognized deployment target.');
          }
          if (!paths.contains(key) &&
              (sqlPath(item.key) ||
                  target.kind != BackupKind.deployment ||
                  item.key.startsWith('configs/modules/'))) {
            requireMatch(fileHash(root, key), item.value, 'Managed target');
            paths.add(key);
          }
        }
      }
      final sql = Directory(root.inside('core/sql-source'));
      if (sql.existsSync()) {
        for (final name in (await inspectTree(sql.path)).keys) {
          if (name.toLowerCase().endsWith('.sql') &&
              !paths.contains('core/sql-source/$name')) {
            throw StateError(
              'Untracked SQL. Review the matching SQL source first.',
            );
          }
        }
      }
    } else if (target.kind == BackupKind.deployment) {
      final active = readJson(root, deploymentFile);
      if (active?['operation'] != id) {
        throw StateError(
          'This tools-only backup belongs to another deployment.',
        );
      }
    }
    final (current, bytes) = await _readFiles(s.root, paths);
    final absent = paths.difference(current.keys.toSet());
    final differences = <String>[];
    for (final path in paths.toList()..sort()) {
      if (current[path] == target.files[path]) continue;
      if (Platform.isWindows &&
          current.containsKey(path) &&
          windowsFileId(root.inside(path), requireWritable: true) == null) {
        throw StateError('Close other programs and check write access · $path');
      }
      differences.add(
        '${current[path] == null
            ? "Add"
            : target.files[path] == null
            ? "Remove"
            : "Replace"} · $path',
      );
      if (path.endsWith('.conf')) {
        String read(String? name) => name == null
            ? ''
            : ConfigDocument.decode(File(root.inside(name)).readAsBytesSync());
        final restored = read(target.sources[path]);
        try {
          differences.addAll(
            compareConfigs(read(current[path] == null ? null : path), restored),
          );
        } on FormatException {
          differences.add(
            'Current file is unreadable as UTF-8. Its original bytes will be kept in the safety copy.',
          );
        }
      }
    }
    String? database;
    if (target.paired) {
      final data = Directory(s.mysqlData);
      if (data.existsSync()) {
        database = hashMap(await inspectTree(data.path));
      } else if (pending == null) {
        throw StateError('Missing current MySQL data.');
      }
      if (pending != null) {
        final safety = await _load(s, pending['safety']);
        final saved = hashMap(safety.database!);
        final preserved = root.inside('${safety.folder}/displaced/database');
        if (Directory(preserved).existsSync()) {
          requireMatch(
            hashMap(await inspectTree(preserved)),
            saved,
            'Preserved MySQL data',
          );
          if (database != null) {
            requireMatch(
              database,
              hashMap(target.database!),
              'Restored MySQL data',
            );
          }
        } else {
          requireMatch(database, saved, 'Original MySQL data');
        }
      }
      differences.add(
        'Restore the entire private MySQL data directory, including any additional schemas.',
      );
    }
    if (pending == null) {
      manager._space(
        s,
        bytes +
            target.bytes +
            (target.paired ? await sizeOfTree(s.mysqlData) : 0),
      );
    }
    manager._writable(s);
    return RestorePlan._(
      s,
      target,
      current,
      absent,
      datasets,
      database,
      manager._binding(s),
      config,
      pending,
      differences,
    );
  }

  Future<void> apply(RestorePlan approved, TaskContext ctx) async {
    ctx.step('Rechecking every reviewed file, schema and pending operation');
    final plan = await preview(approved.folder);
    requireMatch(plan.digest, approved.digest, 'Restore preview');
    final target = plan._target;
    final op = plan._pending;
    late final _Point safety;
    late final Json journal;
    if (op == null) {
      ctx.step('Preserving current files and private data before restore');
      final db = target.paired
          ? await ColdDatabase.inspect(s, forBackup: true)
          : null;
      safety = await _snapshot(
        s,
        ctx.task.id,
        plan._current,
        plan._absent,
        db: db,
        expectedDatabase: plan._database,
        safety: true,
        datasets: plan._datasets,
      );
      manager.checkpoint?.call('saved');
      requireMatch(
        (await preview(target.id)).digest,
        plan.digest,
        'Current files',
      );
      journal = {
        'operation': ctx.task.id,
        'instance': s.id,
        'binding': plan._binding,
        'target': target.id,
        'digest': target.digest,
        'safety': safety.id,
        'saved': safety.digest,
        'started': DateTime.now().toUtc().toIso8601String(),
      };
    } else {
      safety = await _load(s, op['safety']);
      requireMatch(safety.digest, op['saved'], 'Rescue snapshot');
      journal = Map.from(op);
    }
    manager._writable(s);
    ctx.commit('Restoring the approved backup · services remain stopped');
    void stage(String phase) {
      journal['phase'] = phase;
      saveJson(root, restorePending, journal);
      manager.checkpoint?.call(phase);
    }

    stage('files');
    final names = {...plan._current.keys, ...plan._absent}.toList()..sort();
    for (var start = 0; start < names.length; start += 100) {
      final batch = names.skip(start).take(100).toList();
      await _replace(
        s.root,
        batch,
        plan._current,
        target.files,
        target.sources,
        ctx.task.id,
      );
      journal['last'] = batch.last;
      stage('replacing');
    }
    if (target.paired) {
      stage('database');
      ctx.step('Restoring the matching private database without running SQL');
      manager._privateDatabase(s);
      final db = ColdDatabase(root, target.data!, target.schemas);
      final displaced = '${safety.folder}/displaced';
      if (Directory(s.mysqlData).existsSync() &&
          !Directory(root.inside('$displaced/database')).existsSync()) {
        requireMatch(
          hashMap(await inspectTree(s.mysqlData)),
          hashMap(safety.database!),
          'Stopped database',
        );
      }
      await db.restore(
        target.folder,
        target.database!,
        displaced,
        expectedCurrent: hashMap(safety.database!),
      );
    }
    stage('verifying');
    final (actual, _) = await _readFiles(s.root, names.toSet());
    requireMatch(hashMap(actual), hashMap(target.files), 'Restored files');
    for (final item in target.dataSets.entries) {
      final dir = root.inside(item.key);
      requireMatch(
        hashMap(Directory(dir).existsSync() ? await inspectTree(dir) : {}),
        item.value,
        'Restored data set',
      );
    }
    if (target.paired) {
      requireMatch(
        hashMap(await inspectTree(s.mysqlData)),
        hashMap(target.database!),
        'Restored data',
      );
      final db = await ColdDatabase.inspect(s, forBackup: true);
      requireMatch(
        taskDigest(db.schemas),
        taskDigest(target.schemas),
        'Restored schemas',
      );
      await manager._stopped(s, database: true);
      if (supportsBuild(s)) await verifiedDeployment(s);
    }
    requireMatch((await _load(s, target.id)).digest, target.digest, 'Backup');
    manager._writable(s);
    journal['phase'] = 'verified';
    journal['completed'] = DateTime.now().toUtc().toIso8601String();
    saveJson(
      root,
      '.arcane/operations/recovered-${checkedId(journal["operation"])}.json',
      journal,
    );
    if (plan._config != null) {
      requireMatch(
        pendingConfig(root, s.id!),
        plan._config,
        'Configuration journal',
      );
      File(root.inside(configPending)).deleteSync();
    }
    File(root.inside(restorePending)).deleteSync();
    ctx.step(
      'Restore verified · services left stopped · safety copy ${safety.id}',
    );
  }
}

Future<(Hashes, int)> _readFiles(String base, Set<String> names) =>
    Isolate.run(() {
      final root = PortablePaths(base);
      final files = <String, String>{};
      var bytes = 0;
      for (final name in names) {
        final file = File(root.inside(name));
        if (Directory(file.path).existsSync()) {
          throw StateError('Expected a file · $name');
        }
        if (file.existsSync()) {
          files[name] = hashFile(file);
          bytes += file.lengthSync();
        }
      }
      return (files, bytes);
    });

Future<void> _replace(
  String base,
  List<String> names,
  Hashes current,
  Hashes target,
  Hashes sources,
  String operation,
) => Isolate.run(() {
  final root = PortablePaths(base);
  for (final name in names) {
    _safePath(name);
    final wanted = target[name];
    requireMatch(fileHash(root, name), current[name], 'Active $name');
    if (current[name] == wanted) continue;
    final file = File(root.inside(name));
    if (wanted == null) {
      file.deleteSync();
    } else {
      final stage = File(root.inside('$name.$operation.restore'));
      stage.parent.createSync(recursive: true);
      stage.createSync(exclusive: true);
      try {
        File(root.inside(sources[name]!)).copySync(stage.path);
        requireMatch(hashFile(stage), wanted, 'Staged $name');
        requireMatch(fileHash(root, name), current[name], 'Active $name');
        if (Platform.isWindows && current[name] == null) {
          publishNewFile(stage.path, root.inside(name));
        } else {
          stage.renameSync(root.inside(name));
        }
      } finally {
        if (stage.existsSync()) stage.deleteSync();
      }
    }
    requireMatch(fileHash(root, name), wanted, 'Restored $name');
  }
});
