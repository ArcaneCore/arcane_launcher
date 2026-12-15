// Build the native targets first (see docs/phase2_validation.md).
import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/model/service_information.dart';
import 'package:arcane_launcher/platform/windows/windows_services.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

void check(bool result, String message) {
  if (!result) throw StateError(message);
}

Future<int> freePort() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = server.port;
  await server.close();
  return port;
}

/// Check the fixture independently of the host. A rejected command must
/// leave the listener running until a valid shutdown arrives.
Future<void> testWorldDelay(Directory temp, WindowsServices runtime) async {
  const timeout = Duration(seconds: 5);
  final port = await freePort();
  File(p.join(temp.path, 'fixture.txt')).writeAsStringSync('world $port');
  final child = await Process.start(
    p.join(temp.path, 'world.exe'),
    const [],
    workingDirectory: temp.path,
  );
  try {
    final messages = child.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    final rejection = messages.firstWhere((s) => s == 'Invalid shutdown delay');
    await child.stdout.first.timeout(timeout);
    child.stdin.writeln('server shutdown 0');
    await child.stdin.flush();
    await rejection.timeout(timeout);
    check(
      runtime.listeners(port).single == child.pid,
      'Zero delay stopped World',
    );
    child.stdin.writeln('server shutdown 1');
    await child.stdin.flush();
    check(
      await child.exitCode.timeout(timeout) == 0,
      'World did not exit cleanly',
    );
    stdout.writeln('World rejected zero delay and accepted one second');
  } finally {
    await child.stdin.close();
    await child.exitCode.timeout(timeout);
  }
}

ServiceSpec restartSpec(String folder, int port) => ServiceSpec(
  ServerEntity(
    id: 'restart',
    root: folder,
    worldServerPath: p.join(folder, 'world.exe'),
  ),
  ServiceKind.world,
  port,
);

Future<void> testManager(PortablePaths bin, Directory temp) async {
  final ports = <int>{};
  while (ports.length < 3) {
    ports.add(await freePort());
  }
  final db = ports.first;
  final auth = ports.elementAt(1);
  final world = ports.last;
  String prepare(String name, int port) {
    final root = Directory(p.join(temp.path, name))..createSync();
    File(p.join(root.path, 'fixture.txt')).writeAsStringSync('$name $port');
    return File(p.join(temp.path, '$name.exe'))
        .copySync(p.join(root.path, '$name.exe'))
        .path;
  }

  final server = ServerEntity(
    id: 'all',
    name: 'Temporary services',
    root: temp.path,
    mysqlData: temp.path,
    mysqldPath: prepare('mysql', db),
    mysqlPort: db,
    authServerPath: prepare('auth', auth),
    authPort: auth,
    worldServerPath: prepare('world', world),
    worldPort: world,
  );
  ServiceManager create() => ServiceManager(
    bin,
    WindowsServices(bin),
    startTimeout: const Duration(seconds: 5),
    stopTimeout: const Duration(seconds: 5),
  );
  var manager = create();
  try {
    final ready = <int>[];
    await manager.start(
      server,
      play: (checkServices) async {
        checkServices();
        for (final kind in ServiceKind.values) {
          final state = manager.state(server.id, kind);
          check(
            state.status == ServiceStatus.running,
            'Failed to reach readiness',
          );
          ready.add(state.processIds.single);
        }
      },
    );
    check(ready.toSet().length == 3, 'Play ran before all services were ready');
    manager.dispose();
    manager = create();
    await manager.refresh(server);
    await manager.start(server);
    for (final kind in ServiceKind.values) {
      check(
        manager.state(server.id, kind).processIds.single == ready[kind.index],
        'Reused wrong PID',
      );
    }
    await manager.stop(server);
    check(!manager.busy(server.id!), 'Services still running');
    stdout.writeln(
      'Full service order, readiness, recovery and reverse stop OK',
    );
  } finally {
    if (manager.busy(server.id!)) await manager.stop(server);
    manager.dispose();
  }
}

