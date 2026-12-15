import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/catalog/catalog.dart';
import 'package:arcane_launcher/feature/catalog/catalog_manager.dart';
import 'package:arcane_launcher/feature/catalog/manifest.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/installation/checkout.dart';
import 'package:arcane_launcher/feature/installation/installation_manager.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/version_manager.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/desktop.dart';

const index = '''
schema_version: 1
id: north
name: North
resources:
  - kind: emulators
    id: azerothcore-wotlk
    path: core/emulator.yaml
''';
const emulator = '''
schema_version: 1
id: azerothcore-wotlk
name: AzerothCore
adapter: azerothcore
platforms: [windows-x64]
repository:
  url: https://github.com/north/azerothcore.git
  branch: stable
build_file: build.yaml
''';
const build = '''
system: cmake
configuration: RelWithDebInfo
options:
  SCRIPTS: static
  MODULES: static
  TOOLS_BUILD: all
''';
const key = 'north/emulators/azerothcore-wotlk';
const files = {
  'catalog.yaml': index,
  'core/emulator.yaml': emulator,
  'core/build.yaml': build,
};

Future<CatalogSnapshot> parse(Map<String, String> inputs) =>
    CatalogSnapshot.read((path, _) async => utf8.encode(inputs[path]!));

void main() {
  late DesktopFixture app;
  late CatalogManager manager;
  late PortablePaths paths;
  late Directory dir;
  File write(String file, String data) => File(p.join(dir.path, file))
    ..createSync(recursive: true)
    ..writeAsStringSync(data);
  Future<CatalogPreview> preview() =>
      manager.preview(SourceType.local, dir.path);
  setUp(() {
    app = DesktopFixture();
    manager = app.get<CatalogManager>();
    paths = app.get<PortablePaths>();
    dir = Directory(paths.inside('目录 sample'));
    files.forEach(write);
  });
  tearDown(() => app.dispose());

  test(
    'the published two-file example works as local and static HTTPS',
    () async {
      final doc = File('docs/catalog_design.md').readAsStringSync();
      final examples = RegExp(r'```yaml\r?\n([\s\S]*?)```')
          .allMatches(doc)
          .toList();
      final input = {
        'catalog.yaml': examples[0][1]!,
        'emulators/azerothcore-wotlk/emulator.yaml': examples[1][1]!,
      };
      input.forEach(write);
      final local = await preview();
      final remote = CatalogManager(
        manager.environment,
        download: (uri, _, _) async =>
            utf8.encode(input[uri.path.substring(1)]!),
      );
      final https = await remote.preview(
        SourceType.https,
        'https://example.org/',
      );
      expect(https.next.digest, local.next.digest);
      expect(
        https.next.resources.values.single.repository,
        InstallSource.official,
      );
      await manager.publish(local);
      expect(manager.lookup('example/emulators/azerothcore-wotlk'), isNotNull);
    },
  );

  test('a stale registry write cannot switch the live cache pointer', () async {
    await manager.publish(await preview());
    final registry = File(paths.inside(YamlStore.sources));
    final original = registry.readAsStringSync();
    write('core/emulator.yaml', emulator.replaceAll('stable', 'next'));
    final candidate = await preview();
    registry.writeAsStringSync('$original\n# external edit\n');
    await expectLater(manager.publish(candidate), throwsStateError);
    expect(registry.readAsStringSync(), contains('# external edit'));
    expect(manager.lookup(key)!.resource.branch, 'stable');
    await manager.load();
    expect(manager.lookup(key)!.resource.branch, 'stable');
  });

  test('explicit review, parallel names, portable offline reload and retained bindings', () async {
    final change = await preview();
    expect(change.added.single, 'emulators/azerothcore-wotlk');
    expect(change.addresses.single, contains('stable'));
    expect(manager.lookup(key), isNull);
    expect(File(paths.inside(YamlStore.sources)).existsSync(), isFalse);
    await manager.publish(change);
    final row = manager.lookup(key)!;
    expect(
      manager.entries.where((r) => r.resource.name == 'AzerothCore'),
      hasLength(2),
    );
    expect(
      manager.lookup('arcane/emulators/azerothcore-wotlk')!.resource.repository,
      InstallSource.official,
    );
    final binding = CatalogBinding(
      row.key,
      row.resource.repository!,
      row.resource.branch!,
      row.resource.digest,
    );
    final setup = Setup.create(
      name: 'North',
      root: paths.inside('instance'),
      source: InstallSource(binding.repository, binding.branch),
      catalog: binding,
    );
    final receipt = {
      ...setup.inputs,
      'id': setup.id,
      'ports': setup.ports,
      'client': '',
      'mysql': '',
    };
    expect(Setup.read(receipt).server.catalog!.key, key);
    expect(() => app.get<InstallationManager>().build(setup), throwsStateError);
    Directory(setup.server.root).createSync();
    await app.servers.store(setup.server);
    final copy = await app.servers.repository.load();
    expect(copy.single.catalog!.toJson(), binding.toJson());
    final again = await manager.preview(
      SourceType.local,
      p.join(dir.path, '.'),
    );
    expect(again.previous, row.source);
    await manager.enable(row.source, false);
    await expectLater(manager.publish(again), throwsStateError);
    expect(manager.lookup(key), isNull);
    await manager.enable(manager.source('north')!, true);
    dir.renameSync(paths.inside('offline'));
    final reload = CatalogManager(manager.environment);
    await reload.load();
    expect(reload.warning, isNull);
    expect(reload.lookup(key)!.resource.branch, 'stable');
    expect(
      File(paths.inside(YamlStore.sources)).readAsStringSync(),
      isNot(contains(paths.root)),
    );
    await reload.remove(reload.source('north')!);
    expect(reload.lookup(key), isNull);
    expect(reload.lookup('arcane/emulators/azerothcore-wotlk'), isNotNull);
    expect(
      (await app.servers.repository.load()).single.catalog!.toJson(),
      binding.toJson(),
    );
    expect(app.platform.children, isEmpty);
  });

  test('invalid refresh keeps exact published snapshot, service and approval scope', () async {
    await manager.publish(await preview());
    final old = manager.source('north')!;
    final registry = File(paths.inside(YamlStore.sources)).readAsStringSync();
    final scope = manager.authority(key);
    final binding = CatalogBinding(
      key,
      manager.lookup(key)!.resource.repository!,
      'stable',
      'hash',
    );
    await app.register(source: true);
    final s = app.servers.activeServer
      ..catalog = binding
      ..sourcePolicy = 'managed';
    await app.servers.store(s);
    app.platform.autoReady = true;
    final services = app.get<ServiceManager>();
    await services.start(s, only: ServiceKind.mysql);
    final process = app.platform.children.single;
    final policy = {'approved': 'yes', 'catalog': scope};
    final versions = app.get<VersionManager>();
    saveJson(paths, 'storage/versions/${taskDigest(s.id!)}/automatic.json', {
      ...policy,
      'minutes': 15,
      'jobs': 1,
      'defer': false,
    });
    expect(versions.catalogPaused(s, policy), isFalse);
    for (final data in [
      'schema_version: [',
      index.replaceFirst('version: 1', 'version: 2'),
      index.replaceFirst('core/emulator.yaml', '../emulator.yaml'),
      index.replaceFirst('north', 'arcane'),
      '$index    sha256: "${'0' * 64}"\n',
    ]) {
      write('catalog.yaml', data);
      await expectLater(preview(), throwsStateError);
      expect(manager.source('north'), same(old));
    }
    write('catalog.yaml', index);
    write(
      'core/emulator.yaml',
      emulator.replaceFirst('adapter: azerothcore', 'adapter: shell'),
    );
    await expectLater(
      preview(),
      throwsA(predicate((e) => '$e'.contains('Unsupported adapter'))),
    );
    expect(File(paths.inside(YamlStore.sources)).readAsStringSync(), registry);
    expect(manager.authority(key), scope);
    write('core/emulator.yaml', emulator.replaceAll('stable', 'release'));
    final update = await preview();
    expect(update.addresses.single, contains('stable →'));
    expect(versions.catalogPaused(s, policy), isFalse);
    await manager.publish(update);
    expect(versions.catalogPaused(s, policy), isTrue);
    expect(s.catalog!.branch, 'stable');
    final count = manager.queue.tasks.length;
    versions.poll();
    expect(manager.queue.tasks, hasLength(count));
    final auto = versions.check(s.id!, automatic: true);
    await manager.queue.wait(auto);
    expect(auto.error, contains('Catalog source changed'));
    expect(process.verified, isTrue);
    expect(app.platform.stops, isEmpty);
    await services.stop(s);
    expect(app.programs.launched, isEmpty);
  });

  test(
    'reserved and colliding source IDs fail without writes to the registry',
    () async {
      for (final id in ['arcane', 'azerothcore']) {
        write('catalog.yaml', index.replaceFirst('north', id));
        await expectLater(preview(), throwsStateError);
      }
      expect(manager.sources, hasLength(2));
      expect(manager.store.exists(YamlStore.sources), isFalse);
    },
  );

  test('HTTPS preview reads only named paths, checks sha, failure and cancel preserve cache', () async {
    final urls = <Uri>[];
    final remote = {
      ...files,
      'catalog.yaml':
          '$index    sha256: ${sha256.convert(utf8.encode(emulator))}\n',
    };
    final started = Completer<void>();
    final release = Completer<void>();
    var stall = false;
    manager = CatalogManager(
      app.get<EnvironmentManager>(),
      download: (uri, limit, ctx) async {
        urls.add(uri);
        if (stall) {
          started.complete();
          await release.future;
        }
        if (!uri.path.startsWith('/static/')) {
          throw StateError('Unexpected URL');
        }
        return utf8.encode(remote[uri.path.substring('/static/'.length)]!);
      },
    );
    const address = 'https://EXAMPLE.org/static/catalog.yaml';
    final change = await manager.preview(SourceType.https, address);
    expect(urls.map((u) => u.toString()), [
      for (final k in files.keys) 'https://example.org/static/$k',
    ]);
    await manager.publish(change);
    final source = manager.source('north')!;
    remote['core/emulator.yaml'] = '$emulator\n';
    await expectLater(manager.refresh(source), throwsStateError);
    stall = true;
    final attempt = manager.refresh(source);
    await started.future;
    manager.queue.cancel(manager.queue.tasks.first);
    release.complete();
    await expectLater(attempt, throwsStateError);
    expect(manager.queue.tasks.first.status, TaskStatus.cancelled);
    expect(manager.source('north'), same(source));
    final reload = CatalogManager(
      manager.environment,
      download: (_, _, _) => throw const SocketException('offline'),
    );
    await reload.load();
    await expectLater(
      reload.refresh(reload.source('north')!),
      throwsStateError,
    );
    expect(reload.lookup(key)!.resource.branch, 'stable');
    for (final url in [
      'http://example.org/x',
      'https://user:secret@example.org/x',
      'https://example.org/x?token=secret',
    ]) {
      await expectLater(
        manager.preview(SourceType.https, url),
        throwsFormatException,
      );
    }
    expect(
      manager.queue.tasks.map(manager.queue.log).join(),
      isNot(contains('secret')),
    );
  });

  test(
    'one corrupted cache is isolated and can be repaired by refreshing',
    () async {
      await manager.publish(await preview());
      final source = manager.source('north')!;
      File(paths.inside('cache/catalog/${source.digest}.json'))
          .writeAsStringSync('{');
      await manager.load();
      expect(manager.source('north')!.warning, isNotNull);
      expect(manager.lookup(key), isNull);
      expect(manager.lookup('arcane/emulators/azerothcore-wotlk'), isNotNull);
      await manager.publish(await preview());
      await manager.load();
      expect(manager.lookup(key), isNotNull);
    },
  );

  test('Git reads committed blobs only, supports a pinned ref and rejects symlinks', () async {
    String git(List<String> args) {
      final cmd = Process.runSync('git', [
        '-c',
        'user.name=Arcane',
        '-c',
        'user.email=test@example.invalid',
        '-c',
        'commit.gpgSign=false',
        ...args,
      ], workingDirectory: dir.path);
      expect(cmd.exitCode, 0, reason: '${cmd.stderr}');
      return cmd.stdout.toString().trim();
    }

    git(['init', '-b', 'main']);
    git(['add', '.']);
    git(['commit', '-m', 'v1']);
    final commit = git(['rev-parse', 'HEAD']);
    write('core/emulator.yaml', 'broken');
    final branch = await manager.preview(SourceType.git, dir.path, ref: 'main');
    expect(branch.next.revision, commit);
    await manager.publish(branch);
    final blob = git(['rev-parse', 'HEAD:core/emulator.yaml']);
    git([
      'update-index',
      '--add',
      '--cacheinfo',
      '120000,$blob,core/emulator.yaml',
    ]);
    git(['commit', '-m', 'symlink']);
    await expectLater(
      manager.refresh(manager.source('north')!),
      throwsStateError,
    );
    final pinned = await manager.preview(SourceType.git, dir.path, ref: commit);
    expect(pinned.next.revision, commit);
    await manager.publish(pinned);
    await manager.load();
    expect(manager.source('north')!.ref, commit);
    expect(
      File(p.join(dir.path, 'core/emulator.yaml')).readAsStringSync(),
      'broken',
    );
    expect(
      Directory(paths.inside('cache/catalog/staging')).listSync(),
      isEmpty,
    );
  }, skip: !Platform.isWindows);

  test('manifest rejects command fields, bad options, cycles, duplicates, oversized data and aliases', () async {
    for (final invalid in [
      {...files, 'core/build.yaml': '$build  EXTRA: test\n'},
      {...files, 'core/build.yaml': build.replaceAll('static', 'shared')},
      {...files, 'core/emulator.yaml': '${emulator}command: test\n'},
      {...files, 'core/emulator.yaml': '${emulator}build: {}\n'},
      {...files, 'core/emulator.yaml': '${emulator}dependencies: [absent]\n'},
      {...files, 'core/emulator.yaml': '${emulator}platforms: [windows-x64]\n'},
      {
        ...files,
        'core/emulator.yaml': emulator
            .replaceFirst('north/', 'user:pass@host/')
            .replaceFirst('github.com/', ''),
      },
      {
        ...files,
        'catalog.yaml': index + index.substring(index.indexOf('  - kind')),
      },
      {...files, 'catalog.yaml': 'a: &a [1]\nb: [*a, *a]\n'},
      {...files, 'catalog.yaml': 'a: ${'[' * 22}1${']' * 22}'},
      {...files, 'catalog.yaml': 'x' * 524289},
    ]) {
      await expectLater(parse(invalid), throwsFormatException);
    }
    final deps = {
      'catalog.yaml': '''schema_version: 1
id: north
name: North
resources:
  - {kind: dependencies, id: git, path: git.yaml}
  - {kind: dependencies, id: cmake, path: cmake.yaml}
''',
      'git.yaml': jsonEncode({
        ...CatalogData.dependencyFields(Component.git.definition),
        'dependencies': ['cmake'],
      }),
      'cmake.yaml': jsonEncode({
        ...CatalogData.dependencyFields(Component.cmake.definition),
        'dependencies': ['git'],
      }),
    };
    await expectLater(
      parse(deps),
      throwsA(predicate((e) => '$e'.contains('Circular'))),
    );
  });

  test('all bundled package definitions round-trip and require separate authorization', () async {
    for (final c in Component.values) {
      final raw = CatalogData.dependencyFields(c.definition);
      Future<CatalogSnapshot> check(Fields data) => parse({
        'catalog.yaml': index
            .replaceAll('emulators', 'dependencies')
            .replaceFirst('azerothcore-wotlk', c.name),
        'core/emulator.yaml': jsonEncode(data),
      });
      final snapshot = await check(raw);
      expect(
        snapshot.data.resources.values.single.dependency!.location,
        c.definition.location,
      );
      for (final patch in [
        {'architecture': 'x86'},
        {'sha256': 'x'},
        {'type': 'shell'},
        {'folder': '../'},
      ]) {
        await expectLater(check({...raw, ...patch}), throwsFormatException);
      }
    }
    final t = manager.install(manager.lookup('arcane/dependencies/git')!);
    expect(t.status, TaskStatus.waitingForUser);
    manager.queue.cancel(t);
    expect(t.status, TaskStatus.cancelled);
    expect(Directory(paths.inside('cache/downloads')).existsSync(), isFalse);
    expect(
      () => manager.install(manager.lookup('arcane/dependencies/msvc')!),
      throwsStateError,
    );
  });

  test('module, tool, config and locale data remain descriptive', () async {
    final snapshot = await parse({
      'catalog.yaml': '''schema_version: 1
id: metadata
name: Metadata
resources:
  - {kind: modules, id: mod-test, path: module.yaml}
  - {kind: tools, id: tool, path: tool.yaml}
  - {kind: configs, id: worldserver, path: config.yaml}
  - {kind: locales, id: zh-cn, path: zh.yaml}
''',
      'module.yaml': '''schema_version: 1
id: mod-test
name: {en_US: Market, zh_CN: 市场}
repository: {url: https://github.com/User/Repo.git}
compatibility: {adapters: [azerothcore]}
installation: {type: source_module, rebuild: world}
configuration: [mod_test.conf]
database: {contains_sql: true}
''',
      'tool.yaml': '''schema_version: 1
id: tool
name: Database viewer
repository: {url: https://github.com/user/repo}
''',
      'config.yaml': '''schema_version: 1
id: worldserver
adapter: azerothcore
document: worldserver
fields:
  MaxPlayerLevel: {type: integer, basic: true, name: {zh_CN: 最高等级}}
  Updates.EnableDatabases: {type: bitmask, flags: {1: auth, 2: characters}}
''',
      'zh.yaml': '''schema_version: 1
id: zh-cn
locale: zh_CN
strings: {heading: 服务端}
''',
    });
    final items = snapshot.data.resources;
    expect(
      items['modules/mod-test']!.repositoryKey,
      items['tools/tool']!.repositoryKey,
    );
    expect(items['modules/mod-test']!.searchable, contains('市场'));
    expect(items['configs/worldserver']!.searchable, contains('最高等级'));
    expect(items['locales/zh-cn']!.searchable, contains('服务端'));
    expect(app.get<TaskQueue>().tasks, isEmpty);
  });

  test(
    'official topic groups merge by repository and carry no build instructions',
    () async {
      final row = {
        'id': 55,
        'name': 'Repo',
        'full_name': 'User/Repo',
        'html_url': 'https://github.com/User/Repo',
        'owner': {'login': 'User'},
        'default_branch': 'dev',
        'stargazers_count': 9,
        'description': null,
        'topics': ['frost'],
      };
      var payload = jsonEncode({
        'organizations': {
          'azerothcore': {
            'azerothcore-module': [row],
            'azerothcore-lua': [row],
          },
        },
      });
      manager = CatalogManager(
        manager.environment,
        download: (uri, limit, ctx) async {
          expect(uri.toString(), catalogueUrl);
          return utf8.encode(payload);
        },
      );
      await manager.publish(await manager.refresh(CatalogSource.official));
      final entry = manager.lookup('azerothcore/modules/github-55')!;
      expect(entry.matches('user frost lua'), isTrue);
      expect(entry.resource.repositoryKey, 'github.com/user/repo');
      expect(entry.resource.dependency, isNull);
      payload = '{}';
      await expectLater(manager.refresh(entry.source), throwsStateError);
      await manager.load();
      expect(manager.source('azerothcore')!.resources, hasLength(1));
    },
  );

  const sample = String.fromEnvironment('ARCANE_CATALOGUE_SAMPLE');
  if (const bool.fromEnvironment('ARCANE_LIVE_CATALOGUE')) {
    test('official HTTPS refresh stores a usable offline snapshot', () async {
      final result = await manager.refresh(CatalogSource.official);
      await manager.publish(result);
      await manager.load();
      final restored = manager.source('azerothcore')!;
      expect(restored.resources, isNotEmpty);
      expect(restored.digest, result.next.digest);
      expect(restored.resources.keys, result.next.resources.keys);
    }, timeout: const Timeout(Duration(minutes: 1)));
  }
  if (sample.isNotEmpty) {
    test('real AzerothCore Catalogue sample', () async {
      final result = await CatalogSnapshot.read(
        (_, _) => File(sample).readAsBytes(),
        official: true,
      );
      expect(result.data.resources, isNotEmpty);
      expect(
        result.data.resources.values.every((r) => r.repositoryKey != null),
        isTrue,
      );
    });
  }
}
