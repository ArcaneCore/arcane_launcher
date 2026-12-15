import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/catalog/catalog.dart';
import 'package:arcane_launcher/feature/catalog/catalog_manager.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/dependency_installer.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/environment/package_cache.dart';
import 'package:arcane_launcher/feature/installation/checkout.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/feature/modules/evidence.dart';
import 'package:arcane_launcher/feature/modules/module_manager.dart';
import 'package:arcane_launcher/feature/modules/requirements.dart';
import 'package:arcane_launcher/feature/modules/selection.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/version_manager.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/fake_services.dart';

class _Tools extends WindowsToolchain {
  _Tools(super.paths);
  final git = Process.runSync(Platform.isWindows ? 'where.exe' : 'which', [
    'git',
  ]).stdout.toString().split(RegExp(r'[\r\n]')).first;
  @override
  Future<ToolResult> find(
    Component component,
    TaskContext context, {
    String instance = '',
    String mysql = '',
    String selected = '',
  }) async {
    if (component == Component.git) return ToolResult(git, '2');
    if (component == Component.cmake || component == Component.msvc) {
      return super.find(component, context);
    }
    return ToolResult(paths.inside('deps'), 'fixture');
  }
}

const project = r'''
cmake_minimum_required(VERSION 3.16)
project(AzerothCore LANGUAGES CXX)
set(out "${CMAKE_BINARY_DIR}/bin/RelWithDebInfo")
file(MAKE_DIRECTORY "${out}/configs")
file(WRITE "${out}/configs/worldserver.conf.dist" "Key = 1")
add_executable(worldserver main.cpp)
set_target_properties(worldserver PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
file(GLOB dirs RELATIVE "${CMAKE_SOURCE_DIR}/modules" "modules/*")
set(ids "")
foreach(id IN LISTS dirs)
  string(TOUPPER "${id}" upper)
  if(MODULE_${upper} STREQUAL "static")
    string(APPEND ids "${id},")
    target_sources(worldserver PRIVATE modules/${id}/src/mod.cpp)
  endif()
endforeach()
file(WRITE "${CMAKE_BINARY_DIR}/src/server/apps/worldserver.vcxproj" "AC_MODULES_LIST=\"${ids}\"")
''';

