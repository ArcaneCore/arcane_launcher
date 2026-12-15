import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/platform/windows/file_identity.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

class ConfigConflict extends StateError {
  ConfigConflict(String path)
    : super(
        'Changed or unavailable on disk · ${p.basename(path)}. Draft retained.',
      );
}

/// Capture identity on both sides of the read. Replacing a file with an
/// identical copy is a conflict even if the modification time was preserved.
class ConfigSnapshot {
  ConfigSnapshot._(this.path, this._version, this.text, this.digest);
  final String path;
  final Object? _version;
  final String? text, digest;
  bool get exists => _version != null;
  ConfigDocument? parse() => text == null ? null : ConfigDocument.parse(text!);

  static Object? _stat(String path) {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) throw ConfigConflict(path);
    final stat = FileStat.statSync(path);
    final identity = Platform.isWindows ? windowsFileId(path) : stat.changed;
    if (identity == null) throw ConfigConflict(path);
    return (
      PortablePaths.key(path),
      identity,
      stat.modified,
      stat.changed,
      stat.size,
    );
  }

  static ConfigSnapshot read(String path) {
    path = PortablePaths.absolute(path);
    final before = _stat(path);
    if (before == null) return ConfigSnapshot._(path, null, null, null);
    return _capture(path, before, File(path).readAsBytesSync());
  }

  static Future<ConfigSnapshot> open(String path) async {
    path = PortablePaths.absolute(path);
    final before = _stat(path);
    if (before == null) throw ConfigConflict(path);
    return _capture(path, before, await File(path).readAsBytes());
  }

  static ConfigSnapshot _capture(String path, Object before, List<int> bytes) {
    if (_stat(path) != before) throw ConfigConflict(path);
    return ConfigSnapshot._(
      path,
      before,
      ConfigDocument.decode(bytes),
      sha256.convert(bytes).toString(),
    );
  }

  void verify({bool writable = false}) {
    try {
      if (_stat(path) != _version ||
          (exists && hashFile(File(path)) != digest)) {
        throw ConfigConflict(path);
      }
      if (writable &&
          exists &&
          (Platform.isWindows
              ? windowsFileId(path, requireWritable: true) == null
              : FileStat.statSync(path).mode & 0x92 == 0)) {
        throw StateError('Read-only or locked · ${p.basename(path)}');
      }
    } on FileSystemException {
      throw ConfigConflict(path);
    }
  }
}

/// One maintenance lock covers preflight, all replacements and compensation.
/// Backups are plain text. The journal contains only paths, hashes and status.
class ConfigTransaction {
  ConfigTransaction(this.paths, this.server, {this.beforeReplace});
  final PortablePaths paths;
  final ServerEntity server;
  final void Function(int)? beforeReplace;

  void _check(String path) {
    if (FileSystemEntity.isLinkSync(server.root)) throw ConfigConflict(path);
    if (p.isWithin(server.root, path)) {
      PortablePaths(server.root).inside(p.relative(path, from: server.root));
    }
    if (File(path).existsSync()) paths.checkTarget(server.root, path);
  }