Future<void> main(List<String> args) async {
  final bin = PortablePaths(p.absolute('build/windows/x64/runner/Release'));
  final runtime = WindowsServices(bin);
  if (args.isNotEmpty) {
    final spec = restartSpec(args[0], int.parse(args[1]));
    final process = await runtime.launch(spec);
    await Future.wait(
      process.output.map(
        (stream) => stream.first.timeout(const Duration(seconds: 5)),
      ),
    );
    check(
      process.verified && runtime.listeners(spec.port).single == process.pid,
      'Cannot start world',
    );
    process.markReady();
    exit(0);
  }
  final release = runtime.lock('smoke-test');
  try {
    WindowsServices(bin).lock('smoke-test');
    throw Exception('Duplicate lock allowed');
  } on StateError {
    release();
  }
  runtime.lock('smoke-test')();
  final temp = await Directory.systemTemp.createTemp('Arcane 服务 ');
  final live = <ServiceProcess>[];
  try {
    for (final kind in ServiceKind.values) {
      final shared = File('build/windows/x64/tests/Release/service_fixture.exe')
          .copySync(p.join(temp.path, '${kind.name}.exe'));
      final specs = <ServiceSpec>[];
      for (final id in ['A', 'B']) {
        final root = Directory(p.join(temp.path, id))..createSync();
        final exe = kind == ServiceKind.mysql
            ? shared
            : shared.copySync(p.join(root.path, '${kind.name}.exe'));
        final port = await freePort();
        File(p.join(exe.parent.path, 'fixture.txt'))
            .writeAsStringSync('${kind.name} $port');
        final server = ServerEntity(
          id: id,
          root: root.path,
          mysqlData: root.path,
          mysqldPath: exe.path,
          authServerPath: exe.path,
          worldServerPath: exe.path,
        );
        final spec = ServiceSpec(server, kind, port);
        specs.add(spec);
        final process = await runtime.launch(spec);
        live.add(process);
        final logs = process.output.map(
          (stream) => stream
              .map(String.fromCharCodes)
              .first
              .timeout(const Duration(seconds: 5)),
        );
        final lines = await Future.wait(logs);
        check(
          lines.first.contains(kind.marker) && lines.last.contains('stderr'),
          'Missing stream: $lines',
        );
        check(
          process.verified && runtime.listeners(port).single == process.pid,
          'Wrong listener $port',
        );
        if (kind == ServiceKind.mysql) {
          check(
            await runtime.databaseAvailable((host: '127.0.0.1', port: port)),
            'Missing greeting',
          );
          if (id == 'B') {
            final wrong = server.copyWith()..mysqlData = temp.path;
            check(
              runtime.reconnect(ServiceSpec(wrong, kind, port)) == null,
              'Data mismatch',
            );
            try {
              await runtime.launch(ServiceSpec(server, kind, await freePort()));
              throw Exception('Duplicate database allowed');
            } on StateError catch (error) {
              check(
                error.toString().contains('already in use'),
                'Unexpected conflict $error',
              );
            }
          }
        }
        process.markReady();
      }
      for (final spec in specs) {
        final original = live.first;
        final recovered = WindowsServices(bin).reconnect(spec)!;
        check(
          recovered.verified && recovered.previouslyReady,
          'Reconnection failed',
        );
        await recovered.requestStop();
        final code = await original.exitCode.timeout(
          const Duration(seconds: 5),
        );
        check(code == 0, '${kind.name} exited with $code');
        check(
          await recovered.exitCode.timeout(const Duration(seconds: 2)) == 0,
          'Recovered exit code',
        );
        recovered.dispose();
        live.removeAt(0);
        check(runtime.reconnect(spec) == null, 'Stale process retained');
        check(live.every((child) => child.verified), 'Other service disturbed');
      }
      stdout.writeln('${kind.label} isolation, reconnect, shutdown OK');
    }
    await testWorldDelay(temp, runtime);
    final port = await freePort();
    File(p.join(temp.path, 'fixture.txt')).writeAsStringSync('world $port');
    final launcher = await Process.run(Platform.resolvedExecutable, [
      Platform.script.toFilePath(),
      temp.path,
      '$port',
    ]).timeout(const Duration(seconds: 15));
    check(launcher.exitCode == 0, 'Launcher failed: ${launcher.stderr}');
    final retained = runtime.reconnect(restartSpec(temp.path, port))!;
    live.add(retained);
    check(
      retained.verified &&
          retained.previouslyReady &&
          runtime.listeners(port).single == retained.pid,
      'Lost service after launcher exit',
    );
    await retained.requestStop();
    check(
      await retained.exitCode.timeout(const Duration(seconds: 5)) == 0,
      'Lost stdin',
    );
    retained.dispose();
    live.clear();
    stdout.writeln('Launcher exit and world stdin recovery OK');
    await testManager(bin, temp);
  } catch (error, trace) {
    stderr.writeln('$error\n$trace');
    rethrow;
  } finally {
    for (final process in live) {
      if (process.verified) await process.requestStop();
    }
    await Future.wait(live.map((child) => child.exitCode));
    await temp.delete(recursive: true);
  }
}
