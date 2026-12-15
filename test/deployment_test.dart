import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/feature/recovery/recovery.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/deployment.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/plan.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_services.dart';

void main() {
  late Directory dir;
  late PortablePaths root;
  late TaskQueue queue;
  late FakeServices platform;
  late ServiceManager manager;
  late ServerEntity s;
  late Candidate candidate;
  late Deployment deploy;
  const build = '0123456789abcdef01234567';
  const role = 'database/data/characters/test.ibd';
  const moduleConfig = 'core/configs/modules/mod.conf';
  const sql = 'core/sql-source/data/sql/old.sql';
  String put(String name, String text) {
    final file = File(root.inside(name))
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    return file.path;
  }

  String read(String name) => File(root.inside(name)).readAsStringSync();
  Candidate make(BuildTarget target) {
    const stage = '.arcane/staging/$build';
    for (final name in [
      ...target.requiredFiles,
      if (target.server) ...[
        'sql-source/data/sql/new.sql',
        'sql-source/modules/mod/data/sql/mod.sql',
        'configs/modules/mod.conf.dist',
      ],
    ]) {
      put(
        '$stage/files/$name',
        name.endsWith('.conf.dist') ? 'DefaultKey = 1' : 'new $name',
      );
    }
    saveJson(root, '$stage/manifest.json', {
      'instance': 'test',
      'build': build,
      'target': target.name,
      'mode': 'remote',
      'modules': {
        'mod': {'enabled': true},
      },
      'commit': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      'input': 'key',
      'snapshot': 'hash',
      'coreSnapshot': 'core-only-hash',
      'files': tree(root.inside('$stage/files')),
    });
    return Candidate.read(s, build);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('Arcane 演练 ');
    root = PortablePaths(dir.path);
    queue = TaskQueue(root);
    platform = FakeServices()..autoReady = true;
    manager = ServiceManager(
      root,
      platform,
      interval: const Duration(milliseconds: 5),
    );
    const config =
        '\uFEFF# sample\r\nSourceDirectory = ""  # keep\r\nCustom = 27\nLoginDatabaseInfo = "127.0.0.1;3306;tester;private;auth"\n';
    s = ServerEntity(
      id: 'test',
      name: 'lab',
      adapter: 'azerothcore',
      mode: InstanceMode.source,
      sourcePath: root.inside('code'),
      root: dir.path,
      mysqlData: root.inside('database/data'),
      mysqlConfig: put('database/my.ini', '[mysqld]\nport=3306'),
      mysqldPath: put('database/bin/mysqld.exe', 'mysql'),
      authServerPath: put('core/authserver.exe', 'auth'),
      authServerConfig: put(activeConfigs.first, config),
      worldServerPath: put('core/worldserver.exe', 'world'),
      worldServerConfig: put(
        activeConfigs.last,
        '${config}CharacterDatabaseInfo = "127.0.0.1;3306;tester;private;characters"\nWorldDatabaseInfo = "127.0.0.1;3306;tester;private;world"\n',
      ),
    );
    for (final file in [
      'ibdata1',
      'auto.cnf',
      'mysql.ibd',
      'auth/a.ibd',
      'world/w.ibd',
    ]) {
      put('database/data/$file', 'old data');
    }
    put(role, 'character 42');
    put(moduleConfig, 'Enabled = 1');
    put('core/data/maps/test', 'map');
    put('core/logs/log.txt', 'log');
    put('code/data/sql/old.sql', 'prior SQL');
    put(sql, 'previous');
    deploy = Deployment(s, manager);
    candidate = make(BuildTarget.all);
  });
  tearDown(() async {
    manager.dispose();
    platform.dispose();
    await queue.dispose();
    await dir.delete(recursive: true);
  });
  Future<TaskRecord> execute(TaskWork work) async {
    final t = queue.submit(
      instanceId: s.id!,
      instanceName: s.name,
      operation: 'test',
      digest: 'abc',
      run: work,
    );
    await queue.wait(t);
    return t;
  }

  Future<TaskRecord> publish(DeploymentPlan plan) =>
      execute((ctx) => deploy.publish(plan, ctx, checkSource: () async {}));
  Future<DeploymentPlan> preview() =>
      DeploymentPlan.preview(s, candidate, manager);
  void original() {
    expect(read('core/worldserver.exe'), 'world');
    expect(read('core/authserver.exe'), 'auth');
    expect(read(role), 'character 42');
    expect(read(sql), 'previous');
    expect(read(moduleConfig), 'Enabled = 1');
    expect(read(activeConfigs.first), contains('SourceDirectory = ""'));
    expect(fileHash(root, 'core/sql-source/data/sql/new.sql'), isNull);
    expect(fileHash(root, deploymentFile), isNull);
    expect(read('core/data/maps/test'), 'map');
    expect(read('core/logs/log.txt'), 'log');
  }

  test('historical recovery verifies a completed P5 deployment and resumes after a database interruption', () async {
    final servers = ServerViewModel(InstanceRepository(YamlStore(root)));
    await servers.store(s);
    final deployed = await publish(await preview());
    expect(deployed.error, isNull, reason: queue.log(deployed));
    put(role, 'character 99');
    put(moduleConfig, 'Enabled = 0');
    final history = RecoveryManager(servers, manager, queue);
    final point = (await history.history(s.id!)).single;
    expect(point.kind, BackupKind.deployment);
    final plan = await history.previewRestore(s.id!, point.folder);
    expect(plan.paired, isTrue);
    expect(plan.differences.join(), isNot(contains(';private;')));
    final partial = RecoveryManager(
      servers,
      manager,
      queue,
      checkpoint: (stage) {
        if (stage == 'database') {
          final pending = readJson(root, restorePending)!;
          put(
            'backups/${pending["safety"]}/displaced/restore-data/ibdata1',
            'partial copy',
          );
          throw StateError('Power loss while staging');
        }
      },
    );
    final first = partial.restore(plan);
    await queue.wait(first);
    expect(first.error, contains('Power loss while staging'));
    expect(read(role), 'character 99');
    final crash = RecoveryManager(
      servers,
      manager,
      queue,
      checkpoint: (step) {
        if (step == 'verifying') {
          throw StateError('Interrupted after restoring MySQL');
        }
      },
    );
    final failed = crash.restore(
      await history.previewRestore(s.id!, point.folder),
    );
    await queue.wait(failed);
    expect(
      failed.error,
      contains('Interrupted after restoring MySQL'),
      reason: queue.log(failed),
    );
    expect(deploy.pending, isNull);
    expect(readJson(root, restorePending), isNotNull);
    final retry = await history.previewRestore(s.id!, point.folder);
    expect(retry.interrupted, isTrue);
    final success = history.restore(retry);
    await queue.wait(success);
    expect(success.error, isNull, reason: queue.log(success));
    original();
    final rescue = (await history.history(s.id!))
        .singleWhere((e) => e.kind == BackupKind.safety);
    final partialCopy = Directory(
      root.inside('backups/${rescue.folder}/displaced'),
    ).listSync().where((entry) => entry.path.contains('incomplete-')).single;
    expect(
      File('${partialCopy.path}/ibdata1').readAsStringSync(),
      'partial copy',
    );
    expect(
      read('backups/${rescue.folder}/database/characters/test.ibd'),
      'character 99',
    );
    expect(read('backups/${rescue.folder}/files/$moduleConfig'), 'Enabled = 0');
    expect(fileHash(root, restorePending), isNull);
    final undo = history.restore(
      await history.previewRestore(s.id!, rescue.folder),
    );
    await queue.wait(undo);
    expect(undo.error, isNull, reason: queue.log(undo));
    expect(read(role), 'character 99');
    expect((await verifiedDeployment(s))!['build'], build);
  });

  test('preview is read only, verified deploy retains live config and resumes original services', () async {
    await manager.start(s, only: ServiceKind.mysql);
    final plan = await preview();
    original();
    expect(plan.legacy, isTrue);
    expect(plan.audit.join(), contains('Custom'));
    expect(plan.audit.join(), isNot(contains('private')));
    final task = await publish(plan);
    expect(task.error, isNull, reason: queue.log(task));
    expect(read('core/worldserver.exe'), 'new worldserver.exe');
    expect(
      read(activeConfigs.first),
      contains('SourceDirectory = "./sql-source"  # keep\r\nCustom = 27\n'),
    );
    expect(read(moduleConfig), 'Enabled = 1');
    expect(
      read('backups/${task.id}/database/characters/test.ibd'),
      'character 42',
    );
    expect(fileHash(root, sql), isNull);
    expect((await verifiedDeployment(s))!['build'], build);
    expect((await manager.running(s)).keys, ['mysql']);
    expect(deploy.pending, isNull);
    expect(queue.log(task), isNot(contains('private;')));
    put('core/worldserver.exe', 'replaced');
    await expectLater(verifiedDeployment(s), throwsStateError);
  });
  test('module-only World deployment pairs SQL and missing templates and preserves live configuration', () async {
    final full = await publish(await preview());
    expect(full.error, isNull);
    final previous = (await verifiedDeployment(s))!;
    final auth = fileHash(root, 'core/authserver.exe');
    const next = '1123456789abcdef01234567';
    const stage = '.arcane/staging/$next';
    for (final path in [
      ...BuildTarget.world.requiredFiles,
      'sql-source/data/sql/new.sql',
      'configs/modules/mod.conf.dist',
    ]) {
      put(
        '$stage/files/$path',
        path.endsWith('.conf.dist') ? 'DefaultKey = 1' : 'new $path',
      );
    }
    put('$stage/files/worldserver.exe', 'next World');
    put(
      '$stage/files/sql-source/modules/fresh/data/sql/update.sql',
      'SELECT 8;',
    );
    put('$stage/files/configs/modules/fresh.conf.dist', 'Fresh = 1');
    final manifest = {
      ...candidate.manifest,
      'build': next,
      'snapshot': 'new-module-set',
      'target': 'world',
      'files': tree(root.inside('$stage/files')),
      'modules': {
        'fresh': {'enabled': true},
        'mod': {'enabled': false},
      },
    };
    saveJson(root, '$stage/manifest.json', {
      ...manifest,
      'coreSnapshot': 'other',
    });
    candidate = Candidate.read(s, next);
    await expectLater(preview(), throwsStateError);
    saveJson(root, '$stage/manifest.json', manifest);
    candidate = Candidate.read(s, next);
    final plan = await preview();
    const fresh = 'core/configs/modules/fresh.conf';
    expect(plan.configs.keys, [fresh]);
    expect(fileHash(root, fresh), isNull);
    expect(
      plan.changes,
      contains('core/sql-source/modules/mod/data/sql/mod.sql'),
    );
    final published = await publish(plan);
    expect(published.error, isNull, reason: queue.log(published));
    expect(read(moduleConfig), 'Enabled = 1');
    expect(read(fresh), 'Fresh = 1');
    expect(
      fileHash(root, 'core/sql-source/modules/mod/data/sql/mod.sql'),
      isNull,
    );
    expect(
      read('core/sql-source/modules/fresh/data/sql/update.sql'),
      'SELECT 8;',
    );
    expect(fileHash(root, 'core/authserver.exe'), auth);
    final verified = (await verifiedDeployment(s))!;
    expect(
      verified['targets']['authserver'],
      previous['targets']['authserver'],
    );
    expect(verified['modules']['fresh']['enabled'], true);
    expect(verified['modules']['mod']['enabled'], false);
    expect(read('backups/${published.id}/files/$moduleConfig'), 'Enabled = 1');
  });
  test(
    'candidate tampering and stale config or process invalidate confirmation',
    () async {
      final plan = await preview();
      put(moduleConfig, 'external');
      expect((await publish(plan)).status, TaskStatus.failed);
      expect(read(moduleConfig), 'external');
      put(moduleConfig, 'Enabled = 1');
      await manager.start(s, only: ServiceKind.mysql);
      expect((await publish(plan)).status, TaskStatus.failed);
      expect(platform.stops, isEmpty);
      await manager.stop(s);
      put('${candidate.folder}/files/authserver.exe', 'tampered');
      expect((await publish(plan)).status, TaskStatus.failed);
      original();
    },
  );
  for (final fault in ['backup', 'batch', 'switched']) {
    test(
      'failure at $fault restores old files without starting migration',
      () async {
        if (fault == 'batch') {
          for (var i = 0; i < 145; i++) {
            put(
              '${candidate.folder}/files/sql-source/data/sql/step-$i.sql',
              'SELECT $i;',
            );
          }
          candidate = make(BuildTarget.all);
        }
        deploy = Deployment(
          s,
          manager,
          checkpoint: (phase) {
            if (phase == fault) {
              throw FileSystemException('Injected disk or file error');
            }
          },
        );
        final task = await publish(await preview());
        expect(task.error, contains('Injected'));
        expect(deploy.pending, isNull);
        expect(platform.children, isEmpty);
        expect(fileHash(root, 'core/sql-source/data/sql/step-0.sql'), isNull);
        original();
      },
    );
  }
  test(
    'interrupted intent before backup requires review but no database restore',
    () async {
      deploy = Deployment(
        s,
        manager,
        checkpoint: (phase) {
          if (phase == 'stopping') throw StateError('interrupted');
        },
      );
      expect((await publish(await preview())).status, TaskStatus.failed);
      final restarted = Deployment(s, manager);
      await expectLater(manager.start(s), throwsStateError);
      final recovery = await restarted.recovery();
      expect(recovery.backup, isNull);
      final task = await execute((ctx) => restarted.restore(recovery, ctx));
      expect(task.error, isNull);
      expect(restarted.pending, isNull);
      original();
    },
  );
  test(
    'fresh SQL error prevents commit even if a readiness marker follows',
    () async {
      platform.autoReady = false;
      final result = publish(await preview());
      (await platform.child(0)).ready();
      (await platform.child(1)).ready();
      final world = await platform.child(2);
      world.stdout.add('SQL migration failed\n'.codeUnits);
      world.ready();
      final task = await result;
      expect(
        task.error,
        contains('SQL migration errors'),
        reason: queue.log(task),
      );
      expect(fileHash(root, deploymentFile), isNull);
      expect(deploy.pending!['sql'], isTrue);
    },
  );
  test('post-migration fault fences restart until confirmed paired recovery, keeps failed data', () async {
    deploy = Deployment(
      s,
      manager,
      checkpoint: (phase) {
        if (phase == 'ready') {
          put(role, 'migrated');
          put(moduleConfig, 'migrated option');
          throw StateError('migration fault');
        }
      },
    );
    final failed = await publish(await preview());
    expect(
      failed.error,
      contains('migration fault'),
      reason: queue.log(failed),
    );
    expect(deploy.pending!['sql'], isTrue);
    expect(fileHash(root, deploymentFile), isNull);
    expect(read(role), 'migrated');
    manager.dispose();
    manager = ServiceManager(root, platform);
    deploy = Deployment(s, manager);
    await expectLater(manager.start(s), throwsStateError);
    final plan = await deploy.recovery();
    expect(read(role), 'migrated');
    put(role, 'later transaction');
    expect(
      (await execute((ctx) => deploy.restore(plan, ctx))).status,
      TaskStatus.failed,
    );
    final renewed = await deploy.recovery();
    final task = await execute((ctx) => deploy.restore(renewed, ctx));
    expect(task.error, isNull, reason: queue.log(task));
    expect(deploy.pending, isNull);
    original();
    expect(
      read('backups/${failed.id}/rescue/database/characters/test.ibd'),
      'later transaction',
    );
    await manager.start(s);
  });
  test('corrupt backup blocks recovery and preserves failed state', () async {
    deploy = Deployment(
      s,
      manager,
      checkpoint: (phase) {
        if (phase == 'validating') throw StateError('failure');
      },
    );
    final task = await publish(await preview());
    put('backups/${task.id}/database/ibdata1', 'bad backup');
    await expectLater(deploy.recovery(), throwsStateError);
    expect(deploy.pending, isNotNull);
    await expectLater(manager.start(s), throwsStateError);
  });
  test(
    'tools alone never operate on server programs, SQL or database',
    () async {
      Directory(root.inside(candidate.folder)).deleteSync(recursive: true);
      candidate = make(BuildTarget.utilities);
      final task = await publish(await preview());
      expect(task.error, isNull, reason: queue.log(task));
      expect(platform.children, isEmpty);
      expect(read('core/worldserver.exe'), 'world');
      expect(read('core/tools/dbimport.exe'), 'new tools/dbimport.exe');
      expect(read(sql), 'previous');
      expect(read(role), 'character 42');
    },
  );
  test('external database and ambiguous SQL config block deployment', () async {
    final config = read(activeConfigs.first);
    put(activeConfigs.first, config.replaceFirst('127.0.0.1', 'external'));
    await expectLater(preview(), throwsStateError);
    put(activeConfigs.first, '${config}SourceDirectory = "."\n');
    await expectLater(preview(), throwsStateError);
    expect(platform.children, isEmpty);
  });
}