  String commit(
    Map<ConfigSnapshot, String> changes,
    Iterable<ConfigSnapshot> guards,
  ) {
    if (changes.isEmpty) throw StateError('No changes to save.');
    final targets = <String>{};
    for (final item in changes.entries) {
      final path = item.key.path;
      if (!targets.add(PortablePaths.key(path)) ||
          !path.toLowerCase().endsWith('.conf')) {
        throw StateError('Ambiguous or unsupported configuration target.');
      }
      final doc = ConfigDocument.parse(item.value);
      if (doc.problems.isNotEmpty ||
          doc.source != item.value ||
          ConfigDocument.parseBytes(utf8.encode(item.value)).source !=
              item.value) {
        throw StateError('Check source before saving · ${p.basename(path)}');
      }
    }
    void checkAll() {
      for (final f in {...guards, ...changes.keys}) {
        _check(f.path);
        f.verify(writable: f.path.toLowerCase().endsWith('.conf'));
      }
    }

    checkAll();
    final root = PortablePaths(server.root);
    final now = DateTime.now().toUtc();
    final id = '${now.microsecondsSinceEpoch}-$pid';
    final folder = 'backups/config-$id';
    final pending = root.inside(configPending);
    if (File(pending).existsSync()) {
      throw StateError('Review the interrupted configuration backup first.');
    }
    final staged = <ConfigSnapshot, File>{};
    final written = <ConfigSnapshot>[];
    final published = <ConfigSnapshot, ConfigSnapshot>{};
    final records = <Json>[];
    final journal = '$folder/changes.json';
    var started = false;
    void record(String status) => saveJson(root, journal, {
      'instance': server.id,
      'created': now.toIso8601String(),
      'status': status,
      'files': records,
      'completed': written.length,
      if (written.isNotEmpty) 'last': records[written.length - 1]['path'],
    });
    try {
      for (final (i, item) in changes.entries.indexed) {
        final f = item.key;
        final bytes = utf8.encode(item.value);
        final backup = '$folder/$i-${p.basename(f.path)}';
        if (f.exists) {
          final copy = File(root.inside(backup));
          copy.parent.createSync(recursive: true);
          copy.createSync(exclusive: true);
          copy.writeAsBytesSync(utf8.encode(f.text!), flush: true);
          if (hashFile(copy) != f.digest) {
            throw StateError('Backup verification failed.');
          }
        }
        records.add({
          'path': paths.encode(f.path, base: server.root),
          if (f.exists) 'backup': backup,
          'before': f.digest,
          'after': sha256.convert(bytes).toString(),
        });
        final tmp = File('${f.path}.$id.tmp')..createSync(exclusive: true);
        staged[f] = tmp;
        tmp.writeAsBytesSync(bytes, flush: true);
        final stagedDoc = ConfigSnapshot.read(tmp.path).parse();
        if (stagedDoc == null ||
            stagedDoc.problems.isNotEmpty ||
            stagedDoc.source != item.value) {
          throw StateError('Staged configuration verification failed.');
        }
      }
      record('prepared');
      checkAll();
      saveJson(root, configPending, {
        'instance': server.id,
        'journal': journal,
      });
      started = true;
      for (final (i, f) in changes.keys.indexed) {
        beforeReplace?.call(i);
        _check(f.path);
        f.verify(writable: true);
        final tmp = staged[f]!;
        if (ConfigSnapshot.read(tmp.path).digest != records[i]['after']) {
          throw StateError('Temporary configuration changed.');
        }
        if (!f.exists && Platform.isWindows) {
          publishNewConfig(tmp.path, f.path);
        } else {
          tmp.renameSync(f.path);
        }
        written.add(f);
        final saved = ConfigSnapshot.read(f.path);
        if (saved.text != changes[f]) {
          throw ConfigConflict(f.path);
        }
        published[f] = saved;
        record('writing');
      }
      for (final f in guards) {
        if (!changes.containsKey(f)) {
          _check(f.path);
          f.verify();
        }
      }
      for (final saved in published.values) {
        _check(saved.path);
        saved.verify();
      }
      record('complete');
      File(pending).deleteSync();
      return root.inside(folder);
    } catch (_) {
      if (started) {
        var recovered = true;
        for (final f in written.reversed) {
          try {
            _check(f.path);
            final current = published[f] ?? (throw ConfigConflict(f.path));
            current.verify();
            if (f.exists) {
              final tmp = staged[f]!..createSync(exclusive: true);
              tmp.writeAsBytesSync(utf8.encode(f.text!), flush: true);
              if (hashFile(tmp) != f.digest) {
                throw StateError('Backup mismatch.');
              }
              current.verify(writable: true);
              tmp.renameSync(f.path);
            } else {
              current.verify(writable: true);
              File(f.path).deleteSync();
            }
            if (ConfigSnapshot.read(f.path).digest != f.digest) {
              throw ConfigConflict(f.path);
            }
          } catch (_) {
            recovered = false;
          }
        }
        record(recovered ? 'rolled back' : 'recovery needed');
        if (recovered) {
          File(pending).deleteSync();
        } else {
          throw StateError(
            'Partial save. Review $journal and restore the verified backup before continuing.',
          );
        }
      }
      rethrow;
    } finally {
      for (final tmp in staged.values) {
        try {
          if (tmp.existsSync()) tmp.deleteSync();
        } on FileSystemException {
          // Never turn a verified commit into a retry on a cleanup error.
        }
      }
    }
  }
}
