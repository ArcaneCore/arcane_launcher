import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/server_discovery.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late String root;
  late ServerViewModel vm;
  final discovery = ServerDiscovery();

  String path(String relative) => p.normalize(p.join(root, relative));
  void create(String relative, [String text = '']) {
    final file = File(path(relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(text);
  }

  Map<String, List<int>> snapshot() => {
    for (final entry in Directory(
      root,
    ).listSync(recursive: true).whereType<File>())
      entry.path: entry.readAsBytesSync(),
  };

  setUp(() {
    temp = Directory.systemTemp.createTempSync('Arcane B ');
    root = p.join(temp.path, '已有 安装');
    final store = YamlStore(PortablePaths(p.join(temp.path, 'launcher')));
    vm = ServerViewModel(InstanceRepository(store));
  });
  tearDown(() => temp.deleteSync(recursive: true));

  test('B · read-only inspection and selection, nested MySQL, source evidence and local profile', () async {
    for (final folder in [
      'build/bin',
      'backups/yesterday',
      'cache',
      'staging',
      '.arcane/workspace',
      'instances/B',
      'sibling',
      'another/core',
      'other/bin',
      'core',
    ]) {
      create('$folder/worldserver.exe');
      create('$folder/authserver.exe');
    }
    create('another/.arcane/instance.yaml');
    create(
      'core/configs/worldserver.conf',
      'LogsDir = ""\nAppender.Server = 2,2,0,Server.log,w\nWorldServerPort = 8086',
    );
    create(
      'core/configs/authserver.conf',
      'LogsDir = ""\nAppender.Auth = 2,2,0,Auth.log,a\nRealmServerPort = 3725',
    );
    create('other/bin/worldserver.conf', 'LogFile = "Alternate.log"');
    create('database/mysql-8.4.4/bin/mysqld.exe');
    create('database/mysql-8.4.4/data/marker');
    create('database/my.ini', '[mysqld]\nport=3307\n[client]\nport=9999');
    create('code/.git/HEAD', 'ref: refs/heads/dev');
    create(
      'code/.git/config',
      '[remote "origin"]\n url = https://secret@example.test/owner/fork.git?token=hidden',
    );
    create('code/CMakeLists.txt');
    create('code/modules/mod-one/.git/HEAD');
    create('code/modules/mod-two/CMakeLists.txt');
    create('code/modules/mod-three/CMakeLists.txt');
    create('build/CMakeCache.txt');
    create('client/Wow.exe');
    create('setup.ps1', 'must not run');
    final before = snapshot();
    final report = await discovery.discover(
      serverDir: root,
      clientDir: '',
      otherRoots: [path('sibling')],
    );
    final s = report.server;
    expect(s.mode, InstanceMode.source);
    expect(s.adapter, 'azerothcore');
    expect(s.sourcePolicy, 'developer');
    expect(s.version, isEmpty);
    expect(s.buildPath, path('build'));
    expect(report.source.origin, 'example.test/owner/fork.git');
    expect(report.source.branch, 'dev');
    expect(report.source.modules, {
      'mod-one': 'Git',
      'mod-two': 'local',
      'mod-three': 'local',
    });
    expect(report.candidates['world_server_path'], [
      path('core/worldserver.exe'),
      path('other/bin/worldserver.exe'),
    ]);
    expect(s.worldServerConfig, path('core/configs/worldserver.conf'));
    expect(s.worldServerLog, path('core/Server.log'));
    expect(s.authServerLog, path('core/Auth.log'));
    expect(s.clientPath, path('client/Wow.exe'));
    expect(s.mysqlData, path('database/mysql-8.4.4/data'));
    expect(s.mysqldPath, path('database/mysql-8.4.4/bin/mysqld.exe'));
    expect([s.mysqlPort, s.authPort, s.worldPort], [3307, 3725, 8086]);
    expect(snapshot(), before);
    expect(vm.servers, isEmpty);
    expect(Directory(vm.repository.paths.root).existsSync(), isFalse);
    final alt = await discovery.discover(
      serverDir: root,
      clientDir: '',
      selected: {'world_server_path': path('other/bin/worldserver.exe')},
    );
    expect(alt.server.worldServerLog, path('other/bin/Alternate.log'));
    await vm.store(s);
    await vm.fetch();
    expect(vm.activeServer.mysqlData, s.mysqlData);
    expect(vm.activeServer.worldServerLog, s.worldServerLog);
    expect(vm.activeServer.mode, InstanceMode.source);
    await expectLater(vm.store(s), throwsStateError);
    expect(vm.servers, hasLength(1));
    expect(snapshot(), before);
  });

  test('embedded mapping wins, runtime-only import stays prebuilt and template is flagged', () async {
    create('core/worldserver.exe');
    create('core/configs/worldserver.conf.dist', 'LogFile = "Server.log"');
    create('custom/worldserver.exe');
    create(
      '.arcane/instance.yaml',
      'schema_version: 1\nid: imported\nname: Existing\nmode: prebuilt\nadapter: azerothcore\n'
          'services:\n  world:\n    executable: "custom/worldserver.exe"\n    log: "override.log"\n',
    );
    final before = snapshot();
    final mapped = await vm.repository.embedded(root);
    final report = await discovery.discover(
      serverDir: root,
      clientDir: '',
      mapped: mapped,
    );
    expect(report.server.mode, InstanceMode.prebuilt);
    expect(report.server.worldServerPath, path('custom/worldserver.exe'));
    expect(report.server.worldServerLog, path('override.log'));
    expect(report.warnings.any((s) => s.contains('Template only')), isTrue);
    await vm.store(report.server, register: true);
    await vm.fetch();
    expect(vm.activeServer.id, 'imported');
    final profile = File(
      vm.repository.paths.inside(YamlStore.profile('imported')),
    );
    final saved = profile.readAsBytesSync();
    await vm.destroy(vm.activeServer);
    await vm.store(report.server.copyWith(name: 'Reimport'), register: true);
    expect(vm.activeServer.id, isNot('imported'));
    expect(profile.readAsBytesSync(), saved);
    expect(snapshot(), before);
    expect(Directory(path('build')).existsSync(), isFalse);
    expect(Directory(path('code')).existsSync(), isFalse);
  });
}
