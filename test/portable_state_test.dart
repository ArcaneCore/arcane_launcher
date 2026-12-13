import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/di.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/main.dart';
import 'package:arcane_launcher/schema/application.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/schema/setting.dart';
import 'package:arcane_launcher/util/shared_preference_util.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/application_view_model.dart';
import 'package:arcane_launcher/view_model/migration_view_model.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:path/path.dart' as p;

class _Legacy extends SharedPreferenceUtil {
  int reads = 0;
  @override
  Future<SettingEntity?> legacyTheme() async {
    reads++;
    return SettingEntity(color: 0xff123456, darkMode: true);
  }
}

void main() {
  late Directory temp;
  late String root;
  late PortablePaths paths;
  late _Legacy legacy;
  final get = GetIt.instance;
  File put(String path, String text) {
    final file = File(p.normalize(p.join(root, path)));
    file.parent.createSync(recursive: true);
    return file..writeAsStringSync(text);
  }

  Future<void> boot() async {
    await get.reset();
    paths = PortablePaths(root);
    Di.instance.ensureInitialized(paths: paths, preferences: legacy);
    await loadPortableState();
  }

  setUp(() async {
    temp = Directory.systemTemp.createTempSync('Arcane P1 ');
    root = (Directory(p.join(temp.path, '便携 目录'))..createSync()).path;
    legacy = _Legacy();
    await boot();
  });
  tearDown(() async {
    await get.reset();
    temp.deleteSync(recursive: true);
  });

  test('legacy theme is read without initializing preferences or blocking later YAML import', () async {
    final prefs = SharedPreferenceUtil(
      roamingDirectory: paths.inside('roaming'),
    );
    expect(await prefs.legacyTheme(), isNull);
    expect(Directory(paths.inside('roaming')).existsSync(), isFalse);
    final old = put(
      'roaming/com.example/arcane_launcher/shared_preferences.json',
      '{"flutter.color":42,"flutter.dark_mode":true}',
    );
    final before = old.readAsBytesSync();
    expect((await prefs.legacyTheme())!.color, 42);
    expect((await prefs.legacyTheme())!.darkMode, isTrue);
    expect(old.readAsBytesSync(), before);
    final vm = get<MigrationViewModel>();
    await vm.confirm((await vm.preview(root))!);
    put('old/servers.yaml', '- id: 1\n  name: A\n  active: true\n');
    final later = (await vm.preview(paths.inside('old')))!;
    expect(later.theme, isNull);
    await vm.confirm(later);
    expect(vm.servers.activeServer.name, 'A');
    expect(legacy.reads, 1);
  });

  test(
    'a missing external shortcut can be rebound into the portable tree',
    () async {
      final apps = get<ApplicationViewModel>();
      final old = ApplicationEntity(
        name: 'Editor',
        path: p.join(temp.path, 'external.exe'),
      );
      await apps.store(old);
      final file = File(paths.inside(YamlStore.applications));
      expect(file.readAsStringSync(), contains('external'));
      await expectLater(apps.start(0), throwsStateError);
      final local = put('tools/local editor.exe', '');
      await apps.store(
        ApplicationEntity(id: old.id, name: 'Editor', path: local.path),
      );
      await boot();
      expect(get<ApplicationViewModel>().applications.single.path, local.path);
      expect(file.readAsStringSync(), contains('tools/local editor.exe'));
      expect(file.readAsStringSync(), isNot(contains('external')));
      expect(File('${file.path}.bak').readAsStringSync(), contains('external'));
    },
  );

  test(
    'executable base, relative boundaries, external drives and links',
    () async {
      expect(PortablePaths().root, p.dirname(Platform.resolvedExecutable));
      expect(paths.encode(p.join(root, '中文', 'my file')), '中文/my file');
      expect(paths.decode('中文/my file'), p.join(root, '中文', 'my file'));
      for (final bad in [
        '../outside',
        r'..\escape',
        'a/../b',
        'a//b',
        'D:relative',
        'C:/x',
        r'\\host\test',
        '/x',
      ]) {
        expect(() => paths.decode(bad), throwsFormatException, reason: bad);
      }
      if (Platform.isWindows) {
        final other = root.startsWith('Z:') ? r'D:\tool.exe' : r'Z:\tool.exe';
        final ref = paths.encode(other);
        expect(ref, {
          'location': 'external',
          'path': other.replaceAll(r'\', '/'),
        });
        expect(paths.decode(ref), other);
        expect(
          PortablePaths(r'E:\Games\Arcane').decode('instances/中文 A'),
          r'E:\Games\Arcane\instances\中文 A',
        );
      }
      final elsewhere = Directory(p.join(temp.path, 'outside'))..createSync();
      Link(p.join(root, 'config')).createSync(elsewhere.path);
      await expectLater(
        get<YamlStore>().commit({
          YamlStore.settings: {'schema_version': 1},
        }),
        throwsA(isA<FileSystemException>()),
      );
      expect(elsewhere.listSync(), isEmpty);
    },
  );

  test('A · preview/cancel, confirm once, move without old directory, rebind external client', () async {
    final client = put('../old client/Wow.exe', '');
    final world = put('instances/主 服/core/worldserver.exe', '');
    put('instances/主 服/core/authserver.exe', '');
    put('tools/编辑 器.exe', '');
    final original = jsonEncode([
      {
        'id': 7,
        'name': '主服',
        'active': 1,
        'version': '3.3.5',
        'local': true,
        'realm_list': 'example.test',
        'client_path': client.path,
        'world_server_path': world.path,
        'auth_server_path': 'instances/主 服/core/authserver.exe',
        'world_server_log': 'instances/主 服/other/custom.log',
      },
      {
        'id': 7,
        'name': '测试',
        'local': true,
        'world_server_path': 'instances/B/bin/worldserver.exe',
      },
      {'id': 9, 'name': 'Duplicate', 'world_server_path': world.path},
      {
        'id': 10,
        'name': 'Client only',
        'local': false,
        'client_path': client.path,
        'realm_list': 'another.test',
      },
    ]);
    final yaml = put('servers.yaml', original);
    final oldApps = put(
      'applications.yaml',
      '- id: 3\n  name: 工具\n  path: "tools/编辑 器.exe"\n  description: "test"\n',
    );
    final appBytes = oldApps.readAsBytesSync();
    final migration = get<MigrationViewModel>();
    final preview = (await migration.preview(root))!;
    expect(preview.servers, hasLength(3));
    expect(preview.warnings, hasLength(2));
    expect(preview.activeId, 'legacy-7');
    expect(get<ServerViewModel>().servers, isEmpty);
    expect(Directory(p.join(root, 'config')).existsSync(), isFalse);
    expect(Directory(p.join(root, 'storage')).existsSync(), isFalse);

    await migration.confirm(preview);
    final server = get<ServerViewModel>().activeServer;
    expect(server.name, '主服');
    expect(server.worldServerPath, world.path);
    expect(server.version, '3.3.5');
    expect(server.realmList, 'example.test');
    final profile = File(paths.inside(YamlStore.profile(server.id!)))
        .readAsStringSync();
    expect(profile, contains('core/worldserver.exe'));
    expect(profile, contains('external'));
    expect(profile, isNot(contains(root)));
    expect(
      File(paths.inside(YamlStore.index)).readAsStringSync(),
      contains('instances/主 服'),
    );
    expect(yaml.readAsStringSync(), original);
    expect(oldApps.readAsBytesSync(), appBytes);
    expect(await migration.preview(root), isNull);
    await migration.confirm(preview);
    expect(legacy.reads, 1);

    await get<SettingViewModel>().updateColor(0xff445566);
    final initialCwd = Directory.current;
    final oldRoot = root;
    // Use the checkout volume as destination (D: on the Windows test host)
    // and the system temp volume as source (C:). The original goes offline.
    final build = Directory(p.absolute('build'))..createSync(recursive: true);
    final copy = build.createTempSync('Moved 新位置 ');
    addTearDown(() {
      if (p.equals(copy.parent.path, build.path) &&
          p.basename(copy.path).startsWith('Moved 新位置 ')) {
        copy.deleteSync(recursive: true);
      }
    });
    for (final file in Directory(
      oldRoot,
    ).listSync(recursive: true).whereType<File>()) {
      final dest = File(
        p.join(copy.path, p.relative(file.path, from: oldRoot)),
      );
      dest.parent.createSync(recursive: true);
      file.copySync(dest.path);
    }
    Directory(oldRoot).renameSync(p.join(temp.path, 'offline'));
    root = copy.path;
    expect(Directory(oldRoot).existsSync(), isFalse);
    client.renameSync(p.join(temp.path, 'new client.exe'));
    try {
      Directory.current = temp;
      await boot();
      final vm = get<ServerViewModel>();
      expect(vm.servers, hasLength(3));
      expect(vm.activeServer.id, server.id);
      expect(
        vm.activeServer.worldServerPath,
        paths.inside('instances/主 服/core/worldserver.exe'),
      );
      expect(
        vm.activeServer.worldServerLog,
        paths.inside('instances/主 服/other/custom.log'),
      );
      expect(vm.activeServer.clientPath, p.normalize(client.path));
      expect(vm.servers.last.local, isFalse);
      expect(get<SettingViewModel>().setting.darkMode, isTrue);
      expect(get<SettingViewModel>().setting.color, 0xff445566);
      expect(
        get<ApplicationViewModel>().applications.single.path,
        paths.inside('tools/编辑 器.exe'),
      );
      expect(await get<MigrationViewModel>().preview(root), isNull);
      expect(legacy.reads, 1);
      final rebound = p.join(temp.path, 'new client.exe');
      await vm.store(
        vm.activeServer.copyWith(clientPath: rebound, name: 'Renamed'),
      );
      expect(vm.activeServer.id, server.id);
      await vm.activate(vm.servers[1]);
      await boot();
      final restored = get<ServerViewModel>();
      expect(restored.activeServer.name, '测试');
      expect(restored.servers.first.clientPath, rebound);
      expect(File(paths.inside('servers.yaml')).readAsStringSync(), original);
      expect(File(p.join(temp.path, 'servers.yaml')).existsSync(), isFalse);
    } finally {
      Directory.current = initialCwd;
    }
  });

  test('empty legacy files, no default, malformed input and explicit original folder', () async {
    put('old/servers.yaml', ' ');
    put('old/applications.yaml', '');
    final vm = get<MigrationViewModel>();
    final old = paths.inside('old');
    expect((await vm.preview(old))!.servers, isEmpty);
    put('old/servers.yaml', 'wrong: shape');
    await expectLater(vm.preview(old), throwsFormatException);
    put(
      'old/servers.yaml',
      '- id: 1\n  name: A\n  client_path: "client/Wow.exe"',
    );
    final plan = (await vm.preview(old))!;
    expect(plan.servers.single.clientPath, paths.inside('old/client/Wow.exe'));
    await expectLater(vm.confirm(plan), throwsStateError);
    plan.activeId = plan.servers.single.id;
    await vm.confirm(plan);
    expect(get<ServerViewModel>().activeServer.name, 'A');
  });

  test('duplicate root rejected, stable ID on relocation and unregister only changes index', () async {
    final vm = get<ServerViewModel>();
    final folder = Directory(paths.inside('first'))..createSync();
    await vm.store(ServerEntity(name: 'A', root: folder.path));
    final id = vm.activeServer.id!;
    await expectLater(
      vm.store(ServerEntity(name: 'B', root: p.join(folder.path, '.'))),
      throwsStateError,
    );
    await expectLater(
      vm.store(vm.activeServer.copyWith(mode: InstanceMode.source)),
      throwsStateError,
    );
    expect(vm.servers, hasLength(1));
    final relocated = folder.renameSync(paths.inside('second'));
    await vm.store(vm.activeServer.copyWith(root: relocated.path));
    expect(vm.activeServer.id, id);
    await vm.destroy(vm.activeServer);
    expect(vm.servers, isEmpty);
    expect(relocated.existsSync(), isTrue);
    expect(get<YamlStore>().exists(YamlStore.profile(id)), isTrue);
    await boot();
    expect(get<ServerViewModel>().servers, isEmpty);
  });

  test('read-only sessions can select and relocate without changing any saved profile', () async {
    final servers = get<ServerViewModel>();
    await servers.store(ServerEntity(name: 'A', root: paths.inside('A')));
    await servers.store(ServerEntity(name: 'B', root: paths.inside('B')));
    final store = get<YamlStore>();
    store.readOnlyReason = 'Read only test';
    store.sessionOnly = true;
    await servers.activate(servers.servers.last);
    await servers.store(
      servers.activeServer.copyWith(root: paths.inside('Moved B')),
    );
    expect(servers.activeServer.root, paths.inside('Moved B'));
    await expectLater(servers.destroy(servers.activeServer), throwsStateError);
    await boot();
    expect(get<ServerViewModel>().activeServer.name, 'A');
    expect(get<ServerViewModel>().servers.last.root, paths.inside('B'));
  });

  test(
    'future version remains read-only while other records stay viewable',
    () async {
      put(YamlStore.settings, 'schema_version: 1\ndark_mode: true\n');
      final file = put(YamlStore.index, 'schema_version: 100\ninstances: []');
      await boot();
      expect(get<YamlStore>().readOnlyReason, contains('instances.yaml'));
      expect(get<SettingViewModel>().setting.darkMode, isTrue);
      await expectLater(
        get<ServerViewModel>().store(ServerEntity(name: 'New')),
        throwsStateError,
      );
      expect(get<ServerViewModel>().servers, isEmpty);
      expect(file.readAsStringSync(), contains('100'));
    },
  );

  test('failed migration rolls back, and a retry can safely commit', () async {
    put('servers.yaml', '- id: 1\n  name: Test\n  active: true\n');
    final vm = get<MigrationViewModel>();
    final plan = (await vm.preview(root))!;
    final obstruction = put('storage', 'regular file');
    await expectLater(vm.confirm(plan), throwsA(isA<FileSystemException>()));
    for (final path in [
      YamlStore.settings,
      YamlStore.applications,
      YamlStore.index,
      'config/pending.json',
    ]) {
      expect(vm.store.exists(path), isFalse);
    }
    expect(vm.servers.servers, isEmpty);
    obstruction.renameSync(paths.inside('obstruction'));
    await vm.confirm(plan);
    expect(vm.servers.activeServer.name, 'Test');
  });

  test(
    'interrupted save restores old index and protects against stale writers',
    () async {
      const old = 'schema_version: 1\ninstances: []\n';
      const updated = 'schema_version: 1\ninstances: []\nactive_id: sample\n';
      final file = put(YamlStore.index, updated);
      put(
        'config/pending.json',
        jsonEncode({
          'schema_version': 1,
          'changes': {
            YamlStore.index: {'before': old, 'after': updated},
          },
        }),
      );
      await boot();
      expect(file.readAsStringSync(), old);
      expect(get<YamlStore>().exists('config/pending.json'), isFalse);
      file.writeAsStringSync(updated);
      await expectLater(get<InstanceRepository>().save([]), throwsStateError);
      expect(file.readAsStringSync(), updated);
    },
  );
}
