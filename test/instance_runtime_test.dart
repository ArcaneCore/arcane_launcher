import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/di.dart';
import 'package:arcane_launcher/model/service_information.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/process_util.dart';
import 'package:arcane_launcher/view_model/game_view_model.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:path/path.dart' as p;

import 'support/fake_services.dart';

class _Process implements Process {
  _Process(this.pid);
  final output = StreamController<List<int>>();
  final done = Completer<int>();
  @override
  final int pid;
  @override
  Future<int> get exitCode => done.future;
  @override
  Stream<List<int>> get stdout => output.stream;
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  IOSink get stdin => throw UnimplementedError();
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (done.isCompleted) return false;
    output.close();
    done.complete(0);
    return true;
  }
}

class _Processes extends ProcessUtil {
  final started = <String, _Process>{};
  @override
  Future<Process> start(String name, {List<String>? arguments}) async {
    return started[name] = _Process(started.length + 1);
  }
}

void main() {
  late Directory temp;
  late _Processes processes;
  late FakeServices services;
  late ServerViewModel servers;
  late GameViewModel game;
  late WorldServerViewModel world;
  late ServerEntity a;
  late ServerEntity b;
  final get = GetIt.instance;

  setUp(() async {
    temp = Directory.systemTemp.createTempSync('Arcane runtime ');
    processes = _Processes();
    services = FakeServices();
    Di.instance.ensureInitialized(
      paths: PortablePaths(temp.path),
      processes: processes,
      platform: services,
    );
    servers = get<ServerViewModel>();
    game = get<GameViewModel>();
    world = get<WorldServerViewModel>();
    for (final name in ['A', 'B']) {
      final root = p.join(temp.path, name);
      Directory(root).createSync();
      File(p.join(root, 'worldserver.conf'))
          .writeAsStringSync('Name = "$name"');
      File(p.join(root, 'Wow.exe')).createSync();
      File(p.join(root, 'worldserver.exe')).createSync();
      await servers.store(
        ServerEntity(
          name: name,
          root: root,
          worldServerPath: 'worldserver.exe',
          worldPort: name == 'A' ? 8085 : 8086,
          clientPath: 'Wow.exe',
          worldServerConfig: 'worldserver.conf',
        ),
      );
    }
    a = servers.servers.first;
    b = servers.servers.last;
  });
  tearDown(() async {
    services.dispose();
    for (final process in processes.started.values) {
      process.kill();
    }
    await get.reset();
    temp.deleteSync(recursive: true);
  });

  test(
    'switching cannot redirect a pending launch or stop an unrelated service',
    () async {
      final play = game.startGame();
      final first = await services.child(0);
      expect(first.spec.executable, a.worldServerPath);
      expect(game.loading, isTrue);
      await servers.activate(b);
      expect(game.loading, isFalse);
      expect(world.info.status, ServiceStatus.stopped);
      expect(first.done.isCompleted, isFalse);
      final startB = world.start(b);
      final second = await services.child(1);
      expect(second.spec.executable, b.worldServerPath);
      second.stdout.add(utf8.encode('second instance\n'));
      second.ready();
      await startB;
      first.stdout.add(utf8.encode('A (worldserver-daemon) ready...\n'));
      await play.timeout(const Duration(seconds: 2));
      expect(processes.started, contains(a.clientPath));
      expect(processes.started.containsKey(b.clientPath), isFalse);
      expect(world.info.logs, [
        'second instance',
        '(worldserver-daemon) ready...',
      ]);
      expect(world.info.processIds, [second.pid]);
      await expectLater(servers.destroy(b), throwsStateError);
      await game.stopServices();
      expect(second.done.isCompleted, isTrue);
      expect(first.done.isCompleted, isFalse);
      await servers.activate(a);
      expect(world.info.status, ServiceStatus.running);
      expect(world.info.processIds, [first.pid]);
    },
  );

  test('historical ready lines can be viewed without taking ownership or starting a client', () async {
    final log = File(p.join(a.root, 'Server.log'))
      ..writeAsStringSync('A (worldserver-daemon) ready...\n');
    final server = a.copyWith(worldServerLog: log.path);
    await servers.store(server);
    expect(await world.history(server), ['A (worldserver-daemon) ready...']);
    expect(world.info.status, ServiceStatus.stopped);
    expect(processes.started, isEmpty);
    final play = game.startGame();
    final child = await services.child(0);
    expect(world.info.status, ServiceStatus.starting);
    child.exit(1);
    await expectLater(play, throwsStateError);
    expect(processes.started.containsKey(a.clientPath), isFalse);
  });

  test('a draft cannot be saved into another instance', () async {
    final draft = (await world.fetchConfig(a))!;
    draft.entries.single.updateDisplayValue('Changed');
    await servers.activate(b);
    await expectLater(world.storeConfig(a, draft), throwsStateError);
    expect(File(a.worldServerConfig).readAsStringSync(), 'Name = "A"');
    expect(File(b.worldServerConfig).readAsStringSync(), 'Name = "B"');
  });

  test('client only preserves other directives, cleans just the chosen cache and skips services', () async {
    final realm = File(p.join(a.root, 'realmlist.wtf'))
      ..writeAsStringSync(
        'SET foo "ok"\r\nset realmlist "old"\r\nSET other "ok"',
      );
    final cache = Directory(p.join(a.root, 'Cache'))..createSync();
    final other = Directory(p.join(b.root, 'Cache'))..createSync();
    await servers.store(a.copyWith(realmList: 'localhost')..clearCache = true);
    await game.startClient();
    expect(
      realm.readAsStringSync(),
      'SET foo "ok"\r\nSET realmlist "localhost"\r\nSET other "ok"',
    );
    expect(cache.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
    expect(services.children, isEmpty);
    expect(processes.started.keys, [a.clientPath]);
  });

  test(
    'a failed world launch never writes client files, retry launches once',
    () async {
      final realm = File(p.join(a.root, 'realmlist.wtf'));
      final play = game.startGame();
      final process = await services.child(0);
      process.exit(7);
      await expectLater(play, throwsStateError);
      expect(realm.existsSync(), isFalse);
      expect(world.info.status, ServiceStatus.failed);
      services.autoReady = true;
      await game.startGame();
      expect(processes.started.keys, [a.clientPath]);
      expect(world.info.status, ServiceStatus.running);
    },
  );
}
