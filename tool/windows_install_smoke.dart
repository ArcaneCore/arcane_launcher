import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/core/task_process.dart';
import 'package:arcane_launcher/feature/installation/configuration.dart';
import 'package:arcane_launcher/feature/installation/extraction.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/dependency_installer.dart';
import 'package:arcane_launcher/feature/environment/package_cache.dart';
import 'package:arcane_launcher/feature/installation/database.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:arcane_launcher/platform/windows/windows_services.dart';
import 'package:arcane_launcher/schema/server.dart';

Future<void> main(List<String> args) async {
  if (!Platform.isWindows || args.isEmpty || args.length > 2) {
    throw ArgumentError(
      'Pass the pinned MySQL ZIP and optionally a trusted staged files directory.',
    );
  }
  final temp = await Directory.systemTemp.createTemp('Arcane P6 ');
  final paths = PortablePaths(temp.path);
  final queue = TaskQueue(paths);
  final services = ServiceManager(paths, WindowsServices(paths));
  final installer = DependencyInstaller(
    PackageCache(paths),
    WindowsToolchain(paths),
  );
  final socket = await ServerSocket.bind('127.0.0.1', 0);
  final auth = await ServerSocket.bind('127.0.0.1', 0);
  final s = ServerEntity(
    authPort: auth.port,
    worldPort: 8085,
    authServerPath: args.length == 2 ? paths.inside('core/authserver.exe') : '',
    authServerConfig: paths.inside('core/configs/authserver.conf'),
    authServerLog: paths.inside('core/Auth.log'),
    id: 'smoke',
    name: 'Fresh',
    adapter: 'azerothcore',
    mode: InstanceMode.source,
    root: temp.path,
    sourcePath: paths.inside('code'),
    mysqlConfig: paths.inside('database/my.ini'),
    mysqlData: paths.inside('database/data'),
    mysqlPort: socket.port,
    mysqldPath: paths.inside(
      '${Component.mysql.definition.location}/bin/mysqld.exe',
    ),
  );
  await socket.close();
  await auth.close();
  try {
    File('build/windows/x64/runner/Release/arcane_service.exe')
        .copySync(paths.inside('arcane_service.exe'));
    final task = queue.submit(
      instanceId: s.id!,
      instanceName: s.name,
      operation: 'New MySQL',
      digest: 'test',
      run: (ctx) async {
        await installer.install(
          Component.mysql.definition,
          ctx,
          local: File(args.first).absolute,
        );
        final db = InitialDatabase(s);
        await db.create(ctx);
        final password = db.servicePassword;
        if (args.length == 2) {
          final stage = '.arcane/staging/${ctx.task.id}';
          final files = await inspectTree(
            Directory(args.last).absolute.path,
            copyTo: paths.inside('core'),
          );
          Candidate.validate(BuildTarget.all, files);
          for (final name in files.keys.where(
            (n) => n.endsWith('.conf.dist'),
          )) {
            final dest = File(paths.inside('$stage/files/$name'));
            dest.parent.createSync(recursive: true);
            File(paths.inside('core/$name')).copySync(dest.path);
          }
          saveJson(paths, '$stage/manifest.json', {
            'build': ctx.task.id,
            'instance': s.id,
            'files': files,
          });
          writeMissing(
            PortablePaths(paths.inside('core')),
            initialConfigs(s, Candidate.read(s, ctx.task.id), password),
            resume: false,
          );
          final client = File(paths.inside('client/Wow.exe'))
            ..createSync(recursive: true);
          Directory(paths.inside('client/Data')).createSync();
          final original = File(paths.inside('core/data/dbc/Map.dbc'))
            ..createSync(recursive: true)
            ..writeAsStringSync('original');
          var rejected = false;
          try {
            await Extraction(
              paths,
              paths.inside('core'),
              paths.inside('core/data'),
              client.path,
              {DataSet.dbc},
            ).extract(ctx, () async {});
          } on StateError {
            rejected = true;
          }
          if (!rejected ||
              original.readAsStringSync() != 'original' ||
              tree(client.parent.path).length != 1) {
            throw StateError('Invalid client was not safely rejected.');
          }
          stdout.writeln(
            'Missing client data rejected. Old DBC and client intact.',
          );
          try {
            await services.start(s, only: ServiceKind.mysql);
            await db.verify(ctx);
            await services.start(s, only: ServiceKind.auth);
            await db.verify(ctx, realm: true);
            stdout.writeln('Auth ready and local realm verified.');
            await services.stop(s, only: ServiceKind.auth);
            try {
              await runTool(
                ctx,
                paths.inside('core/tools/dbimport.exe'),
                ['-c', 'configs/dbimport.conf'],
                directory: paths.inside('core'),
                streamLog: true,
                timeout: const Duration(minutes: 30),
              );
            } catch (_) {
              final log = File(paths.inside('core/DBImport.log'));
              if (log.existsSync()) {
                stderr.writeln(
                  redact(
                    log
                        .readAsLinesSync()
                        .reversed
                        .take(12)
                        .join('\n')
                        .replaceAll(password, '***'),
                  ),
                );
              }
              rethrow;
            }
            final tables = await runTool(ctx, db.client, [
              '--defaults-file=${paths.inside("database/service.cnf")}',
              '--no-login-paths',
              '--protocol=TCP',
              '--host=127.0.0.1',
              '--port=${s.mysqlPort}',
              '--batch',
              '--skip-column-names',
              '-e',
              "SELECT COUNT(*) FROM information_schema.tables WHERE (table_schema, table_name) IN (('acore_auth','account'),('acore_characters','characters'),('acore_world','creature_template'))",
            ], quiet: true);
            requireMatch(tables, '3', 'Imported schema tables');
            stdout.writeln('dbimport finished. Verified all three schemas.');
          } finally {
            await services.stop(s);
          }
        }
        for (var i = 0; i < 2; i++) {
          try {
            await services.start(s, only: ServiceKind.mysql);
            await db.verify(ctx);
          } finally {
            await services.stop(s, only: ServiceKind.mysql);
          }
          var blocked = false;
          try {
            await db.create(ctx);
          } on StateError {
            blocked = true;
          }
          if (!blocked ||
              db.servicePassword != password ||
              queue.log(ctx.task).contains(password)) {
            throw StateError('Database protection failed');
          }
        }
      },
    );
    await queue.wait(task);
    if (task.error != null) {
      throw StateError(
        queue.log(task).replaceAll(RegExp(r'[a-f0-9]{48}'), '***'),
      );
    }
    stdout.writeln(
      'Local MySQL verified twice on ${s.mysqlPort}, three schemas, repeat initialization refused.',
    );
  } finally {
    await queue.dispose();
    final stopped = !services.busy(s.id!);
    services.dispose();
    if (stopped) {
      await temp.delete(recursive: true);
    }
  }
}
