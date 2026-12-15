import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/config/transaction.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/feature/recovery/recovery.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/platform/windows/windows_services.dart';
import 'package:arcane_launcher/schema/application.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/process_util.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/application_view_model.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:path/path.dart' as p;

const _id = 'release-lab';
const _instance = 'instances/霜雪 Lab';
const _original = '\uFEFFRate.XP.Kill = 1  # original\r\nDataDir = "./data"\n';
const _edited = '\uFEFFRate.XP.Kill = 2.5  # original\r\nDataDir = "./data"\n';

void _check(bool value, String message) {
  if (!value) throw StateError(message);
}

class _Offline extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('Network access attempted in the offline drill.');
}

/// Driven by windows_release_drill.ps1. Only run the native fixture built in
/// this checkout, under a new marked test directory on the requested volume.
Future<void> main(List<String> args) async {
  if (!Platform.isWindows ||
      args.length != 2 ||
      !['seed', 'interrupt', 'verify'].contains(args.first)) {
    throw ArgumentError('Use tool/windows_release_drill.ps1 on Windows.');
  }
  HttpOverrides.global = _Offline();
  final root = PortablePaths(args.last);
  final marker = File(root.inside('release-drill.marker'));
  _check(
    p.basename(root.root).startsWith('Arcane P10 ') &&
        marker.readAsStringSync().trim() == 'isolated-arcane-drill',
    'Not a release drill folder.',
  );
  final fixture = File(
    p.absolute('build/windows/x64/tests/Release/service_fixture.exe'),
  );
  final store = YamlStore(root);
  final repository = InstanceRepository(store);
  final servers = ServerViewModel(repository);
  final settings = SettingViewModel(store);
  final apps = ApplicationViewModel(store, ProcessUtil());
  final paths = PortablePaths(root.inside(_instance));
  final data = paths.inside('database/data');
  final world = paths.inside('world/worldserver.conf');
  if (args.first == 'seed') {
    _check(
      !store.exists(YamlStore.index) && !Directory(paths.root).existsSync(),
      'Existing profile.',
    );
    final ports = <int>{};
    while (ports.length < 3) {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      ports.add(socket.port);
      await socket.close();
    }
    String copy(ServiceKind kind) {
      final folder = Directory(paths.inside(kind.name))
        ..createSync(recursive: true);
      File(p.join(folder.path, 'fixture.txt'))
          .writeAsStringSync('${kind.name} ${ports.elementAt(kind.index)}');
      return fixture.copySync(p.join(folder.path, '${kind.name}.exe')).path;
    }

    Directory(data).createSync(recursive: true);
    final s = ServerEntity(
      id: _id,
      name: '霜雪 Lab',
      root: paths.root,
      version: '3.3.5a',
      active: true,
      mysqldPath: copy(ServiceKind.mysql),
      mysqlPort: ports.first,
      mysqlData: data,
      authServerPath: copy(ServiceKind.auth),
      authPort: ports.elementAt(1),
      worldServerPath: copy(ServiceKind.world),
      worldPort: ports.last,
      worldServerConfig: world,
      authServerConfig: paths.inside('auth/authserver.conf'),
    );
    Directory(paths.inside('world/data/dbc')).createSync(recursive: true);
    File(paths.inside('world/data/dbc/Map.dbc')).writeAsStringSync('test data');
    Directory(paths.inside('world/modules')).createSync();
    File(paths.inside('world/modules/frost.conf'))
        .writeAsStringSync('Enabled = 1');
    File(s.authServerConfig).writeAsStringSync('MaxPingTime = 30');
    File(world).writeAsStringSync(_original);
    await repository.save([s], changed: [s], migrating: true);
    await settings.updateColor(0xff639ced);
    await apps.store(
      ApplicationEntity(
        name: 'Fixture',
        path: fixture.copySync(root.inside('test-tool.exe')).path,
      ),
    );
    ConfigTransaction(
      root,
      s,
    ).commit({ConfigSnapshot.read(world): _edited}, []);
    stdout.writeln(
      'Portable P9 fixture, relative profile, theme, tool, module, data and configuration backup created.',
    );
    return;
  }

  await store.recover();
  await servers.fetch();
  await apps.fetch();
  await settings.fetch();
  final server = servers.activeServer;
  _check(
    server.id == _id &&
        p.equals(server.root, paths.root) &&
        p.equals(server.worldServerConfig, world) &&
        p.equals(server.mysqlData, data),
    'Moved instance identity mismatch.',
  );
  _check(
    settings.setting.color == 0xff639ced &&
        p.equals(apps.applications.single.path, root.inside('test-tool.exe')),
    'Moved settings or shortcut mismatch.',
  );
  _check(
    File(paths.inside('world/modules/frost.conf')).readAsStringSync() ==
            'Enabled = 1' &&
        File(paths.inside('world/data/dbc/Map.dbc')).readAsStringSync() ==
            'test data',
    'Module or game data mismatch.',
  );
  final interrupt = args.first == 'interrupt';
  _check(
    ConfigSnapshot.read(world).text == (interrupt ? _edited : _original),
    'Unexpected state after upgrade or interruption.',
  );
  for (final kind in ServiceKind.values) {
    final path = kind.executable(server);
    _check(
      p.isWithin(paths.root, path) && hashFile(File(path)) == hashFile(fixture),
      'Unrecognized test executable.',
    );
  }
  final services = ServiceManager(root, WindowsServices(root));
  final queue = TaskQueue(root);
  try {
    await queue.restore();
    final recovery = RecoveryManager(
      servers,
      services,
      queue,
      checkpoint: (step) {
        if (interrupt && step == 'replacing') {
          stdout.writeln(
            'Simulating a launcher process exit after file replacement.',
          );
          exit(73);
        }
      },
    );
    final point = (await recovery.history(_id))
        .singleWhere((e) => e.kind == BackupKind.configuration);
    final plan = await recovery.previewRestore(_id, point.folder);
    if (!interrupt) {
      _check(
        plan.interrupted &&
            queue.tasks.any((t) => t.status == TaskStatus.interrupted),
        'Restart did not detect the interrupted task.',
      );
      var blocked = false;
      try {
        await services.start(server);
      } on StateError catch (error) {
        blocked = error.message.contains('Interrupted restore');
      }
      _check(blocked, 'Pending restore did not block startup.');
      stdout.writeln(
        'Restart detected incomplete restore and blocked service startup.',
      );
    }
    final task = recovery.restore(plan);
    await queue.wait(task);
    _check(
      task.status == TaskStatus.succeeded &&
          ConfigSnapshot.read(world).text == _original,
      'Moved configuration recovery failed · ${task.error}',
    );
    _check(
      (await recovery.history(_id)).any((e) => e.kind == BackupKind.safety),
      'Missing safety copy.',
    );
    stdout.writeln(
      'Rebound paths, settings, internal tools, modules, data and P9 restore point verified with HTTP disabled.',
    );
    await services.start(server);
    _check((await services.running(server)).length == 3, 'Startup incomplete.');
    await services.stop(server);
    _check((await services.running(server)).isEmpty, 'Shutdown incomplete.');
    stdout.writeln(
      'Three isolated loopback service fixtures started, verified and stopped after the volume change.',
    );
  } finally {
    if (services.busy(_id)) await services.stop(server);
    services.dispose();
    await queue.dispose();
  }
}
