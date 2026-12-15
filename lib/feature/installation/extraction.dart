import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/emulator/azeroth_core.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

enum DataSet {
  maps('maps', ['.map'], 1),
  dbc('dbc', ['Map.dbc'], 2),
  cameras('Cameras', ['.m2'], 4),
  vmaps('vmaps', ['.vmtree', '.vmtile']),
  mmaps('mmaps', ['.mmap', '.mmtile']);

  const DataSet(this.folder, this.requiredFiles, [this.mask = 0]);
  final String folder;
  final List<String> requiredFiles;
  final int mask;
}

typedef ExtractRunner = Future<void> Function(
  TaskContext,
  String,
  List<String>,
  String,
);
Future<void> _run(
  TaskContext ctx,
  String exe,
  List<String> args,
  String cwd,
) async {
  await runTool(
    ctx,
    exe,
    args,
    directory: cwd,
    timeout: const Duration(hours: 24),
    streamLog: true,
  );
}

const extractionJournal = '.arcane/extraction.json';

/// Work and backups live on the instance volume. No tools, config or output
/// are written to the game client. Standalone mmaps uses private input copies.
class Extraction {
  Extraction(
    this.root,
    this.runtime,
    this.data,
    this.client,
    Set<DataSet> selected, {
    this.instance,
    ExtractRunner? run,
  }) : run = run ?? _run,
       selected = Set.unmodifiable(selected) {
    if (selected.isEmpty) throw StateError('Choose at least one data set.');
    for (final path in [runtime, data]) {
      root.inside(relative(path, root.root));
    }
  }
  final PortablePaths root;
  final String runtime, data, client;
  final String? instance;
  final Set<DataSet> selected;
  final ExtractRunner run;

  static Future<Extraction> fromServer(
    ServerEntity s,
    Set<DataSet> sets, {
    ExtractRunner? runner,
  }) async {
    if (!s.local ||
        s.root.isEmpty ||
        s.worldServerPath.isEmpty ||
        s.worldServerConfig.isEmpty ||
        s.worldServerConfig.endsWith('.dist')) {
      throw StateError(
        'Select a live World configuration and matching extraction tools first.',
      );
    }
    final warnings = <String>[];
    final values = await AzerothCore().config(s.worldServerConfig, warnings);
    if (warnings.isNotEmpty || !values.containsKey('DataDir')) {
      throw StateError('Verify DataDir in the World configuration.');
    }
    final runtime = p.dirname(s.worldServerPath);
    final dest = p.normalize(p.join(runtime, values['DataDir']!));
    return Extraction(
      PortablePaths(s.root),
      runtime,
      dest,
      s.clientPath,
      sets,
      instance: s.id,
      run: runner,
    );
  }

  String _tool(String name) {
    for (final folder in [p.join(runtime, 'tools'), runtime]) {
      final file = root.inside(relative(p.join(folder, name), root.root));
      if (File(file).existsSync()) return file;
    }
    throw StateError(
      'Missing $name. Supply matching tools in ${p.join(runtime, "tools")}.',
    );
  }

  void check() {
    if (selected.any((s) => s != DataSet.mmaps) &&
        (!File(client).existsSync() ||
            !Directory(p.join(p.dirname(client), 'Data')).existsSync())) {
      throw StateError(
        'Choose the game executable next to the client Data folder.',
      );
    }
    if (selected.any((s) => s.mask > 0)) _tool('map_extractor.exe');
    if (selected.contains(DataSet.vmaps)) {
      _tool('vmap4_extractor.exe');
      _tool('vmap4_assembler.exe');
    }
    if (selected.contains(DataSet.mmaps)) {
      _tool('mmaps_generator.exe');
      _mmapConfig();
      for (final set in [DataSet.maps, DataSet.vmaps]) {
        if (!selected.contains(set)) _validate(data, set);
      }
    }
  }

  String _mmapConfig() {
    String source;
    try {
      source = _tool('mmaps-config.yaml');
    } on StateError {
      source = _tool('mmaps-config.yaml.dist');
    }
    final text = File(source).readAsStringSync();
    final key = RegExp(
      r'^([ \t]*dataDir:[ \t]*)(?:"[^"\r\n]*"|[^#\s]+)(?=[ \t]*(?:#.*)?\r?$)',
      multiLine: true,
    );
    if (key.allMatches(text).length != 1) {
      throw StateError('Check dataDir in $source.');
    }
    return text.replaceFirstMapped(key, (m) => '${m[1]}"./"');
  }

  static Future<void> verifyAll(String base) => Isolate.run(() {
    for (final set in DataSet.values) {
      _validate(base, set);
    }
  });

  static void _validate(String base, DataSet set) {
    final folder = Directory(PortablePaths(base).inside(set.folder));
    final files = folder.existsSync()
        ? folder.listSync(followLinks: false).whereType<File>().toList()
        : <File>[];
    for (final suffix in set.requiredFiles) {
      if (!files.any(
        (f) =>
            (suffix.startsWith('.')
                ? f.path.toLowerCase().endsWith(suffix)
                : p.basename(f.path).toLowerCase() == suffix.toLowerCase()) &&
            f.lengthSync() > 0,
      )) {
        throw StateError('Incomplete ${set.folder} · missing $suffix.');
      }
    }
  }

