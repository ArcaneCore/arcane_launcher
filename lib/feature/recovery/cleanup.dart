part of 'recovery.dart';

class CleanupItem {
  CleanupItem._(
    this._base,
    this.key,
    this.category,
    this.bytes,
    this._files, {
    this.package,
  });
  final String _base, key, category;
  final String? package;
  final int bytes;
  final Hashes _files;
  String get digest => taskDigest([_base, key, bytes, hashMap(_files)]);
  bool get backup => key.startsWith('backups/');
}

class CleanupPlan {
  CleanupPlan._(this.server, this.items, this.protected);
  final ServerEntity server;
  final List<CleanupItem> items;
  final List<String> protected;
  List<CleanupItem> select(Set<String> selection) {
    final chosen = items.where((item) => selection.contains(item.key)).toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    if (chosen.isEmpty || chosen.length != selection.length) {
      throw StateError(
        'Select only verified, unreferenced storage. Review the list again.',
      );
    }
    return chosen;
  }
}

/// No broad directory deletion. Reconstruct ownership from the active
/// deployment, retained restore points, build receipts and pinned packages.
Future<CleanupPlan> _cleanupPlan(
  ServerEntity s,
  PortablePaths launcher,
) => Isolate.run(() {
  final root = PortablePaths(s.root);
  _guardPending(root);
  final items = <CleanupItem>[];
  final kept = <String>[];
  void offer(
    PortablePaths paths,
    String name,
    String category,
    Hashes files, {
    String? package,
  }) {
    var bytes = 0;
    for (final file in files.keys) {
      bytes += File(paths.inside('$name/$file')).lengthSync();
    }
    if (files.isNotEmpty) {
      items.add(
        CleanupItem._(
          paths.root,
          name,
          category,
          bytes,
          files,
          package: package,
        ),
      );
    }
  }

  final builds = <String>{}, backups = <String>{};
  void protect(Json? record) {
    if (record == null) return;
    requireMatch(record['instance'], s.id, 'Deployment');
    if (record['build'] != null) builds.add(checkedId(record['build']));
    if (record['backup'] != null) backups.add(checkedId(record['backup']));
    for (final target in (record['targets'] as Map? ?? {}).values) {
      builds.add(checkedId(target['build']));
    }
  }

  protect(readJson(root, deploymentFile));
  final verified = <_Point>[];
  final dir = Directory(root.inside('backups'));
  var uncertain = false;
  if (dir.existsSync()) {
    for (final folder in dir.listSync(followLinks: false)) {
      if (folder is! Directory) continue;
      final id = p.basename(folder.path);
      try {
        final point = _Point.read(s, id);
        if (point.files.containsKey(deploymentFile)) {
          protect(readJson(root, point.sources[deploymentFile]!));
        }
        verified.add(point);
      } catch (_) {
        if (_idPattern.hasMatch(id)) uncertain = true;
        kept.add('$id · missing or invalid evidence');
      }
    }
  }
  verified.sort((a, b) => b.created.compareTo(a.created));
  final latest = <BackupKind>{};
  for (final point in verified) {
    final name = point.folder;
    if (!latest.add(point.kind) && !backups.contains(point.id)) {
      final files = tree(root.inside(name));
      final allowed = <String>{
        if (point.id.startsWith('config-'))
          'changes.json'
        else if (point.kind == BackupKind.data)
          'data.json'
        else
          'manifest.json',
        for (final path in point.sources.values)
          path.substring(name.length + 1),
        for (final path in point.guards.keys) 'files/$path',
        for (final key in point.database?.keys ?? <String>[]) 'database/$key',
        if (point.kind == BackupKind.safety && point.database != null)
          for (final entry in point.database!.entries)
            if (files['displaced/database/${entry.key}'] == entry.value)
              'displaced/database/${entry.key}',
      };
      if (files.keys.any((f) => !allowed.contains(f))) {
        kept.add('$name · contains rescue or unlisted files');
      } else {
        offer(root, name, 'Backup · ${point.kind.label}', files);
      }
    } else {
      kept.add('$name · latest or referenced restore point');
    }
  }
  if (supportsBuild(s) && !uncertain) {
    final newest = <BuildTarget>{};
    final caches = <String>{};
    for (final c in Candidate.list(s)) {
      final receipt = readJson(
        launcher,
        'storage/versions/${taskDigest(s.id!)}/candidate-${c.id}.json',
      );
      if (receipt?['hash'] != c.hash) {
        kept.add('${c.folder} · unknown receipt');
        continue;
      }
      final cache = c.manifest['cache'];
      final mode = c.manifest['mode'];
      if (cache != null && {'remote', 'local'}.contains(mode)) {
        final name = '.arcane/workspace/$mode/build/${checkedId(cache)}';
        if (caches.add(name) && Directory(root.inside(name)).existsSync()) {
          final files = tree(root.inside(name));
          if (hashMap(files) == c.manifest['cacheHash'] &&
              files.containsKey('CMakeCache.txt')) {
            offer(root, name, 'Generated build cache', files);
          } else {
            kept.add('$name · changed since build');
          }
        }
      }
      final files = tree(root.inside(c.folder));
      final expected = {
        'manifest.json': files['manifest.json'],
        for (final e in c.files.entries) 'files/${e.key}': e.value,
      };
      if (hashMap(files) != hashMap(expected) ||
          !files.containsKey('manifest.json') ||
          builds.contains(c.id) ||
          newest.add(c.target)) {
        kept.add(
          '${c.folder} · retained build, latest candidate or extra files',
        );
      } else {
        offer(root, c.folder, 'Older candidate · ${c.target.title}', files);
      }
    }
  } else if (uncertain) {
    kept.add(
      'Candidates retained until all backup references can be verified.',
    );
  }
  for (final package in dependencies.values.expand((d) => d.packages).toSet()) {
    final dir = 'cache/downloads/${package.key}';
    final file = File(launcher.inside('$dir/${package.filename}'));
    if (!file.existsSync()) continue;
    if (file.lengthSync() == package.bytes &&
        hashFile(file) == package.sha256) {
      offer(launcher, dir, 'Shared download · ${package.filename}', {
        package.filename: package.sha256,
      }, package: package.key);
    }
  }
  items.sort((a, b) => a.key.compareTo(b.key));
  return CleanupPlan._(s, items, kept);
});

Future<void> _remove(CleanupItem item) => Isolate.run(() {
  final paths = PortablePaths(item._base);
  final path = paths.inside(item.key);
  if (item.package == null) {
    requireMatch(
      hashMap(tree(path)),
      hashMap(item._files),
      'Selected directory',
    );
  }
  final parents = <String>{item.key};
  final files = item._files.keys.toList()
    ..sort((a, b) {
      // Retain the manifest as long as possible on an interrupted cleanup.
      int last(String name) => name.endsWith('.json') ? 1 : 0;
      return last(a).compareTo(last(b));
    });
  for (final name in files) {
    final key = '${item.key}/$name';
    requireMatch(
      fileHash(paths, key),
      item._files[name],
      'File selected for cleanup',
    );
    File(paths.inside(key)).deleteSync();
    var dir = p.posix.dirname(key);
    while (dir.startsWith('${item.key}/')) {
      parents.add(dir);
      dir = p.posix.dirname(dir);
    }
  }
  final ordered = parents.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  for (final name in ordered) {
    final dir = Directory(paths.inside(name));
    if (dir.existsSync() && dir.listSync(followLinks: false).isEmpty) {
      dir.deleteSync();
    }
  }
});
