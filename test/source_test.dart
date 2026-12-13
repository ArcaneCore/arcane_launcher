import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/di.dart';
import 'package:arcane_launcher/feature/version/version_manager.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:get_it/get_it.dart';
import 'package:arcane_launcher/feature/version/source.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fake_services.dart';

void main() {
  late Directory root;
  late PortablePaths paths;
  late TaskQueue queue;
  late ServerEntity s;
  late String git, remote, code;
  String run(String cwd, List<String> args, {bool conflict = false}) {
    final r = Process.runSync(git, [
      '-c',
      'user.name=Arcane',
      '-c',
      'user.email=test@example.invalid',
      '-c',
      'commit.gpgSign=false',
      ...args,
    ], workingDirectory: cwd);
    expect(r.exitCode, conflict ? 1 : 0, reason: '$args ${r.stderr}');
    return r.stdout.toString().trim();
  }

  void commit(String dir, String change) {
    File(p.join(dir, 'file.txt')).writeAsStringSync(change);
    run(dir, ['add', '.']);
    run(dir, ['commit', '-m', change]);
  }

  Future<void> exercise(
    Future<void> Function(SourceRepository repo) work,
  ) async {
    final t = queue.submit(
      instanceId: s.id!,
      instanceName: 'test',
      operation: 'inspect',
      digest: 'test',
      run: (ctx) => work(SourceRepository(s, git, ctx)),
    );
    await queue.wait(t);
    expect(t.error, isNull, reason: queue.log(t));
  }

  setUp(() {
    final where = Process.runSync(Platform.isWindows ? 'where.exe' : 'which', [
      'git',
    ]);
    git = where.stdout.toString().split(RegExp(r'[\r\n]')).first;
    root = Directory.systemTemp.createTempSync('Arcane 开发 ');
    paths = PortablePaths(root.path);
    remote = paths.inside('upstream');
    Directory(remote).createSync();
    run(remote, ['init', '-b', 'main']);
    File(p.join(remote, 'CMakeLists.txt'))
        .writeAsStringSync('project(AzerothCore)');
    File(p.join(remote, '.gitignore')).writeAsStringSync('modules/\n');
    commit(remote, 'v1');
    code = paths.inside('code');
    run(root.path, ['clone', remote, code]);
    s = ServerEntity(
      id: 'test',
      root: root.path,
      mode: InstanceMode.source,
      sourcePath: code,
      adapter: 'azerothcore',
    );
    queue = TaskQueue(paths);
  });
  tearDown(() async {
    await queue.dispose();
    await root.delete(recursive: true);
  });

  test('managed policy needs separate trust, pauses on edits, keeps last remote when offline', () async {
    final platform = FakeServices();
    Di.instance.ensureInitialized(paths: paths, platform: platform);
    final get = GetIt.instance;
    try {
      s.sourcePolicy = 'managed';
      await get<ServerViewModel>().store(s);
      final manager = get<VersionManager>();
      manager.poll();
      expect(manager.queue.tasks, isEmpty);
      final manual = manager.check('test');
      await manager.queue.wait(manual);
      expect(manual.error, isNull);
      final state = manager.checked('test')!;
      expect(state.safe, isTrue);
      final f = File(paths.inside('code/new.cpp'))
        ..writeAsStringSync('developer');
      manager.automate('test', state);
      final automatic = manager.queue.tasks.first;
      await manager.queue.wait(automatic);
      expect(automatic.step, contains('Local changes'));
      expect(f.readAsStringSync(), 'developer');
      expect(Directory(paths.inside('.arcane/staging')).existsSync(), isFalse);
      final last = manager.metadata('test', 'remote');
      Directory(remote).renameSync(paths.inside('offline'));
      final offline = manager.check('test');
      await manager.queue.wait(offline);
      expect(offline.status, TaskStatus.failed);
      expect(manager.metadata('test', 'remote'), last);
      expect(manager.checked('test')!.remote, isNull);
      expect(platform.children, isEmpty);
    } finally {
      await get.reset();
      platform.dispose();
    }
  }, skip: !Platform.isWindows);

  test('fetch and pin only in private workspace, preserve Git and ignored local modules', () async {
    final mod = paths.inside('code/modules/mod-git');
    Directory(p.join(mod, 'src')).createSync(recursive: true);
    run(mod, ['init', '-b', 'main']);
    commit(mod, 'module');
    final local = File(paths.inside('code/modules/mod-custom/src/custom.cpp'))
      ..createSync(recursive: true)
      ..writeAsStringSync('custom');
    final head = run(code, ['rev-parse', 'HEAD']);
    final index = fileHash(paths, 'code/.git/index');
    final moduleIndex = fileHash(paths, 'code/modules/mod-git/.git/index');
    commit(remote, 'v2');
    await exercise((repo) async {
      final state = await repo.inspect();
      await repo.checkRemote(state);
      expect(state.safe, isTrue, reason: state.pause);
      expect(state.behind, 1);
      expect(state.enabled, ['mod-custom', 'mod-git']);
      expect(state.modules['mod-git']!['source'], 'git');
      final copy = await repo.snapshot(state, local: false);
      expect(File(p.join(copy, 'file.txt')).readAsStringSync().trim(), 'v2');
      expect(
        File(p.join(copy, 'modules/mod-custom/src/custom.cpp'))
            .readAsStringSync(),
        'custom',
      );
      expect(run(code, ['rev-parse', 'origin/main']), head);
      expect(run(code, ['rev-parse', 'HEAD']), head);
      expect(fileHash(paths, 'code/.git/index'), index);
      expect(fileHash(paths, 'code/modules/mod-git/.git/index'), moduleIndex);
      local.writeAsStringSync('changed');
      expect((await repo.inspect()).trust, isNot(state.trust));
      File(p.join(mod, 'untracked')).writeAsStringSync('x');
      expect((await repo.inspect()).pause, contains('mod-git'));
      run(remote, ['checkout', '-b', 'rewrite', head]);
      commit(remote, 'other');
      run(remote, ['branch', '-f', 'main', 'rewrite']);
      File(p.join(mod, 'untracked')).deleteSync();
      final changed = await repo.inspect();
      await repo.checkRemote(changed, previous: state.remote);
      expect(changed.pause, contains('history'));
    });
  });
  test('dirty local snapshot includes staged, unstaged and untracked files, conflict blocks', () async {
    final f = File(paths.inside('code/file.txt'))..writeAsStringSync('index');
    run(code, ['add', 'file.txt']);
    f.writeAsStringSync('working copy');
    File(paths.inside('code/new.cpp')).writeAsStringSync('new');
    final index = fileHash(paths, 'code/.git/index');
    await exercise((repo) async {
      final state = await repo.inspect();
      await repo.checkRemote(state);
      expect(state.safe, isFalse);
      expect(state.core.changes, contains('new.cpp'));
      final copy = await repo.snapshot(state, local: true);
      expect(File(p.join(copy, 'file.txt')).readAsStringSync(), 'working copy');
      expect(File(p.join(copy, 'new.cpp')).readAsStringSync(), 'new');
      expect(fileHash(paths, 'code/.git/index'), index);
      commit(code, 'development');
      commit(remote, 'remote');
      final diverged = await repo.inspect();
      await repo.checkRemote(diverged);
      expect(diverged.pause, contains('diverged'));
      run(code, ['pull', '--no-rebase', 'origin', 'main'], conflict: true);
      final conflict = await repo.inspect();
      expect(() => conflict.requireBuildable(local: true), throwsStateError);
    });
  });
  test(
    'detached, missing selected modules and unsupported modes fail closed',
    () async {
      run(code, ['checkout', '--detach']);
      await exercise((repo) async {
        expect((await repo.inspect()).pause, contains('detached'));
        File(paths.inside(moduleFile))
          ..createSync(recursive: true)
          ..writeAsStringSync(
            'schema_version: 1\nmodules:\n  - id: missing\n    enabled: true\n    path: code/modules/missing\n',
          );
        await expectLater(repo.inspect(), throwsStateError);
        expect(
          () => instanceRoot(s.copyWith(mode: InstanceMode.prebuilt)),
          throwsStateError,
        );
      });
    },
  );
}
