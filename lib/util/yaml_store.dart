import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_writer/yaml_writer.dart';

typedef Document = Map<String, Object?>;

/// Only launcher-owned documents participate in recovery. A journal from a
/// copied installation must never be able to target a user's service files.
class YamlStore {
  YamlStore([PortablePaths? paths]) : paths = paths ?? PortablePaths();

  static const index = 'config/instances.yaml';
  static const settings = 'config/settings.yaml';
  static const applications = 'config/applications.yaml';
  static const environment = 'config/environment.yaml';
  static const sources = 'config/sources.yaml';
  static const _journal = 'config/pending.json';
  static final _id = RegExp(r'^[a-zA-Z0-9_-]{1,80}$');

  static String profile(String id) {
    if (!_id.hasMatch(id)) throw const FormatException('Invalid instance ID');
    return 'storage/profiles/$id/instance.yaml';
  }

  final PortablePaths paths;
  String? readOnlyReason;
  bool sessionOnly = false;
  final _seen = <String, String?>{};
  final _writer = YamlWriter();

  File _file(String name) => File(paths.inside(name));
  bool exists(String name) => _file(name).existsSync();

  static void _checkTarget(String name) {
    if (const {
      index,
      settings,
      applications,
      environment,
      sources,
    }.contains(name)) {
      return;
    }
    final parts = name.split('/');
    if (parts.length == 4 && profile(parts[2]) == name) return;
    throw FormatException('Invalid storage target', name);
  }

  Future<String?> _read(String name) async {
    final file = _file(name);
    return await file.exists() ? await file.readAsString() : null;
  }

  static Object? _parse(String text, String name) {
    try {
      // Convert YamlMap/YamlList (including nested nodes) to plain Dart data.
      return jsonDecode(jsonEncode(loadYaml(text)));
    } catch (_) {
      throw FormatException('Invalid YAML in $name');
    }
  }

  /// Legacy input. Missing and empty files are never created or rewritten.
  Future<List<Document>> readList(String name) async {
    final text = await _read(name);
    if (text == null || text.trim().isEmpty) return [];
    final data = _parse(text, name);
    if (data is! List || data.any((row) => row is! Document)) {
      throw FormatException('Expected a list of records in $name');
    }
    return data.cast<Document>();
  }

  Future<Document?> read(String name) async {
    final raw = await _read(name);
    _seen[name] = raw;
    if (raw == null) return null;
    final data = _parse(raw, name);
    if (data is! Document || data['schema_version'] != 1) {
      throw FormatException(
        'Unsupported or damaged $name. Check the file or upgrade Arcane.',
      );
    }
    return data;
  }

  Future<void> _replace(String name, String text) async {
    final file = _file(name);
    await file.parent.create(recursive: true);
    final temp = File(
      '${file.path}.$pid.${Random.secure().nextInt(1 << 31)}.tmp',
    );
    await temp.create(exclusive: true);
    try {
      await temp.writeAsString(text, flush: true);
      final staged = await temp.readAsString();
      if (staged != text) {
        throw FileSystemException('Write verification failed', temp.path);
      }
      if (name.endsWith('.yaml')) _parse(staged, name);
      await temp.rename(_file(name).path);
      if (await _read(name) != text) {
        throw FileSystemException('Replacement verification failed', file.path);
      }
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<void> _locked(Future<void> Function() run) async {
    final lock = _file('config/write.lock');
    await lock.parent.create(recursive: true);
    final handle = await lock.open(mode: FileMode.append);
    try {
      await handle.lock();
      await run();
    } finally {
      await handle.close();
    }
  }

  Future<void> recover() async {
    if (exists(_journal)) await _locked(_rollback);
  }

  /// Do not create a config tree just to display or cancel the first preview.
  Future<void> checkWritable() async {
    final parent = Directory(paths.inside('config'));
    final dir = parent.existsSync() ? parent.path : paths.root;
    final probe = File(
      paths.inside(
        '.arcane-$pid-${Random.secure().nextInt(1 << 31)}.tmp',
        base: dir,
      ),
    );
    try {
      await probe.create(exclusive: true);
      await probe.delete();
    } on FileSystemException catch (error) {
      readOnlyReason =
          'Read-only · $dir\nPath edits and selection apply to this session only. $error';
      sessionOnly = true;
    }
  }

  Future<void> _rollback() async {
    final raw = await _read(_journal);
    if (raw == null) return;
    final journal = jsonDecode(raw) as Document;
    if (journal['schema_version'] != 1) {
      throw const FormatException('Unsupported recovery journal');
    }
    final changes = (journal['changes'] as Map).cast<String, Document>();
    for (final name in changes.keys) {
      _checkTarget(name);
    }
    for (final entry in changes.entries.toList().reversed) {
      final name = entry.key;
      final previous = entry.value['before'] as String?;
      final current = await _read(name);
      if (current == previous) continue;
      if (current != entry.value['after']) {
        throw StateError(
          'File changed during recovery. Check ${_file(name).path}',
        );
      }
      if (previous == null) {
        await _file(name).delete();
      } else {
        await _replace(name, previous);
      }
    }
    await _file(_journal).delete();
  }

  /// Keep the previous revision and publish the index last. An interruption
  /// before journal removal is rolled back on the next launch.
  Future<void> commit(Map<String, Document> documents) async {
    if (readOnlyReason != null) throw StateError(readOnlyReason!);
    await _locked(() async {
      if (exists(_journal)) {
        throw StateError('Pending recovery. Restart Arcane.');
      }
      final changes = <String, Map<String, String?>>{};
      for (final entry in documents.entries) {
        final name = entry.key;
        _checkTarget(name);
        final before = await _read(name);
        if (_seen[name] != before) {
          throw StateError(
            'File already exists or changed. Reload ${_file(name).path}',
          );
        }
        final after = _writer.write(entry.value);
        if (entry.value['schema_version'] != 1 ||
            jsonEncode(_parse(after, name)) != jsonEncode(entry.value)) {
          throw FormatException('Cannot safely encode $name');
        }
        if (before != after) changes[name] = {'before': before, 'after': after};
      }
      if (changes.isEmpty) return;
      for (final entry in changes.entries) {
        final before = entry.value['before'];
        if (before != null) await _replace('${entry.key}.bak', before);
      }
      await _replace(
        _journal,
        jsonEncode({'schema_version': 1, 'changes': changes}),
      );
      try {
        for (final entry in changes.entries) {
          await _replace(entry.key, entry.value['after']!);
        }
        await _file(_journal).delete();
      } catch (_) {
        await _rollback();
        rethrow;
      }
      for (final entry in changes.entries) {
        _seen[entry.key] = entry.value['after'];
      }
    });
  }
}
