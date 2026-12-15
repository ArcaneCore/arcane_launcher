import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/dependency_installer.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/environment/package_cache.dart';
import 'package:arcane_launcher/feature/installation/checkout.dart';
import 'package:arcane_launcher/feature/installation/configuration.dart';
import 'package:arcane_launcher/feature/installation/database.dart';
import 'package:arcane_launcher/feature/installation/destination.dart';
import 'package:arcane_launcher/feature/installation/extraction.dart';
import 'package:arcane_launcher/feature/installation/installation_manager.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'build_test.dart' show project;
import 'support/fake_services.dart';

class _Tools extends WindowsToolchain {
  _Tools(super.paths);
  @override
  Future<ToolResult> find(
    Component component,
    TaskContext context, {
    String instance = '',
    String mysql = '',
    String selected = '',
  }) async {
    if ([Component.git, Component.cmake, Component.msvc].contains(component)) {
      return super.find(component, context);
    }
    return ToolResult(paths.inside('deps'), 'fixture');
  }
}

class _Database extends InitialDatabase {
  _Database(super.server);
  int starts = 0;
  bool fail = true;
  @override
  Future<void> create(
    TaskContext ctx, {
    void Function(String)? beforePublish,
  }) async {
    if (++starts != 1) throw StateError('Unexpected reinitialization');
    for (final name in [
      'admin.cnf',
      'service.cnf',
      'data/ibdata1',
      'data/mysql.ibd',
      'data/auto.cnf',
    ]) {
      File(root.inside('database/$name'))
        ..createSync(recursive: true)
        ..writeAsStringSync('fixture');
    }
    File(server.mysqlConfig)
        .writeAsStringSync('[mysqld]\nport=${server.mysqlPort}');
    for (final schema in schemas) {
      Directory(root.inside('database/data/$schema')).createSync();
    }
    beforePublish?.call(
      InitialDatabase.identity(PortablePaths(root.inside('database'))),
    );
  }

  @override
  String get servicePassword => 'unique-private-credential';
  @override
  Future<void> verify(TaskContext ctx, {bool realm = false}) async {
    if (realm && fail) throw StateError('fixture realm offline');
  }
}

List<int> zip(List<String> paths) {
  final archive = Archive();
  for (final name in paths) {
    archive.addFile(ArchiveFile.string(name, 'fake'));
  }
  return ZipEncoder().encode(archive);
}

