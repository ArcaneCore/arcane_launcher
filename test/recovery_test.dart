import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/recovery/portability.dart';
import 'package:arcane_launcher/feature/recovery/recovery.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/desktop.dart';

void main() {
  late DesktopFixture app;
  late RecoveryManager manager;
  late ServiceManager services;
  late TaskQueue queue;
  late PortablePaths root;
  late String id;
  late ServerEntity s;
  File file(String path) => File(root.inside(path));
  File write(String path, String value) => file(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(value);
  String text(String path) => file(path).readAsStringSync();
  Future<void> done(TaskRecord task, {bool fail = false}) async {
    await queue.wait(task);
    expect(
      task.status,
      fail ? TaskStatus.failed : TaskStatus.succeeded,
      reason: queue.log(task),
    );
    expect(queue.log(task), isNot(contains('p10-private')));
  }

  Future<String> backup({bool full = false}) async {
    final plan = await manager.previewBackup(id, full: full);
    final task = manager.create(plan);
    await done(task);
    return 'snapshot-${task.id}';
  }

  setUp(() async {
    app = DesktopFixture();
    await app.register();
    manager = app.get<RecoveryManager>();
    services = app.get<ServiceManager>();
    queue = app.get<TaskQueue>();
    s = app.servers.activeServer;
    id = s.id!;
    root = PortablePaths(s.root);
  });
  tearDown(() => app.dispose());

  test('prebuilt restore preview redacts configuration, cancellation is read-only and safety point restores displaced edits', () async {
    const raw = '\uFEFF# preserve\r\nRate = 1\nPassword = "p10-private"\n';
    final active = write('worldserver.conf', raw);
    write('modules/snow.conf', 'Custom = old');
    final point = await backup();
    active.writeAsStringSync('Rate = 3\nPassword = changed');
    write('modules/snow.conf', 'Custom = new');
    final preview = await manager.previewRestore(id, point);
    expect(preview.differences.join(), contains('••••••'));
    expect(preview.differences.join(), isNot(contains('p10-private')));
    expect(text('worldserver.conf'), contains('Rate = 3'));
    expect(await manager.history(id), hasLength(1));
    final task = manager.restore(preview);
    await done(task);
    expect(active.readAsBytesSync(), utf8.encode(raw));
    expect(text('modules/snow.conf'), 'Custom = old');
    expect(file(restorePending).existsSync(), isFalse);
    final history = await manager.history(id);
    final safety = history.singleWhere((p) => p.kind == BackupKind.safety);
    expect(
      readJson(root, '.arcane/operations/recovered-${task.id}.json')!['safety'],
      safety.folder,
    );
    await done(
      manager.restore(await manager.previewRestore(id, safety.folder)),
    );
    expect(text('modules/snow.conf'), 'Custom = new');
    expect(text('worldserver.conf'), contains('Rate = 3'));
  });

  test('P9 configuration history and pending replacement remain bound to the instance', () async {
    final editor = app.get<WorldServerViewModel>();
    final doc = (await editor.fetchConfig(s))!;
    doc.entries.first.updateDisplayValue('2');
    editor.remember(s, doc);
    await expectLater(manager.previewBackup(id), throwsStateError);
    await editor.storeConfig(s, doc);
    final point = (await manager.history(id)).single;
    expect(point.kind, BackupKind.configuration);
    saveJson(root, configPending, {
      'instance': id,
      'journal': 'backups/${point.folder}/changes.json',
    });
    await expectLater(manager.storage(id), throwsStateError);
    final plan = await manager.previewRestore(id, point.folder);
    expect(plan.interrupted, isTrue);
    await done(manager.restore(plan));
    expect(text('worldserver.conf'), contains('RealmID = 1'));
    expect(file(configPending).existsSync(), isFalse);
    final path = 'backups/${point.folder}/changes.json';
    final manifest = readJson(root, path)!;
    manifest['files'].first['path'] = '../foreign.conf';
    saveJson(root, path, manifest);
    expect(
      (await manager.history(id))
          .singleWhere((e) => e.folder == point.folder)
          .problem,
      isNotNull,
    );
    await expectLater(
      manager.previewRestore(id, point.folder),
      throwsA(anything),
    );
  });

  test('occupied files and unexpected listeners prevent replacement before any write', () async {
    final point = await backup();
    final active = write('worldserver.conf', 'Rate = 22');
    final opened = active.openSync();
    try {
      await expectLater(manager.previewRestore(id, point), throwsStateError);
    } finally {
      opened.closeSync();
    }
    app.platform.ports[s.worldPort!] = {123};
    await expectLater(manager.previewRestore(id, point), throwsStateError);
    expect(text('worldserver.conf'), 'Rate = 22');
    expect(await manager.history(id), hasLength(1));
    expect(file(restorePending).existsSync(), isFalse);
  }, skip: !Platform.isWindows);

  test('an unreadable current config is recoverable and the safety point preserves the corrupt bytes', () async {
    final point = await backup();
    final old = text('worldserver.conf');
    file('worldserver.conf').writeAsBytesSync([0xff, 0x00, 0x01]);
    final plan = await manager.previewRestore(id, point);
    expect(plan.differences.join(), contains('unreadable as UTF-8'));
    await done(manager.restore(plan));
    expect(text('worldserver.conf'), old);
    final safety = (await manager.history(id))
        .singleWhere((e) => e.kind == BackupKind.safety);
    expect(
      file('backups/${safety.folder}/files/worldserver.conf').readAsBytesSync(),
      [0xff, 0, 1],
    );
  });

  test('file tampering, stale preview, cross-instance selection and insufficient space do not change live state', () async {
    final point = await backup();
    final plan = await manager.previewRestore(id, point);
    write('worldserver.conf', 'Rate = 10');
    await done(manager.restore(plan), fail: true);
    expect(text('worldserver.conf'), 'Rate = 10');
    final noSpace = RecoveryManager(
      app.servers,
      services,
      queue,
      available: (_) => 0,
    );
    await expectLater(noSpace.previewRestore(id, point), throwsStateError);
    await expectLater(noSpace.previewBackup(id), throwsStateError);
    final newPlan = await manager.previewRestore(id, point);
    await app.register(offset: 1);
    await app.servers.activate(app.servers.servers.last);
    expect(() => manager.restore(newPlan), throwsStateError);
    await app.servers.activate(s);
    write('backups/$point/files/worldserver.conf', 'altered');
    await expectLater(manager.previewRestore(id, point), throwsStateError);
    expect(file(restorePending).existsSync(), isFalse);
    expect(text('worldserver.conf'), 'Rate = 10');
  });

  test('simulated interruption blocks services and cleanup, resume rejects outside changes and rechecks the safety point', () async {
    final point = await backup();
    final original = text('worldserver.conf');
    write('worldserver.conf', 'Rate = 2');
    final crash = RecoveryManager(
      app.servers,
      services,
      queue,
      checkpoint: (step) {
        if (step == 'replacing') throw StateError('Crash at replacement');
      },
    );
    await done(
      crash.restore(await crash.previewRestore(id, point)),
      fail: true,
    );
    expect(file(restorePending).existsSync(), isTrue);
    await expectLater(
      services.start(s, only: ServiceKind.world),
      throwsStateError,
    );
    await expectLater(manager.storage(id), throwsStateError);
    await expectLater(manager.previewBackup(id), throwsStateError);
    write('worldserver.conf', 'Rate = external');
    await expectLater(manager.previewRestore(id, point), throwsStateError);
    write('worldserver.conf', original);
    final preview = await manager.previewRestore(id, point);
    expect(preview.interrupted, isTrue);
    await done(manager.restore(preview));
    expect(file(restorePending).existsSync(), isFalse);
    expect(text('worldserver.conf'), original);
    expect(app.platform.children, isEmpty);
  });

  test('safety copy failure before replacement leaves the live configuration intact', () async {
    final point = await backup();
    write('worldserver.conf', 'Rate = 2');
    final broken = RecoveryManager(
      app.servers,
      services,
      queue,
      checkpoint: (step) {
        if (step == 'saved') throw StateError('Disk full');
      },
    );
    await done(
      broken.restore(await broken.previewRestore(id, point)),
      fail: true,
    );
    expect(file(restorePending).existsSync(), isFalse);
    expect(text('worldserver.conf'), 'Rate = 2');
  });

  test('storage removes only selected older backups, preserves unknown files and rejects changed selections', () async {
    final first = await backup();
    await Future<void>.delayed(const Duration(milliseconds: 15));
    final second = await backup();
    await Future<void>.delayed(const Duration(milliseconds: 15));
    final newest = await backup();
    write('backups/private/my.txt', 'keep');
    write('code/src/user.cpp', 'keep');
    final plan = await manager.storage(id);
    expect(
      plan.items.map((e) => e.key),
      containsAll(['backups/$first', 'backups/$second']),
    );
    expect(() => manager.clean(plan, {'backups/$newest'}), throwsStateError);
    expect(() => manager.clean(plan, {'../code'}), throwsStateError);
    write('backups/$first/user.txt', 'keep');
    await done(manager.clean(plan, {'backups/$first'}), fail: true);
    expect(text('backups/$first/user.txt'), 'keep');
    await done(manager.clean(await manager.storage(id), {'backups/$second'}));
    expect(file('backups/$second/manifest.json').existsSync(), isFalse);
    expect(file('backups/$newest/manifest.json').existsSync(), isTrue);
    expect(text('backups/private/my.txt'), 'keep');
    expect(text('code/src/user.cpp'), 'keep');
  });

  test('extract history validates DataDir, preserves live files and can undo a restore', () async {
    const op = '1234567890abcdef12345678';
    const key = 'extract-$op';
    write('worldserver.conf', 'DataDir = "data"');
    write('data/dbc/Map.dbc', 'new');
    write('data/dbc/Other.dbc', 'later');
    write('data/maps/other.map', 'do not touch');
    write('backups/$key/dbc/Map.dbc', 'previous');
    saveJson(root, 'backups/$key/data.json', {
      'id': op,
      'instance': id,
      'created': DateTime.now().toIso8601String(),
      'dest': 'data',
      'before': {'dbc': hashMap(tree(root.inside('backups/$key/dbc')))},
    });
    expect((await manager.history(id)).single.kind, BackupKind.data);
    await done(manager.restore(await manager.previewRestore(id, key)));
    expect(text('data/dbc/Map.dbc'), 'previous');
    expect(file('data/dbc/Other.dbc').existsSync(), isFalse);
    expect(text('data/maps/other.map'), 'do not touch');
    final safety = (await manager.history(id))
        .singleWhere((p) => p.kind == BackupKind.safety);
    await done(
      manager.restore(await manager.previewRestore(id, safety.folder)),
    );
    expect(text('data/dbc/Other.dbc'), 'later');
    write('worldserver.conf', 'DataDir = "different"');
    await expectLater(manager.previewRestore(id, key), throwsStateError);
  });

  test('portable report highlights fixed SQL and missing data without changing the source or exposing secrets', () {
    const raw =
        'DataDir = "missing"\nSourceDirectory = "D:/old/core"\nPassword = "p10-private"';
    write('worldserver.conf', raw);
    final report = moveWarnings(s, queue.paths).join();
    expect(report, contains('DataDir'));
    expect(report, contains('fixed path'));
    expect(report, isNot(contains('p10-private')));
    expect(text('worldserver.conf'), raw);
  });

  test('registered source cleanup honors receipts, deployed targets, cache changes and newest candidate', () async {
    await app.register(offset: 1, source: true);
    s = app.servers.servers.last;
    await app.servers.activate(s);
    id = s.id!;
    root = PortablePaths(s.root);
    final ids = [
      for (final c in ['a', 'b', 'c']) c * 24,
    ];
    final cache = '.arcane/workspace/local/build/${ids[0]}';
    write('$cache/CMakeCache.txt', 'cmake');
    for (final (i, build) in ids.indexed) {
      final folder = '.arcane/staging/$build';
      write('$folder/files/worldserver.exe', 'build $i');
      saveJson(root, '$folder/manifest.json', {
        'instance': id,
        'build': build,
        'target': 'world',
        'created': '2026-12-1$i',
        'mode': 'local',
        'files': tree(root.inside('$folder/files')),
        if (i == 0) ...{
          'cache': build,
          'cacheHash': hashMap(tree(root.inside(cache))),
        },
      });
      saveJson(
        queue.paths,
        'storage/versions/${taskDigest(id)}/candidate-$build.json',
        {'hash': Candidate.read(s, build).hash},
      );
    }
    saveJson(root, deploymentFile, {'instance': id, 'build': ids[1]});
    final preview = await manager.storage(id);
    expect(
      preview.items.map((i) => i.key),
      containsAll([cache, '.arcane/staging/${ids.first}']),
    );
    write('$cache/user.cpp', 'untracked');
    await done(manager.clean(preview, {cache}), fail: true);
    expect(text('$cache/user.cpp'), 'untracked');
    await done(
      manager.clean(await manager.storage(id), {
        '.arcane/staging/${ids.first}',
      }),
    );
    for (final retained in ids.skip(1)) {
      expect(
        file('.arcane/staging/$retained/manifest.json').existsSync(),
        isTrue,
      );
    }
  });
}
