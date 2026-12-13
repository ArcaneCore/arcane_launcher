import 'dart:async';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/dependency_installer.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/environment/package_cache.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

class _Tools extends WindowsToolchain {
  _Tools(super.paths);
  int inspections = 0;
  bool failRecheck = false;
  bool installed = false;
  @override
  Future<ToolResult> inspect(
    Component component,
    String root,
    TaskContext context,
  ) async {
    inspections++;
    if (failRecheck && inspections == 2) throw StateError('Recheck failed');
    return ToolResult(root, '1.0');
  }

  @override
  Future<ToolResult> find(
    Component component,
    TaskContext context, {
    String instance = '',
    String mysql = '',
    String selected = '',
  }) async {
    return ToolResult(instance, '1.0', error: installed ? null : 'Missing');
  }
}

List<int> archive(String name) {
  final zip = Archive()..addFile(ArchiveFile.string(name, 'tool'));
  return ZipEncoder().encode(zip);
}

Package package(List<int> bytes) => Package(
  'https://example.org/tool.zip',
  sha256.convert(bytes).toString(),
  bytes.length,
);

void main() {
  late Directory root;
  late PortablePaths paths;
  late TaskQueue queue;
  late _Tools tools;
  late PackageCache cache;
  late DependencyInstaller installer;
  late int downloads, signatures, installs;
  final bytes = archive('cmd/git.exe');
  final pkg = package(bytes);
  final def = Dependency(Component.git, '1.0', pkg, ['cmd/git.exe']);
  final system = Dependency(
    Component.msvc,
    '1.0',
    pkg,
    [],
    type: PackageType.visualStudio,
  );
  setUp(() {
    root = Directory.systemTemp.createTempSync('环境 sample ');
    paths = PortablePaths(root.path);
    queue = TaskQueue(paths);
    tools = _Tools(paths);
    downloads = signatures = installs = 0;
    cache = PackageCache(
      paths,
      download: (_, file, ctx) async {
        downloads++;
        await file.writeAsBytes(bytes);
      },
    );
    installer = DependencyInstaller(
      cache,
      tools,
      authenticate: (_) async {
        signatures++;
      },
      systemInstall: (_) async {
        installs++;
        return 0;
      },
    );
  });
  tearDown(() async {
    await queue.dispose();
    await root.delete(recursive: true);
  });
  TaskRecord run(TaskWork action) => queue.submit(
    instanceId: 'test',
    instanceName: 'Test',
    operation: 'Download',
    digest: pkg.key,
    resources: {pkg.key},
    run: action,
  );
  Future<TaskRecord> execute(TaskWork action) async {
    final task = run(action);
    await queue.wait(task);
    return task;
  }

  Iterable<FileSystemEntity> partials() =>
      root.listSync(recursive: true).where((f) => f.path.endsWith('.part'));

  test(
    'pinned archives are published once and reuse revalidates cached bytes',
    () async {
      final a = run((ctx) async {
        await installer.install(def, ctx);
      });
      final b = run((ctx) async {
        await installer.install(def, ctx);
      });
      await queue.wait(b);
      expect(a.status, TaskStatus.succeeded, reason: a.error);
      expect(b.status, TaskStatus.succeeded, reason: b.error);
      expect(downloads, 1);
      expect(tools.inspections, 3);
      expect(signatures, 2);
      expect(
        File(paths.inside('${def.location}/cmd/git.exe')).readAsStringSync(),
        'tool',
      );
      await execute((ctx) async {
        await cache.obtain(pkg, ctx);
      });
      expect(downloads, 1);
      cache.file(pkg).writeAsBytesSync(List.filled(bytes.length, 0));
      await execute((ctx) async {
        await cache.obtain(pkg, ctx);
      });
      expect(downloads, 2);
      expect(cache.file(pkg).readAsBytesSync(), bytes);
      expect(partials(), isEmpty);
    },
  );

  test('untrusted metadata or changed package stops before authentication or execution', () async {
    for (final bad in [
      Package(pkg.url, '', pkg.bytes),
      Package('http://example.org/tool.zip', pkg.sha256, pkg.bytes),
      Package(pkg.url, '0' * 64, pkg.bytes),
    ]) {
      final task = await execute((ctx) async {
        await installer.install(
          Dependency(
            Component.msvc,
            '1.0',
            bad,
            [],
            type: PackageType.visualStudio,
          ),
          ctx,
        );
      });
      expect(task.status, TaskStatus.failed);
      expect(cache.file(bad).existsSync(), isFalse);
    }
    expect(downloads, 1);
    expect(signatures, 0);
    expect(installs, 0);
    expect(partials(), isEmpty);
  });

  test(
    'cancel mid-download, remove partial, retry from verified local package',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final slow = PackageCache(
        paths,
        download: (_, f, ctx) async {
          await f.writeAsBytes([1]);
          entered.complete();
          await release.future;
        },
      );
      final job = run((ctx) async {
        await slow.obtain(pkg, ctx);
      });
      await entered.future;
      queue.cancel(job);
      release.complete();
      await queue.wait(job);
      expect(job.status, TaskStatus.cancelled);
      expect(partials(), isEmpty);
      expect(cache.file(pkg).existsSync(), isFalse);
      final local = File(paths.inside('local.zip'))..writeAsBytesSync(bytes);
      final ok = await execute((ctx) async {
        await installer.install(def, ctx, local: local);
      });
      expect(ok.status, TaskStatus.succeeded, reason: ok.error);
      expect(downloads, 0);
      expect(local.readAsBytesSync(), bytes);
    },
  );

  test(
    'cancelling verification discards staging but retains the verified ZIP',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final pausing = DependencyInstaller(
        cache,
        tools,
        authenticate: (_) async {
          entered.complete();
          await release.future;
        },
      );
      final task = run((ctx) async {
        await pausing.install(def, ctx);
      });
      await entered.future;
      queue.cancel(task);
      release.complete();
      await queue.wait(task);
      expect(task.status, TaskStatus.cancelled);
      expect(tools.inspections, 0);
      expect(cache.file(pkg).existsSync(), isTrue);
      expect(Directory(paths.inside(def.location)).existsSync(), isFalse);
      expect(Directory(paths.inside('cache/staging')).listSync(), isEmpty);
    },
  );

  test(
    'insufficient space and a missing required file stop before probing',
    () async {
      final full = DependencyInstaller(cache, tools, available: (_) => 0);
      final task = await execute((ctx) async {
        await full.install(def, ctx);
      });
      expect(task.status, TaskStatus.failed);
      expect(downloads, 0);
      final incomplete = Dependency(Component.git, '1.0', pkg, ['missing.exe']);
      final missing = await execute((ctx) async {
        await installer.install(incomplete, ctx);
      });
      expect(missing.status, TaskStatus.failed);
      expect(tools.inspections, 0);
      expect(Directory(paths.inside(def.location)).existsSync(), isFalse);
      expect(Directory(paths.inside('cache/staging')).listSync(), isEmpty);
    },
  );

  test('checks Boost headers and matching x64 libraries, preferring the selected folder', () async {
    final probe = WindowsToolchain(paths);
    String prepare(String base) {
      final folder = Directory(paths.inside(base))..createSync(recursive: true);
      void write(String name, String text) {
        final file = File(paths.inside('$base/$name'));
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(text);
      }

      write('boost/version.hpp', '#define BOOST_VERSION 108500');
      for (final lib in [
        'filesystem',
        'program_options',
        'iostreams',
        'regex',
      ]) {
        write('lib64-msvc-14.3/libboost_$lib-vc143-mt-x64-1_85.lib', 'sample');
      }
      return folder.path;
    }

    final explicit = prepare('chosen');
    final existing = prepare('deps-portable/boost_1_85_0');
    final task = await execute((ctx) async {
      Future<ToolResult> check() => probe.find(
        Component.boost,
        ctx,
        instance: root.path,
        selected: explicit,
      );
      expect((await check()).path, explicit);
      File(
        paths.inside(
          'chosen/lib64-msvc-14.3/libboost_regex-vc143-mt-x64-1_85.lib',
        ),
      ).deleteSync();
      expect((await check()).path, existing);
    });
    expect(task.status, TaskStatus.succeeded, reason: task.error);
  });

  test('unsafe ZIP paths and Windows aliases cannot escape staging', () async {
    for (final name in [
      '../outside',
      r'..\outside',
      r'C:\Windows\test',
      '/absolute',
      'NUL.txt',
      'data:stream',
      'evil./a',
    ]) {
      final file = File(paths.inside('file.zip'))
        ..writeAsBytesSync(archive(name));
      await expectLater(
        unpackZip(file.path, paths.inside('stage'), 1024),
        throwsA(isA<FormatException>()),
      );
      expect(File(paths.inside('outside')).existsSync(), isFalse);
    }
  });

  test(
    'failure at final inspection rolls back the published directory only',
    () async {
      final keep = File(paths.inside('keep.txt'))..writeAsStringSync('keep');
      tools.failRecheck = true;
      final job = await execute((ctx) async {
        await installer.install(def, ctx);
      });
      expect(job.status, TaskStatus.failed);
      expect(job.error, contains('Recheck failed'));
      expect(Directory(paths.inside(def.location)).existsSync(), isFalse);
      expect(Directory(paths.inside('cache/staging')).listSync(), isEmpty);
      expect(keep.readAsStringSync(), 'keep');
    },
  );

  test('installer rejects signature failure and a successful exit with missing tools', () async {
    final untrusted = DependencyInstaller(
      cache,
      tools,
      authenticate: (_) async => throw StateError('Bad signature'),
      systemInstall: (_) async {
        installs++;
        return 0;
      },
    );
    final failure = await execute((ctx) async {
      await untrusted.install(system, ctx);
    });
    expect(failure.status, TaskStatus.failed);
    expect(installs, 0);
    final incomplete = await execute((ctx) async {
      await installer.install(system, ctx);
    });
    expect(incomplete.status, TaskStatus.failed);
    expect(incomplete.error, contains('Missing'));
    tools.installed = true;
    final success = await execute((ctx) async {
      await installer.install(system, ctx);
    });
    expect(success.status, TaskStatus.succeeded);
    expect(installs, 2);
    expect(downloads, 1);
  });

  test('environment selections are portable, scoped, and retry requires fresh approval', () async {
    final store = YamlStore(paths);
    final servers = ServerViewModel(InstanceRepository(store));
    final vm = EnvironmentManager(store, servers, queue, installer);
    final folder = Directory(paths.inside('工具 folder'))..createSync();
    await vm.choose(vm.target, Component.cmake, folder.path);
    expect(
      File(paths.inside(YamlStore.environment)).readAsStringSync(),
      isNot(contains(root.path)),
    );
    final fresh = EnvironmentManager(store, servers, queue, installer);
    await fresh.load();
    expect(fresh.preference(vm.target, Component.cmake), folder.path);
    await fresh.choose(vm.target, Component.cmake, '');
    for (final name in ['A', 'B']) {
      final dir = Directory(paths.inside(name))..createSync();
      await servers.store(
        ServerEntity(
          name: name,
          adapter: 'azerothcore',
          mode: InstanceMode.source,
          root: dir.path,
          sourcePath: dir.path,
        ),
      );
    }
    final a = vm.target;
    final scan = vm.start(a);
    await servers.activate(servers.servers.last);
    await queue.wait(scan);
    expect(vm.result(a, Component.git)?.path, servers.servers.first.root);
    expect(vm.result(vm.target, Component.git), isNull);
    final job = vm.start(a, component: Component.msvc);
    expect(job.status, TaskStatus.waitingForUser);
    queue.cancel(job);
    final retry = vm.retry(job);
    expect(retry.instanceId, a);
    expect(retry.retryOf, job.id);
    expect(retry.status, TaskStatus.waitingForUser);
    expect(installs, 0);
    expect(downloads, 0);
    queue.cancel(retry);
  });
}