void main() {
  late Directory temp;
  late PortablePaths paths;
  late TaskQueue queue;
  late ServiceManager services;
  late FakeServices platform;
  late EnvironmentManager env;
  late InstallationManager manager;
  late Setup plan;
  late _Database db;
  final tools = <String>[];
  String write(String name, [String content = 'ok']) {
    final f = File(paths.inside(name))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    return f.path;
  }

  Future<void> extract(
    TaskContext ctx,
    String exe,
    List<String> args,
    String cwd,
  ) async {
    final out = PortablePaths(cwd);
    final name = p.basenameWithoutExtension(exe);
    tools.add(name);
    void output(String path) {
      File(out.inside(path))
        ..createSync(recursive: true)
        ..writeAsStringSync('new');
    }

    switch (name) {
      case 'map_extractor':
        expect(args[1], paths.inside('client'));
        for (final set in DataSet.values.where(
          (s) => s.mask & int.parse(args.last) != 0,
        )) {
          output(
            '${set.folder}/${set == DataSet.dbc ? "Map.dbc" : "1${set.requiredFiles.first}"}',
          );
        }
      case 'vmap4_extractor':
        output('Buildings/test');
      case 'vmap4_assembler':
        output('vmaps/1.vmtree');
        output('vmaps/1.vmtile');
      case 'mmaps_generator':
        expect(
          File(out.inside('mmaps-config.yaml')).readAsStringSync(),
          contains('dataDir: "./"'),
        );
        expect(Directory(out.inside('maps')).existsSync(), isTrue);
        output('mmaps/1.mmap');
        output('mmaps/1.mmtile');
    }
  }

  InstallationManager create() =>
      InstallationManager(env, services, runner: extract, database: (_) => db);
  setUp(() {
    tools.clear();
    temp = Directory.systemTemp.createTempSync('P6 ');
    paths = PortablePaths(temp.path);
    queue = TaskQueue(paths);
    platform = FakeServices()..autoReady = true;
    services = ServiceManager(
      paths,
      platform,
      interval: const Duration(milliseconds: 5),
    );
    final store = YamlStore(paths);
    env = EnvironmentManager(
      store,
      ServerViewModel(InstanceRepository(store)),
      queue,
      DependencyInstaller(PackageCache(paths), _Tools(paths)),
    );
    plan = Setup.create(
      name: 'Frost',
      root: paths.inside('fresh'),
      source: const InstallSource(InstallSource.official, 'master'),
    );
    db = _Database(plan.server);
    manager = create();
  });
  tearDown(() async {
    await queue.dispose();
    services.dispose();
    platform.dispose();
    await temp.delete(recursive: true);
  });
  Future<void> success(TaskRecord job) async {
    await queue.wait(job);
    expect(job.status, TaskStatus.succeeded, reason: queue.log(job));
  }

  test('rejects malformed repositories, duplicated and occupied ports and nonempty destinations before checkout', () {
    for (final url in [
      '--helper',
      'http://test.invalid/core',
      'https://a:b@test.invalid/repo',
      'https://example.org/?token=secret',
    ]) {
      expect(
        () => InstallSource(url, 'master').validate(),
        throwsFormatException,
      );
    }
    expect(
      () => const InstallSource(InstallSource.official, '--test').validate(),
      throwsFormatException,
    );
    plan.server.worldPort = 3306;
    expect(() => manager.preflight(plan), throwsStateError);
    plan.server.worldPort = 8085;
    platform.ports[8085] = {5000};
    expect(() => manager.preflight(plan), throwsStateError);
    expect(platform.stops, isEmpty);
    expect(Directory(plan.server.root).existsSync(), isFalse);
    platform.ports.clear();
    write('fresh/database/data/ibdata1', 'untouched');
    expect(() => manager.preflight(plan), throwsStateError);
    expect(
      File(paths.inside('fresh/database/data/ibdata1')).readAsStringSync(),
      'untouched',
    );
  });

  test('archive rejects Windows aliases, metadata, prefix and case collisions before output', () async {
    final file = File(paths.inside('bundle.zip'));
    for (final items in [
      ['a', 'a/b'],
      ['A/File', 'a/file'],
      ['../out'],
      ['x/.arcane/instance.yaml'],
      ['CON.txt'],
      ['ok', 'x:ads'],
    ]) {
      file.writeAsBytesSync(zip(items));
      await expectLater(
        LocalPackage.review(file.path, plan.server.root),
        throwsFormatException,
      );
    }
    expect(Directory(plan.server.root).existsSync(), isFalse);
  });

  test('ZIP receipt pins bytes, rechecks the empty destination and never executes a script', () async {
    final file = File(paths.inside('bundle.zip'))
      ..writeAsBytesSync(zip(['core/worldserver.exe', 'setup.ps1']));
    final pkg = await LocalPackage.review(file.path, plan.server.root);
    file.writeAsBytesSync(zip(['other']));
    final changed = manager.unpack(pkg);
    await queue.wait(changed);
    expect(changed.status, TaskStatus.failed);
    expect(Directory(plan.server.root).existsSync(), isFalse);
    file.writeAsBytesSync(zip(['core/worldserver.exe', 'setup.ps1']));
    final next = await LocalPackage.review(file.path, plan.server.root);
    final blocker = File(write('fresh/other'));
    final occupied = manager.unpack(next);
    await queue.wait(occupied);
    expect(occupied.status, TaskStatus.failed);
    expect(blocker.readAsStringSync(), 'ok');
    blocker.deleteSync();
    await success(manager.unpack(next));
    expect(file.existsSync(), isTrue);
    expect(File(paths.inside('fresh/setup.ps1')).readAsStringSync(), 'fake');
    expect(platform.children, isEmpty);
    expect(env.servers.servers, isEmpty);
  });

  test('configuration retains original bytes and rejects duplicate keys or external changes', () {
    const raw =
        '\uFEFF# original\r\nBindIP  = "0.0.0.0" # local\nUnknown.X=1\r';
    final values = {'BindIP': '"127.0.0.1"'};
    expect(
      configure(utf8.encode(raw), values),
      raw.replaceFirst('0.0.0.0', '127.0.0.1'),
    );
    expect(
      () => configure(utf8.encode('${raw}BindIP = "2"'), values),
      throwsStateError,
    );
    write('local.conf', 'mine');
    expect(
      () => writeMissing(paths, {
        'new.conf': [1],
        'local.conf': [2],
      }, resume: true),
      throwsStateError,
    );
    expect(File(paths.inside('new.conf')).existsSync(), isFalse);
    expect(File(paths.inside('local.conf')).readAsStringSync(), 'mine');
  });

  test('bad ZIP CRC cannot publish a partial server', () async {
    final bytes = zip(['core/authserver.exe', 'core/worldserver.exe']);
    for (int i = 0; i < bytes.length - 16; i++) {
      if (bytes[i] == 80 &&
          bytes[i + 1] == 75 &&
          bytes[i + 2] == 1 &&
          bytes[i + 3] == 2) {
        bytes[i + 16] ^= 1;
        break;
      }
    }
    final archive = File(paths.inside('bad.zip'))..writeAsBytesSync(bytes);
    final review = await LocalPackage.review(archive.path, plan.server.root);
    final task = manager.unpack(review);
    await queue.wait(task);
    expect(task.error, contains('checksum'));
    expect(archive.readAsBytesSync(), bytes);
    expect(Directory(plan.server.root).existsSync(), isFalse);
    expect(
      temp.listSync().where(
        (e) => p.basename(e.path).startsWith('.arcane-zip-'),
      ),
      isEmpty,
    );
  });

  ServerEntity prepareData() {
    final s = plan.server;
    s.clientPath = write('client/Wow.exe');
    write('client/Data/source');
    write('fresh/core/worldserver.exe');
    write('fresh/core/configs/worldserver.conf', 'DataDir = "./data"');
    write('fresh/core/tools/map_extractor.exe');
    write('fresh/core/data/maps/1.map', 'original');
    write('fresh/core/data/dbc/Map.dbc', 'old');
    return s;
  }

  test('prebuilt standalone DBC replacement backs up only DBC and preserves maps and the client', () async {
    final s = prepareData()..mode = InstanceMode.prebuilt;
    final task = manager.extract(s, {DataSet.dbc});
    await success(task);
    expect(tools, ['map_extractor']);
    expect(
      File(paths.inside('fresh/backups/extract-${task.id}/dbc/Map.dbc'))
          .readAsStringSync(),
      'old',
    );
    expect(
      File(paths.inside('fresh/core/data/dbc/Map.dbc')).readAsStringSync(),
      'new',
    );
    expect(
      File(paths.inside('fresh/core/data/maps/1.map')).readAsStringSync(),
      'original',
    );
    expect(
      tree(paths.inside('client')).keys,
      unorderedEquals(['Data/source', 'Wow.exe']),
    );
  });

  test('busy World, missing dependencies, invalid output, cancellation and changed destination leave live data intact', () async {
    final s = prepareData();
    final path = File(paths.inside('fresh/core/data/dbc/Map.dbc'));
    platform.ports[8085] = {11};
    final busy = manager.extract(s, {DataSet.dbc});
    await queue.wait(busy);
    expect(busy.status, TaskStatus.failed);
    expect(tools, isEmpty);
    platform.ports.clear();
    final missing = manager.extract(s, {DataSet.mmaps});
    await queue.wait(missing);
    expect(missing.status, TaskStatus.failed);
    for (final mode in ['bad', 'cancel', 'port', 'edited']) {
      final installer = InstallationManager(
        env,
        services,
        runner: (ctx, exe, args, cwd) async {
          if (mode == 'bad') return;
          await extract(ctx, exe, args, cwd);
          if (mode == 'cancel') queue.cancel(ctx.task);
          if (mode == 'port') platform.ports[8085] = {123};
          if (mode == 'edited') path.writeAsStringSync('edited');
        },
      );
      final job = installer.extract(s, {DataSet.dbc});
      await queue.wait(job);
      expect(
        job.status,
        mode == 'cancel' ? TaskStatus.cancelled : TaskStatus.failed,
      );
      expect(path.readAsStringSync(), mode == 'edited' ? 'edited' : 'old');
      platform.ports.clear();
    }
  });

  test('crash after a data swap blocks ordinary startup until the verified backup is restored', () async {
    final s = prepareData();
    final root = instanceRoot(s);
    const id = '123456789abcdef123456789';
    final data = Directory(root.inside('core/data/dbc'));
    final backup = Directory(root.inside('backups/extract-$id/dbc'));
    backup.parent.createSync(recursive: true);
    data.renameSync(backup.path);
    write('fresh/core/data/dbc/Map.dbc', 'new');
    Directory(root.inside('.arcane/extract/$id')).createSync(recursive: true);
    saveJson(root, extractionJournal, {
      'id': id,
      'dest': 'core/data',
      'before': {'dbc': hashMap(tree(backup.path))},
      'after': {'dbc': hashMap(tree(data.path))},
    });
    await expectLater(
      services.start(s, only: ServiceKind.world),
      throwsStateError,
    );
    await success(manager.extract(s, {DataSet.dbc}, recover: true));
    expect(
      File(root.inside('core/data/dbc/Map.dbc')).readAsStringSync(),
      'old',
    );
    expect(readJson(root, extractionJournal), isNull);
  });

  test(
    'empty folder to source build with optional module, missing client, failed verification, restart and registration',
    () async {
      for (final name in libraries) {
        write('deps/${name == "libmysql.dll" ? "lib" : "bin"}/$name');
      }
      write('deps/bin/mysql.exe');
      write('deps/bin/mysqld.exe');
      const template = r'''# preserve
SourceDirectory = ""
MySQLExecutable = ""
LoginDatabaseInfo = ""
CharacterDatabaseInfo = ""
WorldDatabaseInfo = ""
Updates.EnableDatabases = 7
Updates.AutoSetup = 1
BindIP = "0.0.0.0"
DataDir = "."
WorldServerPort = 8085
RealmServerPort = 3724
RealmID = 1
''';
      final authTemplate = template.replaceAll(
        RegExp(r'^(World|Character)DatabaseInfo.*$', multiLine: true),
        '',
      );
      final cmake = project.replaceFirst('"Key = 1"', '[==[$template]==]');
      write(
        'repo/CMakeLists.txt',
        '$cmake\nfile(WRITE "\${out}/configs/authserver.conf.dist" [==[$authTemplate]==])',
      );
      write('repo/main.cpp', 'int main(){return 0;}');
      write('repo/.gitignore', 'modules/\n');
      write('repo/data/sql/test.sql', 'SELECT 1;');
      write('module/src/mod.cpp', '// ok');
      write('module/conf/test.conf.dist', 'Feature = 1');
      await success(env.start(EnvironmentManager.shared));
      for (final repo in ['repo', 'module']) {
        for (final args in [
          ['init', '-b', 'main'],
          ['add', '.'],
          ['commit', '-m', 'fixture'],
        ]) {
          final result = Process.runSync(
            env.result(EnvironmentManager.shared, Component.git)!.path,
            [
              '-c',
              'user.name=Test',
              '-c',
              'user.email=test@example.invalid',
              '-c',
              'commit.gpgSign=false',
              ...args,
            ],
            workingDirectory: paths.inside(repo),
          );
          expect(result.exitCode, 0, reason: result.stderr);
        }
      }
      plan = Setup.create(
        name: 'Local',
        root: paths.inside('fresh'),
        source: InstallSource(paths.inside('repo'), 'main'),
        modules: {'mod-test': InstallSource(paths.inside('module'), 'main')},
      );
      db = _Database(plan.server);
      plan.server.catalog = CatalogBinding(
        'test/emulators/core',
        plan.source.url,
        'main',
        'sample',
      );
      await success(manager.build(plan, previewOnly: true));
      final proof = manager.pending.single['checkout'];
      expect(proof['commit'], hasLength(40));
      expect(proof['modules']['mod-test']['commit'], hasLength(40));
      expect(manager.pending.single['build'], isNull);
      final mismatch = manager.build(plan, reviewed: 'stale');
      await queue.wait(mismatch);
      expect(mismatch.error, contains('Reviewed checkout'));
      await success(manager.build(plan, reviewed: taskDigest(proof)));
      final saved = Setup.read(manager.pending.single);
      expect(() => manager.review(saved), throwsStateError);
      expect(Directory(paths.inside('fresh/core')).existsSync(), isFalse);
      saved.server.clientPath = write('client/Wow.exe');
      write('client/Data/sample');
      final c = manager.review(saved);
      final first = manager.install(saved, c);
      await queue.wait(first);
      expect(first.error, contains('realm offline'), reason: queue.log(first));
      expect(env.servers.servers, isEmpty);
      expect(tools, [
        'map_extractor',
        'vmap4_extractor',
        'vmap4_assembler',
        'mmaps_generator',
      ]);
      expect(readJson(instanceRoot(saved.server), deploymentFile), isNull);
      expect(queue.log(first), isNot(contains(db.servicePassword)));
      // Simulate losing the last checkpoint after each directory rename.
      final receipt = Directory(paths.inside(InstallationManager.folder))
          .listSync()
          .single;
      final checkpoint = manager.pending.single
        ..remove('database')
        ..remove('runtime');
      saveJson(paths, relative(receipt.path, paths.root), checkpoint);
      await expectLater(
        services.start(saved.server, only: ServiceKind.world),
        throwsStateError,
      );
      final conf = File(saved.server.worldServerConfig);
      final baseline = conf.readAsStringSync();
      expect(baseline, contains('Updates.EnableDatabases = 6'));
      conf.writeAsStringSync('external');
      manager = create();
      final resumed = Setup.read(manager.pending.single);
      final changed = manager.install(resumed, manager.review(resumed));
      await queue.wait(changed);
      expect(changed.status, TaskStatus.failed);
      expect(conf.readAsStringSync(), 'external');
      conf.writeAsStringSync(baseline);
      db.fail = false;
      await success(manager.install(resumed, manager.review(resumed)));
      await manager.register(resumed);
      expect(db.starts, 1);
      expect(tools, hasLength(4));
      expect((await verifiedDeployment(resumed.server))!['manifest'], c.hash);
      expect(env.servers.activeServer.mode, InstanceMode.source);
      expect(env.servers.activeServer.catalog!.key, 'test/emulators/core');
      expect(services.busy(resumed.id), isFalse);
      expect(manager.pending, isEmpty);
    },
    skip:
        !Platform.isWindows ||
        !const bool.fromEnvironment('ARCANE_BUILD_SMOKE'),
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
