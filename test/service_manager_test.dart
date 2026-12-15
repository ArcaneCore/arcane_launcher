import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/model/service_activity.dart';
import 'package:arcane_launcher/model/service_information.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fake_services.dart';

void main() {
  late Directory temp;
  late ServerEntity s;
  late FakeServices os;
  late ServiceManager manager;
  const mysql = ServiceKind.mysql;
  const auth = ServiceKind.auth;
  const world = ServiceKind.world;
  ServiceInformation state(ServiceKind kind) => manager.state(s.id, kind);

  setUp(() {
    temp = Directory.systemTemp.createTempSync('Arcane 服务 ');
    String file(String name, [String text = '']) =>
        (File(p.join(temp.path, name))..writeAsStringSync(text)).path;
    s = ServerEntity(
      id: 'one',
      name: 'First',
      root: temp.path,
      adapter: 'azerothcore',
      mysqldPath: file('mysqld.exe'),
      mysqlData: (Directory(p.join(temp.path, 'data'))..createSync()).path,
      mysqlConfig: file('my.ini', '[mysqld]\nport = 3333'),
      authServerPath: file('authserver.exe'),
      authServerConfig: file(
        'auth.conf',
        'RealmServerPort = 3777\nUpdates.EnableDatabases = 1',
      ),
      worldServerPath: file('worldserver.exe'),
      worldServerConfig: file(
        'world.conf',
        'WorldServerPort = 8888\nUpdates.EnableDatabases = 6',
      ),
    );
    os = FakeServices();
    manager = ServiceManager(
      PortablePaths(temp.path),
      os,
      interval: const Duration(milliseconds: 10),
      startTimeout: const Duration(milliseconds: 600),
      stopTimeout: const Duration(milliseconds: 50),
    );
  });
  tearDown(() async {
    manager.dispose();
    os.dispose();
    await temp.delete(recursive: true);
  });

  test('all services wait for fresh evidence AND their listener, then reuse, stop in reverse', () async {
    os.listen = false;
    var played = false;
    final pending = manager.start(s, play: (_) async => played = true);
    final db = await os.child(0);
    expect(
      db.spec.arguments,
      containsAllInOrder([
        '--defaults-file=${s.mysqlConfig}',
        '--datadir=${s.mysqlData}',
        '--port=3333',
      ]),
    );
    db.ready();
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(os.children, hasLength(1));
    os.listen = true;
    os.ports[3333] = {db.pid};
    final login = await os.child(1);
    expect(os.databases.single.port, 3333);
    login.stderr.add(utf8.encode('Added re'));
    login.stderr.add(utf8.encode('alm\n'));
    final game = await os.child(2);
    expect(played, isFalse);
    game.ready();
    await pending;
    expect(played, isTrue);
    expect(os.children.map((child) => child.spec.port), [3333, 3777, 8888]);
    await manager.start(s);
    expect(os.children.length, 3);
    await manager.stop(s);
    expect(os.stops, [world, auth, mysql]);
    expect(manager.busy(s.id!), isFalse);
  });

  test(
    'no side effects when a later path, port, or update policy is invalid',
    () async {
      await expectLater(
        manager.start(
          s.copyWith(worldServerPath: p.join(temp.path, 'missing')),
        ),
        throwsStateError,
      );
      await expectLater(
        manager.start(s.copyWith(worldServerConfig: 'template.dist')),
        throwsStateError,
      );
      File(s.worldServerConfig)
          .writeAsStringSync('Updates.EnableDatabases = 7');
      await expectLater(
        manager.start(s),
        throwsA(predicate((e) => '$e'.contains('login database'))),
      );
      File(s.worldServerConfig).writeAsStringSync('WorldServerPort = 3777');
      await expectLater(manager.start(s), throwsStateError);
      expect(os.children, isEmpty);
    },
  );

  test(
    'unknown listener is observation only and a later retry can recover',
    () async {
      os.ports[8888] = {45};
      await manager.refresh(s);
      expect(state(world).status, ServiceStatus.observing);
      await expectLater(manager.start(s), throwsStateError);
      await expectLater(manager.stop(s), throwsStateError);
      expect(os.children, isEmpty);
      expect(os.stops, isEmpty);
      os.ports.clear();
      os.autoReady = true;
      await manager.start(s);
      expect(state(world).status, ServiceStatus.running);
    },
  );

  test(
    'PID reuse and conflicting listeners veto stop and client reuse',
    () async {
      os.autoReady = true;
      await manager.start(s);
      final process = os.children.last;
      process.identityMatches = false;
      await expectLater(manager.stop(s), throwsStateError);
      expect(state(world).status, ServiceStatus.observing);
      process.identityMatches = true;
      os.ports[8888] = {process.pid, 999};
      await expectLater(
        manager.start(s, play: (_) async => fail('client started')),
        throwsStateError,
      );
      await expectLater(manager.stop(s), throwsStateError);
      expect(os.stops, isEmpty);
    },
  );

  test('shared MySQL data cannot be opened on a second port', () async {
    os.autoReady = true;
    await manager.start(s, only: mysql);
    final other = s.copyWith(id: 'two')
      ..mysqlConfig = ''
      ..mysqlPort = 3344;
    await expectLater(manager.start(other, only: mysql), throwsStateError);
    other.mysqlData = (Directory(
      p.join(temp.path, 'other'),
    )..createSync()).path;
    await manager.start(other, only: mysql);
    await manager.stop(s);
    expect(os.children.last.verified, isTrue);
  });

  test(
    'dependency exit interrupts the current wait, keeps others, permits retry',
    () async {
      final pending = manager.start(s);
      final db = await os.child(0);
      db.ready();
      (await os.child(1)).ready();
      final game = await os.child(2);
      db.exit(5);
      await expectLater(
        pending.timeout(const Duration(milliseconds: 300)),
        throwsA(
          predicate(
            (e) =>
                '$e'.contains('MySQL exited (5)') &&
                '$e'.contains('Started: MySQL, Auth, World'),
          ),
        ),
      );
      expect(os.stops, isEmpty);
      expect(manager.loading('one'), isFalse);
      game.ready();
      os.autoReady = true;
      await manager.start(s);
      expect(os.children, hasLength(4));
    },
  );

  test('stale action IDs cannot cancel a newer startup or evict it from Activity', () async {
    await manager.launchClient(s, () async {});
    final stale = manager.activity.single.id;
    final startup = manager.start(s, only: mysql);
    final child = await os.child(0);
    final active = manager.pending(s.id)!;
    manager.cancel(s.id, activityId: stale);
    final other = s.copyWith(id: 'two');
    for (var i = 0; i < 26; i++) {
      await manager.launchClient(other, () async {});
    }
    expect(manager.activity, hasLength(25));
    expect(manager.activity.first, same(active));
    expect(active.status, ActivityStatus.active);
    child.ready();
    await startup;
    expect(active.status, ActivityStatus.succeeded);
    expect(manager.pending(s.id), isNull);
    expect(manager.activity, hasLength(24));
    expect(manager.activity.first.id, active.id);
  });

  test('stop waits for in-flight process creation, cancel never advances to the next service', () async {
    os.launching = Completer<void>();
    final startup = manager.start(s);
    await os.child(0);
    final expectCancelled = expectLater(startup, throwsStateError);
    final stop = manager.stop(s);
    os.launching!.complete();
    await expectCancelled;
    await stop;
    expect(os.stops, [mysql]);
    expect(manager.busy('one'), isFalse);
  });

  test('timeout releases operation, retry uses the retained process, cancel is independent', () async {
    final start = manager.start(s, only: world);
    final child = await os.child(0);
    await expectLater(manager.start(s), throwsStateError);
    await expectLater(
      start,
      throwsA(predicate((e) => '$e'.contains('Timed out'))),
    );
    expect(state(world).status, ServiceStatus.failed);
    expect(manager.loading('one'), isFalse);
    child.ready();
    await manager.start(s, only: world);
    expect(os.children, hasLength(1));
    final all = manager.start(s);
    await os.child(1);
    manager.cancel('one');
    await expectLater(
      all,
      throwsA(predicate((e) => '$e'.contains('cancelled'))),
    );
    expect(os.stops, isEmpty);
    expect(state(world).status, ServiceStatus.running);
    expect(state(mysql).status, ServiceStatus.unconfirmed);
    expect(manager.activity.first.status, ActivityStatus.cancelled);
    expect(manager.activity.first.cancellable, isFalse);
  });

  test(
    'a stuck world blocks auth and database shutdown, no forced termination',
    () async {
      os.autoReady = true;
      await manager.start(s);
      await expectLater(manager.stop(s, only: mysql), throwsStateError);
      os.children.last.ignoreStop = true;
      await expectLater(manager.stop(s), throwsStateError);
      expect(state(world).reason, contains('World did not exit'));
      expect(state(world).reason, isNot(contains('TimeoutException')));
      expect(state(world).processIds, [os.children.last.pid]);
      expect(os.stops, [world]);
      expect(os.children.every((child) => child.verified), isTrue);
      expect(manager.loading('one'), isFalse);
      await expectLater(manager.start(s), throwsStateError);
      os.children.last.ignoreStop = false;
      await manager.stop(s);
      expect(os.stops, [world, world, auth, mysql]);
    },
  );

  test(
    'external MySQL uses only a handshake and is never stopped or logged',
    () async {
      s.mysqldPath = '';
      File(s.authServerConfig).writeAsStringSync(
        'LoginDatabaseInfo = "127.0.0.1;3388;user;secret;auth"',
      );
      os.databaseOnline = false;
      await expectLater(
        manager.start(s),
        throwsA(
          predicate((e) => '$e'.contains('3388') && !'$e'.contains('secret')),
        ),
      );
      expect(os.children, isEmpty);
      os.databaseOnline = true;
      os.autoReady = true;
      await manager.start(s);
      await manager.stop(s);
      expect(os.stops, [world, auth]);
    },
  );

  test(
    'a second instance depending on local MySQL blocks its shutdown',
    () async {
      os.autoReady = true;
      await manager.start(s, only: mysql);
      File(s.authServerConfig).writeAsStringSync(
        'LoginDatabaseInfo = "localhost;3333;user;secret;auth"',
      );
      final other = s.copyWith(
        id: 'other',
        mysqldPath: '',
        worldServerPath: '',
      );
      s.authServerPath = '';
      await manager.start(other);
      await expectLater(manager.stop(s, only: mysql), throwsStateError);
      expect(os.stops, isEmpty);
      await manager.stop(other);
      await manager.stop(s);
      expect(os.stops, [auth, mysql]);
    },
  );

  test(
    'switching immediately after Stop does not redirect pending shutdown',
    () async {
      os.autoReady = true;
      final other = s.copyWith(
        id: 'two',
        worldServerConfig: p.join(temp.path, 'test.conf'),
      );
      File(other.worldServerConfig).writeAsStringSync('WorldServerPort = 8889');
      await manager.start(s, only: world);
      await manager.start(other, only: world);
      os.children.first.ignoreStop = true;
      final stopping = manager.stop(s, only: world);
      expect(manager.stopping('one'), isTrue);
      expect(manager.stopping('two'), isFalse);
      os.children.last.stdout.add(utf8.encode('realm B\n'));
      os.children.first.exit();
      await stopping;
      await Future<void>.delayed(Duration.zero);
      expect(os.children.last.verified, isTrue);
      expect(manager.state('two', world).logs.last, 'realm B');
      expect(state(world).logs, isNot(contains('realm B')));
    },
  );

  test('fast Auth restart appends only to the tracked stock log', () async {
    final log = File(p.join(temp.path, 'Auth.log'));
    s.authServerLog = log.path;
    const config = 'RealmServerPort = 3777\nAppender.Auth=2,5,0,Auth.log,w\n';
    final conf = File(s.authServerConfig)..writeAsStringSync(config);
    log.writeAsStringSync('Added realm old\n');
    final pending = manager.start(s, only: auth);
    final child = await os.child(0);
    expect(child.spec.environment, {'AC_APPENDER_AUTH': '2,5,0,Auth.log,a'});
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(state(auth).status, ServiceStatus.starting);
    log.writeAsStringSync('Added realm current\n', mode: FileMode.append);
    await pending;
    expect(state(auth).logs, ['Added realm current']);
    expect(conf.readAsStringSync(), config);
    await manager.stop(s, only: auth);

    os.autoReady = true;
    conf.writeAsStringSync(config.replaceFirst(',w', ',w,4096'));
    await manager.start(s, only: auth);
    expect(os.children.last.spec.environment, isEmpty);
    await manager.stop(s, only: auth);
    conf.writeAsStringSync(config);
    s.authServerLog = p.join(temp.path, 'other.log');
    await manager.start(s, only: auth);
    expect(os.children.last.spec.environment, isEmpty);
  });

  test('history is never readiness, appended log can confirm only the current process', () async {
    final log = File(p.join(temp.path, 'Server.log'))
      ..writeAsStringSync('${world.marker}\n');
    s.worldServerLog = log.path;
    final pending = manager.start(s, only: world);
    await os.child(0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(state(world).status, ServiceStatus.starting);
    log.writeAsStringSync('new ${world.marker}\n', mode: FileMode.append);
    await pending;
    expect(state(world).logs, ['new ${world.marker}']);
  });
}
