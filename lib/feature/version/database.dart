import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/emulator/azeroth_core.dart';
import 'package:arcane_launcher/platform/windows/installer.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

import 'files.dart';

/// Only a private, self-contained MySQL data directory can be cold-copied.
/// Stop the owned server normally first. No password or dump command line.
class ColdDatabase {
  ColdDatabase(this.root, this.data, this.schemas);
  final PortablePaths root;
  final String data;
  final List<String> schemas;

  static Future<ColdDatabase> inspect(
    ServerEntity s, {
    bool forBackup = false,
  }) async {
    final root =
        forBackup && s.local && s.id != null && s.adapter == 'azerothcore'
        ? PortablePaths(s.root)
        : instanceRoot(s);
    final data = relative(s.mysqlData, root.root);
    if (!data.startsWith('database/') ||
        p.basename(s.mysqlData).toLowerCase() != 'data' ||
        !p.equals(root.inside(data), s.mysqlData) ||
        !p.isWithin(root.inside('database'), s.mysqlConfig)) {
      throw StateError(
        'Deployment requires a dedicated local database/.../data and my.ini.',
      );
    }
    root.inside(relative(s.mysqlConfig, root.root));
    final adapter = AzerothCore();
    final warnings = <String>[];
    final ini = await adapter.config(s.mysqlConfig, warnings, mysql: true);
    final configured = ini['datadir'];
    if (configured != null &&
        !p.equals(
          p.normalize(p.join(p.dirname(s.mysqldPath), configured)),
          s.mysqlData,
        )) {
      throw StateError('MySQL datadir does not match the instance.');
    }
    final raw = File(s.mysqlConfig).readAsStringSync();
    if (RegExp(
      r'^\s*(?:!include|(?:loose[-_])?(?:innodb[-_](?:data|log|undo|directories)|keyring|early[-_]plugin|plugin[-_]load|init[-_]file|relay[-_]log|log[-_]bin\s*=))',
      caseSensitive: false,
      multiLine: true,
    ).hasMatch(raw)) {
      throw StateError(
        'Cannot prove MySQL storage is self-contained. Review my.ini.',
      );
    }
    final port = int.parse(ini['port'] ?? '${s.mysqlPort ?? 3306}');
    final schemas = <String, String>{};
    for (final kind in [ServiceKind.auth, ServiceKind.world]) {
      final config = await adapter.config(kind.config(s), warnings);
      for (final key in [
        'LoginDatabaseInfo',
        if (kind == ServiceKind.world) ...[
          'CharacterDatabaseInfo',
          'WorldDatabaseInfo',
        ],
      ]) {
        final parts = config[key]?.split(';') ?? [];
        if (parts.length != 5 ||
            !['127.0.0.1', 'localhost', '::1'].contains(parts.first) ||
            int.tryParse(parts[1]) != port ||
            !RegExp(r'^[A-Za-z0-9_]+$').hasMatch(parts.last) ||
            (schemas[key] != null && schemas[key] != parts.last) ||
            !Directory(root.inside('$data/${parts.last}')).existsSync()) {
          throw StateError(
            'Verify local $key and MySQL ownership before deployment.',
          );
        }
        schemas[key] = parts.last;
      }
    }
    if (warnings.isNotEmpty || schemas.values.toSet().length != 3) {
      throw StateError('Cannot verify all three databases.');
    }
    for (final name in ['ibdata1', 'mysql.ibd', 'auto.cnf']) {
      if (File(root.inside('$data/$name')).lengthSync() == 0) {
        throw StateError('Incomplete MySQL data.');
      }
    }
    return ColdDatabase(root, data, schemas.values.toList());
  }

  Future<Hashes> backup(String folder) async {
    final source = root.inside(data);
    final target = root.inside('$folder/database');
    if (Directory(target).existsSync()) {
      throw StateError('Backup folder already exists.');
    }
    return withReadLease(root.inside('$data/ibdata1'), () async {
      final before = await inspectTree(source, copyTo: target);
      if (before.keys.any((n) => n.endsWith('.isl')) ||
          !before.keys.toSet().containsAll([
            'ibdata1',
            'mysql.ibd',
            'auto.cnf',
          ])) {
        throw StateError('Incomplete or external MySQL storage.');
      }
      requireMatch(
        hashMap(await inspectTree(source)),
        hashMap(before),
        'Stopped MySQL data',
      );
      requireMatch(
        hashMap(await inspectTree(target)),
        hashMap(before),
        'Cold backup',
      );
      return before;
    });
  }

  /// Stage the restored data first. Keep the failed data intact, including
  /// files created by the new version. A crash between renames is resumable.
  Future<void> restore(
    String folder,
    Hashes expected,
    String rescue, {
    String? expectedCurrent,
  }) async {
    final dest = Directory(root.inside(data));
    final original = root.inside('$folder/database');
    final preserved = Directory(root.inside('$rescue/database'));
    final next = Directory(root.inside('$rescue/restore-data'));
    if (preserved.existsSync() && dest.existsSync()) {
      requireMatch(
        hashMap(await inspectTree(dest.path)),
        hashMap(expected),
        'Restored data',
      );
      return;
    }
    if (next.existsSync() &&
        hashMap(await inspectTree(next.path)) != hashMap(expected)) {
      // A process may have stopped halfway through staging. Keep the partial
      // copy for inspection and only restage from a fully verified source.
      requireMatch(
        hashMap(await inspectTree(original)),
        hashMap(expected),
        'Database restore source',
      );
      final partial = root.inside(
        '$rescue/incomplete-${DateTime.now().microsecondsSinceEpoch}-$pid',
      );
      next.renameSync(partial);
    }
    if (!next.existsSync()) {
      await inspectTree(original, copyTo: next.path);
    }
    requireMatch(
      hashMap(await inspectTree(next.path)),
      hashMap(expected),
      'Restaged MySQL data',
    );
    if (!preserved.existsSync()) {
      await withReadLease(root.inside('$data/ibdata1'), () async {
        if (expectedCurrent != null) {
          requireMatch(
            hashMap(await inspectTree(dest.path)),
            expectedCurrent,
            'Database before replacement',
          );
        }
      });
      dest.renameSync(preserved.path);
    }
    next.renameSync(root.inside(data));
    requireMatch(
      hashMap(await inspectTree(dest.path)),
      hashMap(expected),
      'Restored MySQL data',
    );
  }
}

Future<int> sizeOfTree(String directory) => Isolate.run(() {
  var amount = 0;
  for (final entry in Directory(
    directory,
  ).listSync(recursive: true, followLinks: false)) {
    if (entry is Link) throw StateError('Linked files are unsupported.');
    if (entry is File) amount += entry.lengthSync();
  }
  return amount;
});