  Future<void> extract(
    TaskContext ctx,
    Future<void> Function() stopped, {
    bool initial = false,
  }) async {
    check();
    final id = ctx.task.id;
    final work = Directory(root.inside('.arcane/extract/$id'));
    if (work.existsSync()) {
      throw StateError('Extraction work directory already exists.');
    }
    final out = PortablePaths(work.path);
    final source = p.dirname(client);
    final destination = PortablePaths(data);
    final paths = [for (final set in selected) set.folder];
    final before = await _digests(destination, paths);
    if (initial && before.isNotEmpty) {
      throw StateError('Unexpected existing map data.');
    }
    Future<void> invoke(String name, List<String> args) async {
      ctx.step('Extracting · $name');
      await run(ctx, _tool('$name.exe'), args, work.path);
    }

    work.createSync(recursive: true);
    try {
      final mask = selected.fold(0, (m, s) => m | s.mask);
      if (mask != 0) {
        await invoke('map_extractor', ['-i', source, '-e', '$mask']);
        for (final set in selected.where((s) => s.mask > 0)) {
          _validate(out.root, set);
        }
      }
      if (selected.contains(DataSet.vmaps)) {
        await invoke('vmap4_extractor', ['-d', p.join(source, 'Data')]);
        if (!Directory(out.inside('Buildings')).existsSync()) {
          throw StateError('Missing Buildings output.');
        }
        Directory(out.inside('vmaps')).createSync();
        await invoke('vmap4_assembler', ['Buildings', 'vmaps']);
        _validate(out.root, DataSet.vmaps);
      }
      if (selected.contains(DataSet.mmaps)) {
        for (final set in [DataSet.maps, DataSet.vmaps]) {
          if (!selected.contains(set)) {
            ctx.step('Copying ${set.folder} for pathfinding');
            await inspectTree(
              destination.inside(set.folder),
              copyTo: out.inside(set.folder),
            );
            _validate(out.root, set);
          }
        }
        File(out.inside('mmaps-config.yaml'))
          ..createSync(exclusive: true)
          ..writeAsStringSync(_mmapConfig());
        Directory(out.inside('mmaps')).createSync();
        await invoke('mmaps_generator', [
          '--config',
          'mmaps-config.yaml',
          '--silent',
        ]);
        _validate(out.root, DataSet.mmaps);
      }
      ctx.step('Verifying extracted files');
      final after = await _digests(out, paths);
      if (after.length != paths.length) {
        throw StateError('Incomplete extraction.');
      }
      requireMatch(
        hashMap(await _digests(destination, paths)),
        hashMap(before),
        'Current data',
      );
      await stopped();
      ctx.check();
      root.inside(relative(data, root.root));
      Directory(data).createSync(recursive: true);
      if (!initial) {
        ctx.commit('Backing up and replacing selected data');
        if (readJson(root, extractionJournal) != null) {
          throw StateError('Restore the previous data first.');
        }
        saveJson(root, extractionJournal, {
          'id': id,
          'instance': instance,
          'created': DateTime.now().toUtc().toIso8601String(),
          'dest': relative(data, root.root),
          'before': before,
          'after': after,
        });
      }
      try {
        for (final name in paths) {
          final current = Directory(destination.inside(name));
          if (before.containsKey(name)) {
            final backup = root.inside('backups/extract-$id/$name');
            Directory(p.dirname(backup)).createSync(recursive: true);
            current.renameSync(backup);
          }
          Directory(out.inside(name)).renameSync(current.path);
        }
        if (!initial) {
          if (before.isNotEmpty && instance != null) {
            final record = readJson(root, extractionJournal)!;
            saveJson(root, 'backups/extract-$id/data.json', record);
          }
          File(root.inside(extractionJournal)).deleteSync();
        }
      } catch (_) {
        if (!initial) await restore();
        rethrow;
      }
    } finally {
      if (work.existsSync() &&
          !File(root.inside(extractionJournal)).existsSync()) {
        await Directory(root.inside('.arcane/extract/$id'))
            .delete(recursive: true);
      }
    }
  }

  static Future<Hashes> _digests(PortablePaths base, List<String> names) =>
      Isolate.run(() {
        final hashes = <String, String>{};
        for (final name in names) {
          final path = base.inside(name);
          if (File(path).existsSync()) {
            throw StateError('Expected a directory · $name');
          }
          if (Directory(path).existsSync()) hashes[name] = hashMap(tree(path));
        }
        return hashes;
      });

  Future<void> restore() async {
    final journal = readJson(root, extractionJournal)!;
    final id = checkedId(journal['id']);
    requireMatch(relative(data, root.root), journal['dest'], 'DataDir');
    final before = Hashes.from(journal['before']);
    final after = Hashes.from(journal['after']);
    final dest = PortablePaths(data);
    for (final name in after.keys) {
      if (!DataSet.values.any((s) => s.folder == name)) {
        throw StateError('Unknown data set.');
      }
      final backup = Directory(root.inside('backups/extract-$id/$name'));
      final previous = before[name];
      final now = (await _digests(dest, [name]))[name];
      if (now == previous && !backup.existsSync()) continue;
      if (previous != null) {
        requireMatch(
          hashMap(await inspectTree(backup.path)),
          previous,
          'Backup $name',
        );
      }
      final current = Directory(dest.inside(name));
      if (now != null) {
        requireMatch(now, after[name], 'Replaced $name');
        current.renameSync(root.inside('.arcane/extract/$id/$name'));
      }
      if (previous != null) backup.renameSync(current.path);
    }
    File(root.inside(extractionJournal)).deleteSync();
  }
}
