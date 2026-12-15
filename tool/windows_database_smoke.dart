import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/dependency_installer.dart';
import 'package:arcane_launcher/feature/environment/package_cache.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/feature/recovery/recovery.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/version/database.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:arcane_launcher/platform/windows/windows_services.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';

/// Only accepts the pinned MySQL ZIP. Never connect to an existing instance.
/// A random Windows shared-memory channel is the only enabled transport.
Future<void> main(List<String> args) async {
  final history = args.length == 2 && args.last == '--history';
  if (!Platform.isWindows || (args.length != 1 && !history)) {
    throw ArgumentError('Pass the MySQL ZIP on Windows.');
  }
  final archive = File(args.first).absolute;
  if (!archive.existsSync()) throw ArgumentError('Missing local MySQL ZIP.');
  final temp = await Directory.systemTemp.createTemp('Arcane SQL ');
  final root = PortablePaths(temp.path);
  final queue = TaskQueue(root);
  final services = ServiceManager(root, WindowsServices(root));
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
    final servers = ServerViewModel(InstanceRepository(YamlStore(root)));
    final recovery = RecoveryManager(servers, services, queue);
    Future<void> success(TaskRecord task) async {
      await queue.wait(task);
      if (task.status != TaskStatus.succeeded) {
        throw StateError(queue.log(task));
      }
    }

    String sample(String name, String value) {
      final f = File(root.inside(name))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
      return f.path;
    }

    late String point;
    late Map<String, String> before;
    if (history) {
      final ports = <int>{};
      while (ports.length < 3) {
        final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        ports.add(socket.port);
        await socket.close();
      }
      final port = ports.first;
      final login =
          'LoginDatabaseInfo = "127.0.0.1;$port;fixture;sample;auth"\nSourceDirectory = "./sql-source"\n';
      await servers.store(
        ServerEntity(
          id: 'smoke',
          name: 'Isolated MySQL',
          root: root.root,
          adapter: 'azerothcore',
          mysqldPath: exe('mysqld'),
          mysqlData: data,
          mysqlPort: port,
          authPort: ports.elementAt(1),
          worldPort: ports.last,
          mysqlConfig: sample(
            'database/my.ini',
            '[mysqld]\nport=$port\nskip-log-bin\n',
          ),
          authServerPath: sample('core/authserver.exe', 'auth version 1'),
          worldServerPath: sample('core/worldserver.exe', 'world version 1'),
          authServerConfig: sample('core/configs/authserver.conf', login),
          worldServerConfig: sample(
            'core/configs/worldserver.conf',
            '${login}WorldDatabaseInfo = "127.0.0.1;$port;fixture;sample;world"\nCharacterDatabaseInfo = "127.0.0.1;$port;fixture;sample;characters"\n',
          ),
        ),
      );
      sample('core/configs/modules/lab.conf', 'Rate = 1');
      sample('core/sql-source/data/sql/lab.sql', 'SELECT 42;');
      final plan = await recovery.previewBackup('smoke', full: true);
      await success(recovery.create(plan));
      final entry = (await recovery.history('smoke')).single;
      point = entry.folder;
      stdout.writeln(
        'Verified historical point · ${entry.count} files, ${entry.bytes} bytes',
      );
      sample('core/configs/modules/lab.conf', 'Rate = 9');
      sample('core/sql-source/data/sql/lab.sql', 'SELECT 99;');
      sample('core/worldserver.exe', 'world version 2');
    } else {
      before = await store.backup(backup);
      stdout.writeln('Verified cold backup · ${before.length} files');
    }
    await session(
      [
        for (final name in names)
          'UPDATE $name.fixture SET id=99; ALTER TABLE $name.fixture ADD COLUMN migrated INT;',
      ].join(),
    );
    if (history) {
      final plan = await recovery.previewRestore('smoke', point);
      if (!plan.paired || plan.schemas.length != 3) {
        throw StateError('Missing database in review.');
      }
      await success(recovery.restore(plan));
      if (File(root.inside('core/configs/modules/lab.conf'))
                  .readAsStringSync() !=
              'Rate = 1' ||
          File(root.inside('core/sql-source/data/sql/lab.sql'))
                  .readAsStringSync() !=
              'SELECT 42;' ||
          File(root.inside('core/worldserver.exe')).readAsStringSync() !=
              'world version 1' ||
          !(await recovery.history('smoke'))
              .any((entry) => entry.kind == BackupKind.safety)) {
        throw StateError(
          'Configuration, program, SQL or safety snapshot mismatch.',
        );
      }
      stdout.writeln(
        'Paired SQL, version and module configuration restored. Safety copy verified.',
      );
    } else {
      await store.restore(backup, before, '$backup/rescue');
    }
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
    services.dispose();
    await queue.dispose();
    await temp.delete(recursive: true);
  }
}
