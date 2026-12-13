import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/dependency_installer.dart';
import 'package:arcane_launcher/feature/environment/package_cache.dart';
import 'package:arcane_launcher/feature/version/database.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';

/// Only accepts the pinned MySQL ZIP. Never connect to an existing instance.
/// A random Windows shared-memory channel is the only enabled transport.
Future<void> main(List<String> args) async {
  if (!Platform.isWindows || args.length != 1) {
    throw ArgumentError('Pass the MySQL ZIP on Windows.');
  }
  final archive = File(args.single).absolute;
  if (!archive.existsSync()) throw ArgumentError('Missing local MySQL ZIP.');
  final temp = await Directory.systemTemp.createTemp('Arcane SQL ');
  final root = PortablePaths(temp.path);
  final queue = TaskQueue(root);
  final def = Component.mysql.definition;
  String exe(String name) => root.inside('${def.location}/bin/$name.exe');
  const folder = 'database/data';
  final data = root.inside(folder);
  final key = 'Arcane${DateTime.now().microsecondsSinceEpoch}';
  final options = [
    '--no-defaults',
    '--datadir=$data',
    '--skip-networking',
    '--mysqlx=OFF',
    '--shared-memory',
    '--shared-memory-base-name=$key',
    '--skip-log-bin',
    '--console',
  ];
  Future<String> mysql(String sql) async {
    final result = await Process.run(exe('mysql'), [
      '--no-defaults',
      '--no-login-paths',
      '--protocol=MEMORY',
      '--shared-memory-base-name=$key',
      '--user=root',
      '--skip-password',
      '--batch',
      '-N',
      '-e',
      sql,
    ], workingDirectory: root.root);
    if (result.exitCode != 0) throw StateError('${result.stderr}');
    return result.stdout.toString().trim();
  }

  Process? child;
  Future<String> session(String sql) async {
    final process = child = await Process.start(exe('mysqld'), [
      ...options,
      '--no-monitor',
    ], workingDirectory: root.root);
    final output = process.stdout.drain<void>();
    final errors = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .asBroadcastStream();
    final diagnostics = <String>[];
    final sub = errors.listen(diagnostics.add);
    try {
      await errors
          .firstWhere((s) => s.contains('ready for connections'))
          .timeout(const Duration(seconds: 40));
      if (!(await mysql('SELECT @@datadir'))
          .replaceAll(r'\\', r'\')
          .contains(temp.path)) {
        throw StateError('Unexpected database path.');
      }
      final result = await mysql(sql);
      await mysql('SHUTDOWN');
      final code = await process.exitCode.timeout(const Duration(seconds: 40));
      await output;
      child = null;
      if (code != 0) throw StateError('Unclean shutdown.');
      return result;
    } catch (_) {
      stderr.writeln(diagnostics.join('\n'));
      rethrow;
    } finally {
      await sub.cancel();
    }
  }

  try {
    final task = queue.submit(
      instanceId: 'smoke',
      instanceName: 'Disposable database',
      operation: 'Verify MySQL',
      digest: def.package.key,
      run: (ctx) async {
        await DependencyInstaller(
          PackageCache(root),
          WindowsToolchain(root),
        ).install(def, ctx, local: archive);
      },
    );
    await queue.wait(task);
    if (task.error != null) throw StateError(queue.log(task));
    Directory(data).createSync(recursive: true);
    final init = await Process.run(exe('mysqld'), [
      ...options,
      '--initialize-insecure',
    ], workingDirectory: root.root);
    if (init.exitCode != 0) throw StateError('${init.stderr}');
    const names = ['auth', 'characters', 'world', 'module'];
    await session(
      [
        for (final name in names)
          'CREATE DATABASE $name; CREATE TABLE $name.fixture(id INT PRIMARY KEY); INSERT INTO $name.fixture VALUES(42);',
      ].join(),
    );
    final store = ColdDatabase(root, folder, names);
    const backup = 'backups/drill';
    final before = await store.backup(backup);
    stdout.writeln('Verified cold backup · ${before.length} files');
    await session(
      [
        for (final name in names)
          'UPDATE $name.fixture SET id=99; ALTER TABLE $name.fixture ADD COLUMN migrated INT;',
      ].join(),
    );
    await store.restore(backup, before, '$backup/rescue');
    final records = await session(
      [for (final name in names) 'SELECT * FROM $name.fixture;'].join(),
    );
    if (const LineSplitter().convert(records).join(',') != '42,42,42,42') {
      throw StateError('Original schema and rows did not match.');
    }
    stdout.writeln(
      'Recovered all four schemas and original rows in an isolated MySQL ${def.version} instance.',
    );
  } finally {
    if (child != null) {
      child!.kill();
      await child!.exitCode;
    }
    await queue.dispose();
    await temp.delete(recursive: true);
  }
}