void main() {
  late Directory dir;
  late PortablePaths paths, root;
  late TaskQueue queue;
  late ModuleManager manager;
  late ServerEntity server;
  late FakeServices platform;
  late _Tools tools;
  const id = 'lab';

  File write(String name, String data) => File(root.inside(name))
    ..createSync(recursive: true)
    ..writeAsStringSync(data);
  String git(String folder, List<String> args) {
    final r = Process.runSync(tools.git, [
      '-c',
      'user.name=Test',
      '-c',
      'user.email=test@example.invalid',
      '-c',
      'commit.gpgSign=false',
      ...args,
    ], workingDirectory: root.inside(folder));
    expect(r.exitCode, 0, reason: '$args · ${r.stderr}');
    return r.stdout.toString().trim();
  }

  void commit(String folder, String msg) {
    git(folder, ['add', '.']);
    git(folder, ['commit', '-m', msg]);
  }

  Future<void> success(TaskRecord task) async {
    await queue.wait(task);
    expect(task.status, TaskStatus.succeeded, reason: queue.log(task));
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('P8 本地 ');
    paths = PortablePaths(dir.path);
    root = PortablePaths(paths.inside('instance'));
    platform = FakeServices();
    queue = TaskQueue(paths);
    final store = YamlStore(paths);
    final servers = ServerViewModel(InstanceRepository(store));
    tools = _Tools(root);
    final environment = EnvironmentManager(
      store,
      servers,
      queue,
      DependencyInstaller(PackageCache(paths), tools),
    );
    manager = ModuleManager(
      VersionManager(
        environment,
        ServiceManager(paths, platform),
        catalog: CatalogManager(environment),
      ),
    );
    write('code/CMakeLists.txt', project);
    write('code/main.cpp', 'int main(){return 0;}');
    write('code/data/sql/test.sql', 'SELECT 1;');
    write('core/worldserver.exe', 'live');
    server = ServerEntity(
      id: id,
      name: 'Realm',
      root: root.root,
      adapter: 'azerothcore',
      mode: InstanceMode.source,
      sourcePath: root.inside('code'),
      worldServerPath: root.inside('core/worldserver.exe'),
    );
    await servers.store(server);
  });
  tearDown(() async {
    await queue.dispose();
    manager.versions.dispose();
    manager.versions.services.dispose();
    platform.dispose();
    await dir.delete(recursive: true);
  });

  test('compatibility uses actual origins, branch, commits and conflicts across aliases', () {
    final core = {
      'repository': InstallSource.official,
      'branch': 'master',
      'commit': 'base',
      'dirty': false,
    };
    expect(
      repositoryIdentity('github.com/Mod-Playerbots/azerothcore-wotlk.git'),
      repositoryIdentity(botsCore),
    );
    final bots = {
      'enabled': true,
      'repository': 'https://github.com/mod-playerbots/mod-playerbots.git',
    };
    expect(
      moduleProblems({'renamed': bots}, core).single,
      contains(botsBranch),
    );
    expect(
      moduleProblems(
        {'renamed': bots},
        {...core, 'repository': botsCore, 'branch': botsBranch},
      ),
      isEmpty,
    );
    expect(
      moduleProblems({
        'mod-ah-bot': {'enabled': true},
        'rename': {
          'enabled': true,
          'repository': 'https://github.com/test/mod-ah-bot-plus.git',
        },
      }, core).single,
      contains('conflict'),
    );
    Json module(String name, String other) => {
      'enabled': true,
      'repository': 'https://github.com/org/$name',
      'rules': {
        'requires': {other: 'github.com/org/$other'},
      },
    };
    expect(
      moduleProblems({'a': module('a', 'b')}, core).single,
      contains('requires'),
    );
    expect(
      moduleProblems({
        'a': module('a', 'b'),
        'b': module('b', 'a'),
      }, core).single,
      contains('Circular'),
    );
    final m = {
      'dirty': false,
      'commit': 'mod',
      'rules': {
        'compatibility': {
          'repository': InstallSource.official,
          'branch': 'master',
          'verified': {
            'core_commit': 'base',
            'module_commit': 'mod',
            'toolchain': 'VC143',
            'date': '2026-12-15',
          },
        },
      },
    };
    expect(assessModule('m', m, core).status, Compatibility.verified);
    expect(
      assessModule('m', {...m, 'dirty': true}, core).status,
      Compatibility.matches,
    );
    expect(
      assessModule('m', m, {...core, 'branch': 'other'}).status,
      Compatibility.incompatible,
    );
    expect(assessModule('m', {}, core).status, Compatibility.unknown);
  });

  test('external local modules stay local, stale plans and same-name replacements are refused', () async {
    final local = write('code/modules/my-mod/src/mod.cpp', '//mine');
    final extra = Directory(paths.inside('separate folder'));
    final cpp = File(p.join(extra.path, 'src/mod.cpp'))
      ..createSync(recursive: true)
      ..writeAsStringSync('a');
    var scanned = await manager.scan(id);
    await expectLater(
      manager.preview(id, scanned, {
        'MY-MOD': ModuleChange(
          ModuleAction.add,
          source: InstallSource(root.inside('code'), 'main'),
        ),
      }),
      throwsStateError,
    );
    final pending = {
      'extra': ModuleChange(ModuleAction.register, directory: extra.path),
    };
    final stale = await manager.preview(id, scanned, pending);
    cpp.writeAsStringSync('b');
    final bad = manager.apply(stale);
    await queue.wait(bad);
    expect(bad.status, TaskStatus.failed);
    expect(readModules(root), isNull);
    final reviewed = await manager.preview(id, scanned, pending);
    await success(manager.apply(reviewed));
    expect(readModules(root)!.keys, containsAll(['my-mod', 'extra']));
    scanned = await manager.scan(id);
    expect(scanned.modules['extra']!['source'], 'local');
    final remove = await manager.preview(id, scanned, {
      'extra': const ModuleChange(ModuleAction.remove),
      'my-mod': const ModuleChange(ModuleAction.disable),
    });
    await success(manager.apply(remove));
    expect((await manager.scan(id)).enabled, isEmpty);
    expect(local.readAsStringSync(), '//mine');
    expect(cpp.readAsStringSync(), 'b');
    expect(Directory(p.join(extra.path, '.git')).existsSync(), isFalse);
    expect(await manager.unused(id), isEmpty);
    expect(platform.children, isEmpty);
  });

  test('market records bind metadata without replacing local files and survive offline', () async {
    write('code/modules/test/src/mod.cpp', '//my module');
    write('market/catalog.yaml', '''
schema_version: 1
id: ac
name: Test
resources:
  - {kind: modules, id: demo, path: demo.yaml}
''');
    write('market/demo.yaml', '''
schema_version: 1
id: demo
name: {en_US: Demo, zh_CN: 示例}
repository: {url: https://github.com/test/demo.git}
compatibility: {adapters: [azerothcore]}
configuration: [test.conf]
manual_steps: ["Review documentation"]
database: {contains_sql: true}
''');
    final catalog = manager.versions.catalog!;
    await catalog.publish(
      await catalog.preview(SourceType.local, root.inside('market')),
    );
    final item = catalog.lookup('ac/modules/demo')!;
    final pending = {'test': ModuleChange(ModuleAction.describe, entry: item)};
    final blocked = await manager.preview(id, await manager.scan(id), pending);
    expect(blocked.problems.join(), contains('missing template'));
    expect(blocked.problems.join(), contains('SQL'));
    expect(() => manager.apply(blocked), throwsStateError);
    write('code/modules/test/conf/test.conf.dist', 'Key = 42');
    write('code/modules/test/data/sql/file.sql', 'SELECT 1;');
    final plan = await manager.preview(id, await manager.scan(id), pending);
    expect(plan.summary.join(), contains('Review documentation'));
    await success(manager.apply(plan));
    await catalog.remove(item.source);
    final record = (await manager.scan(id)).modules['test']!;
    expect(record['source'], 'local');
    expect(record['catalog'], item.key);
    expect(record['rules']['database']['contains_sql'], true);
  });

  test('independent Git update, pin, stale upstream, cleanup and original checkout protection', () async {
    write('remote/src/mod.cpp', '//v1');
    git('remote', ['init', '-b', 'main']);
    commit('remote', 'first');
    final first = git('remote', ['rev-parse', 'HEAD']);
    final source = InstallSource(root.inside('remote'), 'main');
    final add = await manager.preview(id, await manager.scan(id), {
      'one': ModuleChange(ModuleAction.add, source: source),
    });
    expect(add.problems, isEmpty);
    await success(manager.apply(add));
    final current = await manager.scan(id);
    expect(current.modules['one']!['commit'], first);
    write('remote/src/mod.cpp', '//v2');
    commit('remote', 'second');
    final next = git('remote', ['rev-parse', 'HEAD']);
    expect(await manager.updates(id, current), {'one': next});
    expect((await manager.scan(id)).modules['one']!['commit'], first);
    await expectLater(
      manager.preview(id, current, {
        'one': ModuleChange(ModuleAction.update, commit: first),
      }),
      throwsA(predicate((error) => '$error'.contains('Module commit'))),
    );
    expect(readModules(root)!['one']!['resolved'], first);
    expect(
      Directory(root.inside('.arcane/workspace/modules'))
          .listSync(recursive: true)
          .where((entry) => p.basename(entry.path).startsWith('.incoming-')),
      isEmpty,
    );
    final update = await manager.preview(id, current, {
      'one': ModuleChange(ModuleAction.update, commit: next),
    });
    final prior = File(p.join(current.roots['one']!, 'src/mod.cpp'));
    final saved = prior.readAsBytesSync();
    prior.writeAsStringSync('// developer edit after preview');
    final changed = manager.apply(update);
    await queue.wait(changed);
    expect(changed.error, contains('Current modules'));
    expect(readModules(root)!['one']!['resolved'], first);
    prior.writeAsBytesSync(saved);
    await success(manager.apply(update));
    final updated = await manager.scan(id);
    expect(updated.modules['one']!['commit'], next);
    final cleanup = await manager.unused(id);
    expect(cleanup.length, 1);
    final old = File(p.join(root.inside(cleanup.keys.single), 'src/mod.cpp'));
    old.writeAsStringSync('manual change');
    final refused = manager.clean(id, cleanup);
    await queue.wait(refused);
    expect(refused.status, TaskStatus.failed);
    expect(old.readAsStringSync(), 'manual change');
    final pin = await manager.preview(id, updated, {
      'one': const ModuleChange(ModuleAction.pin),
    });
    await success(manager.apply(pin));
    final pinned = await manager.scan(id);
    expect(await manager.updates(id, pinned), isEmpty);
    await expectLater(
      manager.preview(id, pinned, {
        'one': ModuleChange(ModuleAction.update, commit: first),
      }),
      throwsStateError,
    );
    await success(
      manager.apply(
        await manager.preview(id, pinned, {
          'one': const ModuleChange(ModuleAction.remove),
        }),
      ),
    );
    final safe = await manager.unused(id);
    expect(safe, hasLength(1));
    await success(manager.clean(id, safe));
    expect(Directory(root.inside(safe.keys.single)).existsSync(), isFalse);
    expect(old.existsSync(), isTrue);
    expect(git('remote', ['rev-parse', 'HEAD']), next);
    final fixed = await manager.preview(id, await manager.scan(id), {
      'frozen': ModuleChange(ModuleAction.add, source: source, commit: first),
    });
    await success(manager.apply(fixed));
    expect((await manager.scan(id)).modules['frozen']!['commit'], first);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('imported Git update uses a private overlay, never masks subsequent developer edits', () async {
    write('remote/src/mod.cpp', '//v1');
    git('remote', ['init', '-b', 'main']);
    commit('remote', 'first');
    const folder = 'code/modules/kept';
    git('code', ['clone', root.inside('remote'), root.inside(folder)]);
    final original = git(folder, ['rev-parse', 'HEAD']);
    final index = fileHash(root, '$folder/.git/index');
    write('remote/src/mod.cpp', '//v2');
    commit('remote', 'second');
    final latest = git('remote', ['rev-parse', 'HEAD']);
    final before = await manager.scan(id);
    final review = await manager.preview(id, before, {
      'kept': ModuleChange(ModuleAction.update, commit: latest),
    });
    expect(review.problems, isEmpty);
    await success(manager.apply(review));
    final updated = await manager.scan(id);
    expect(updated.modules['kept']!['commit'], latest);
    expect(git(folder, ['rev-parse', 'HEAD']), original);
    expect(fileHash(root, '$folder/.git/index'), index);
    write('$folder/src/mod.cpp', '// developer edit');
    final stale = await manager.scan(id);
    expect(
      stale.problems().join(),
      contains('Local directory takes precedence'),
    );
    expect(() => stale.requireBuildable(local: true), throwsStateError);
    await success(
      manager.apply(
        await manager.preview(id, stale, {
          'kept': const ModuleChange(ModuleAction.remove),
        }),
      ),
    );
    final visible = await manager.scan(id);
    expect(visible.modules['kept']!['dirty'], true);
    expect(visible.enabled, isEmpty);
    expect(
      File(root.inside('$folder/src/mod.cpp')).readAsStringSync(),
      '// developer edit',
    );
    await expectLater(
      manager.preview(id, visible, {
        'kept': ModuleChange(ModuleAction.update, commit: latest),
      }),
      throwsStateError,
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('duplicate templates and SQL are blocked before any build, individual disable resolves both', () async {
    for (final m in ['a', 'b']) {
      write('code/modules/$m/src/mod.cpp', '// module');
      write('code/modules/$m/conf/test.conf.dist', 'Test = 1');
      write('code/modules/$m/data/sql/world/update.sql', 'SELECT 1;');
    }
    final scanned = await manager.scan(id);
    final blocked = await manager.preview(id, scanned, {});
    expect(blocked.problems.join(), contains('configuration'));
    expect(blocked.problems.join(), contains('SQL file'));
    expect(
      () => manager.apply(blocked, target: BuildTarget.world),
      throwsStateError,
    );
    expect(readModules(root), isNull);
    final fixed = await manager.preview(id, scanned, {
      'b': const ModuleChange(ModuleAction.disable),
    });
    await success(manager.apply(fixed));
    final applied = await manager.scan(id);
    expect(applied.enabled, ['a']);
    expect(
      File(root.inside('code/modules/b/conf/test.conf.dist')).existsSync(),
      isTrue,
    );
    final changed = await manager.preview(id, applied, {
      'a': const ModuleChange(ModuleAction.disable),
    });
    final file = File(root.inside(moduleFile));
    file.writeAsStringSync('${file.readAsStringSync()}\n# external');
    final job = manager.apply(changed);
    await queue.wait(job);
    expect(job.status, TaskStatus.failed);
    expect(file.readAsStringSync(), contains('# external'));
  });

  test(
    'two actual C++ modules become one verified World candidate, failure leaves deployment untouched',
    () async {
      for (final name in libraries) {
        write(
          'deps/${name == 'libmysql.dll' ? 'lib' : 'bin'}/$name',
          'test runtime',
        );
      }
      write('libraries/a/src/mod.cpp', 'int a(){return 1;}');
      write('libraries/b/src/mod.cpp', 'int b(){return 2;}');
      for (final id in ['a', 'b']) {
        write('libraries/$id/conf/$id.conf.dist', '${id}Enabled = 1');
        write('libraries/$id/data/sql/$id.sql', 'SELECT 1;');
      }
      final pending = {
        for (final name in ['a', 'b'])
          name: ModuleChange(
            ModuleAction.register,
            directory: root.inside('libraries/$name'),
          ),
      };
      final plan = await manager.preview(id, await manager.scan(id), pending);
      final build = manager.apply(plan, target: BuildTarget.world);
      await success(build);
      expect(
        queue.tasks.where((t) => t.operation == 'Build module plan'),
        hasLength(1),
      );
      expect(
        RegExp('Compiling World').allMatches(queue.log(build)),
        hasLength(1),
      );
      final c = Candidate.read(server, build.id);
      expect(c.target, BuildTarget.world);
      expect(c.manifest['compiledModules'], ['a', 'b']);
      expect(
        c.files.keys,
        containsAll([
          'configs/modules/a.conf.dist',
          'configs/modules/b.conf.dist',
          'sql-source/modules/b/data/sql/b.sql',
        ]),
      );
      final evidence = await ModuleEvidence.read(server, manager.versions);
      expect(evidence.candidate.keys, containsAll(['a', 'b']));
      expect(evidence.deployedBuild, isNull);
      for (final file in c.files.keys) {
        final dest = File(root.inside('core/$file'));
        dest.parent.createSync(recursive: true);
        File(root.inside('${c.folder}/files/$file')).copySync(dest.path);
      }
      saveJson(root, deploymentFile, c.deployment(server));
      final baseline = fileHash(root, deploymentFile);
      final exe = fileHash(root, 'core/worldserver.exe');
      expect(
        (await ModuleEvidence.read(server, manager.versions)).deployed.keys,
        containsAll(['a', 'b']),
      );
      write('libraries/a/src/mod.cpp', '#error broken module');
      final retry = await manager.preview(id, await manager.scan(id), {
        'b': const ModuleChange(ModuleAction.disable),
      });
      final failed = manager.apply(retry, target: BuildTarget.world);
      await queue.wait(failed);
      expect(failed.error, contains('cmake'));
      expect(queue.log(failed), contains('Compiling World'));
      expect(fileHash(root, deploymentFile), baseline);
      expect(fileHash(root, 'core/worldserver.exe'), exe);
      expect(Candidate.list(server), hasLength(1));
      expect(
        (await ModuleEvidence.read(server, manager.versions)).deployed,
        hasLength(2),
      );
      write('core/worldserver.exe', 'replaced');
      write('core/configs/modules/a.conf', 'aEnabled = 1');
      write('build/CMakeCache.txt', 'MODULE_A:STRING=static');
      final stale = await ModuleEvidence.read(server, manager.versions);
      expect(stale.deployedBuild, isNull);
      expect(stale.deployed, isEmpty);
      expect(platform.children, isEmpty);
    },
    skip:
        !Platform.isWindows ||
        !const bool.fromEnvironment('ARCANE_BUILD_SMOKE'),
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
