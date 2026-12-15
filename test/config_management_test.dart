import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/feature/catalog/catalog.dart';
import 'package:arcane_launcher/feature/catalog/catalog_manager.dart';
import 'package:arcane_launcher/feature/config/audit.dart';
import 'package:arcane_launcher/feature/config/fields.dart';
import 'package:arcane_launcher/feature/config/review.dart';
import 'package:arcane_launcher/feature/config/transaction.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/desktop.dart';

const sample =
    '\uFEFF Rate.XP.Kill  = 1  # keep me\r\n'
    'Quoted = "foo # x ; y"   ; inline\n'
    'Custom.Mode = choice\r\nDup = 1\nDup = 2\r\n'
    'LoginDatabaseInfo = "127.0.0.1;3306;user;hidden;auth"';

void main() {
  test('source round trip, duplicate positions and value-only edits', () {
    final doc = ConfigDocument.parseBytes(utf8.encode(sample));
    expect(utf8.encode(doc.source), utf8.encode(sample));
    expect(doc.duplicates, ['Dup']);
    expect(doc.byKey['Dup']!.map((e) => e.number), [4, 5]);
    expect(doc.unique('Quoted')!.displayValue, 'foo # x ; y');
    expect(doc.unique('Quoted')!.inlineComment, '; inline');
    doc.unique('Rate.XP.Kill')!.updateDisplayValue('2.5');
    expect(doc.source, sample.replaceFirst('1  #', '2.5  #'));
    validateEdits(doc, ConfigFields());
    doc.replaceSource('${doc.source}\nBad line\nBroken = "');
    expect(doc.problems.keys, [7, 8]);
    expect(doc.baseline, sample);
    expect(() => validateEdits(doc, ConfigFields()), throwsStateError);
    doc.replaceSource(sample.replaceFirst('Dup = 1', 'Dup = 3'));
    expect(() => validateEdits(doc, ConfigFields()), throwsStateError);
    doc.replaceSource(sample.replaceFirst('Dup = 1\n', ''));
    expect(doc.hasChanges, isTrue);
    validateEdits(doc, ConfigFields());
    doc.replaceSource(sample.replaceFirst('keep me', 'note'));
    expect(doc.changedCount, 1);
    doc.acceptChanges();
    expect(doc.changedCount, 0);
    expect(doc.baseline, doc.source);
    expect(
      () => ConfigDocument.parseBytes([255, 254, 0]),
      throwsFormatException,
    );
  });

  test('no secrets in diff, comments, diagnostics or search', () {
    for (final key in [
      'Account',
      'ApiToken',
      'remote.password',
      'LoginDatabaseInfo',
      'ConnectionString',
      'PrivateKey',
    ]) {
      final original = '# Description: hidden\n$key = "hidden"\n';
      final next = original.replaceAll('hidden', 'another');
      final text = compareConfigs(original, next).join();
      expect(text, contains('••••••'));
      expect(text, isNot(contains('hidden')));
      expect(text, isNot(contains('another')));
      final e = ConfigDocument.parse(original).entries.single;
      expect(safeComment(e), isEmpty);
      expect(ConfigFields()[key].matches(e, 'hidden'), isFalse);
    }
    expect(
      safeValue(
        ConfigDocument.parse('Custom = "host;3456;user;hidden;db"')
            .entries
            .single,
      ),
      '••••••',
    );
    expect(
      configProblems(ConfigDocument.parse('Bad hidden text')).join(),
      isNot(contains('hidden')),
    );
  });

  test(
    'catalog version, owner and conflict gates, constraints and translations',
    () {
      final s = ServerEntity(adapter: 'azerothcore', version: '3.3.5a');
      CatalogEntry meta({String? module, String version = '3.3.5a'}) =>
          CatalogEntry(
            const CatalogSource(
              id: 'sample',
              type: SourceType.local,
              address: 'catalog',
            ),
            CatalogResource(ResourceKind.configs, {
              'id': 'options',
              'adapter': 'azerothcore',
              'version': version,
              'document': module == null ? 'worldserver' : 'winter.conf',
              'module': module,
              'fields': {
                'Snow': {
                  'type': 'enum',
                  'values': ['low', 'high'],
                  'name': {'en_US': 'Snowfall', 'zh_CN': '降雪量'},
                },
              },
            }),
          );
      ConfigFields fields(List<CatalogEntry> sources) =>
          ConfigFields.forFile(s, 'worldserver', sources);
      final f = fields([meta()]);
      expect(f['Snow'].source, 'sample/configs/options');
      expect(f['Snow'].name('fr_FR'), 'Snowfall');
      expect(
        f['Snow'].matches(
          ConfigDocument.parse('Snow = low').entries.single,
          '降雪',
        ),
        isTrue,
      );
      expect(f['Snow'].validate('no'), isNotNull);
      expect(f['Snow'].validate('low'), isNull);
      expect(fields([meta(version: 'other')])['Snow'].type, isNull);
      expect(fields([meta(), meta()])['Snow'].type, isNull);
      final module = [meta(module: 'mod-winter')];
      expect(
        ConfigFields.forFile(
          s,
          'winter.conf',
          module,
          module: 'different',
        )['Snow'].type,
        isNull,
      );
      expect(
        ConfigFields.forFile(
          s,
          'winter.conf',
          module,
          module: 'mod-winter',
        )['Snow'].type,
        'enum',
      );
      expect(
        ConfigFields.forFile(s, 'winter.conf', module)['Snow'].type,
        isNull,
      );
      expect(f['Rate.XP.Kill'].validate('2.5'), isNull);
      expect(f['Rate.XP.Kill'].validate('NaN'), isNotNull);
      expect(f['WorldServerPort'].validate('65536'), isNotNull);
      expect(f['Updates.EnableDatabases'].validate('7'), isNull);
      expect(f['Updates.EnableDatabases'].validate('8'), isNotNull);
      expect(f['Updates.AutoSetup'].validate('3'), isNotNull);
      f.checkExisting(ConfigDocument.parse('Updates.AutoSetup = custom'));
      expect(f['Updates.AutoSetup'].type, isNull);
      expect(
        ConfigFields.forFile(ServerEntity(), 'worldserver', [])['RealmID'].type,
        isNull,
      );
    },
  );

  late DesktopFixture app;
  late ServerEntity a;
  late WorldServerViewModel vm;
  late PortablePaths root;
  late File world, auth;
  File write(String name, String content) => File(root.inside(name))
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  group('registered instance', () {
    setUp(() async {
      app = DesktopFixture();
      await app.register();
      a = app.servers.activeServer;
      vm = app.get<WorldServerViewModel>();
      root = PortablePaths(a.root);
      world = File(a.worldServerConfig);
      auth = File(a.authServerConfig);
    });
    tearDown(() => app.dispose());

    test(
      'a locked target stops preflight before any file is replaced',
      () async {
        write('worldserver.conf.dist', 'Fresh = 1');
        write('authserver.conf.dist', 'Other = 2');
        final audit = await vm.inspect(a);
        final old = world.readAsStringSync();
        final lock = auth.openSync();
        try {
          await expectLater(vm.synchronize(audit), throwsStateError);
          expect(world.readAsStringSync(), old);
          expect(Directory(root.inside('backups')).existsSync(), isFalse);
        } finally {
          lock.closeSync();
        }
      },
      skip: !Platform.isWindows,
    );

    test(
      'a module template must match both the deployment and the compiled owner',
      () async {
        const build = 'abcdef0123456789abcdef01';
        final instance = a.copyWith(
          mode: InstanceMode.source,
          worldServerPath: write('core/worldserver.exe', 'program').path,
          worldServerConfig: write(
            'core/configs/worldserver.conf',
            'Keep = 7',
          ).path,
        )..sourcePath = root.inside('code');
        final template = write(
          'core/configs/modules/winter.conf.dist',
          'Snow = high',
        );
        final runtime = PortablePaths(root.inside('core'));
        void publish(List<String> owners) {
          saveJson(root, '.arcane/staging/$build/manifest.json', {
            'instance': a.id,
            'build': build,
            'target': 'world',
            'input': 'test',
            'commit': '',
            'compiledModules': owners,
            'files': {
              'worldserver.exe': fileHash(runtime, 'worldserver.exe'),
              'configs/modules/winter.conf.dist': hashFile(template),
            },
            'modules': {
              for (final id in owners)
                id: {
                  'enabled': true,
                  'templates': ['winter.conf'],
                },
            },
          });
          saveJson(
            root,
            deploymentFile,
            Candidate.read(instance, build).deployment(instance),
          );
        }

        publish(['mod-winter']);
        final valid = await ConfigOrigin.read(instance);
        expect(
          valid.check(ConfigSnapshot.read(template.path), 'winter.conf'),
          'mod-winter',
        );
        publish(['mod-winter', 'mod-other']);
        final conflict = await ConfigAudit.inspect(instance, []);
        expect(conflict.issues.join(), contains('unique module owner'));
        template.writeAsStringSync('Snow = altered');
        await expectLater(ConfigOrigin.read(instance), throwsStateError);
      },
    );

    test('custom paths, appender overrides and possible renames are reviewed without rewriting values', () async {
      const old =
          'DataDir = "./"\nLogsDir = ""\nAppender.Server = 2,2,0,server.log\n'
          'SourceDirectory = "D:/custom"\nMySQLExecutable = "tools/mysql"\nCustomRate = 4\n';
      world.writeAsStringSync(old);
      write('worldserver.conf.dist', 'Custom.Rate = 9\n');
      final plan = await vm.inspect(
        a.copyWith(worldServerLog: root.inside('override.log')),
      );
      expect(plan.notes.join(), contains('./data'));
      expect(plan.notes.join(), contains('override.log'));
      expect(plan.notes.join(), contains('server.log'));
      expect(plan.files.first.diff.renames, ['CustomRate → Custom.Rate']);
      expect(plan.changes().values.single, '${old}Custom.Rate = 9\n');
      expect(world.readAsStringSync(), old);
    });

    test('enabled P7 field definitions are loaded without applying suggested defaults', () async {
      final catalog = app.get<CatalogManager>();
      write('catalog/catalog.yaml', '''schema_version: 1
id: frost
name: Frost
resources:
  - {kind: configs, id: rates, path: fields.yaml}
''');
      const yaml = '''schema_version: 1
id: rates
adapter: azerothcore
version: 3.3.5a
document: worldserver
fields:
  Snow: {type: enum, values: [low, high], default: high}
  Rate.XP.Kill: {type: decimal, min: 0, max: 5, basic: true, name: {zh_CN: 战斗经验倍率}}
''';
      final file = write('catalog/fields.yaml', yaml);
      await catalog.publish(
        await catalog.preview(SourceType.local, file.parent.path),
      );
      world.writeAsStringSync('Rate.XP.Kill = 1\nSnow = low');
      final doc = (await vm.fetchConfig(a))!;
      final fields = vm.session(doc).fields;
      expect(fields['Rate.XP.Kill'].name('zh_CN'), '战斗经验倍率');
      expect(fields['Rate.XP.Kill'].validate('6'), isNotNull);
      expect(doc.unique('Snow')!.value, 'low');
      doc.replaceSource('Rate.XP.Kill = 3\nSnow = invalid');
      await expectLater(vm.storeConfig(a, doc), throwsStateError);
      expect(world.readAsStringSync(), 'Rate.XP.Kill = 1\nSnow = low');
      file.writeAsStringSync(yaml.replaceFirst('max: 5', 'max: -1'));
      await expectLater(
        catalog.preview(SourceType.local, file.parent.path),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Reversed numeric limits'),
          ),
        ),
      );
    });

    test('A draft cannot target B, returning to A writes only the changed literal with a byte backup', () async {
      world.writeAsStringSync(sample);
      final doc = (await vm.fetchConfig(a))!;
      doc.entries.first.updateDisplayValue('2.5');
      vm.remember(a, doc);
      await app.register(offset: 1);
      final b = app.servers.servers.last;
      final original = File(b.worldServerConfig).readAsStringSync();
      await app.servers.activate(b);
      await expectLater(vm.storeConfig(b, doc), throwsStateError);
      await expectLater(vm.storeConfig(a, doc), throwsStateError);
      expect(world.readAsBytesSync(), utf8.encode(sample));
      await app.servers.activate(a);
      expect(await vm.fetchConfig(a), same(doc));
      final backup = await vm.storeConfig(a, doc);
      expect(doc.hasChanges, isFalse);
      expect(
        File(p.join(backup, '0-worldserver.conf')).readAsBytesSync(),
        utf8.encode(sample),
      );
      expect(
        File(p.join(backup, 'changes.json')).readAsStringSync(),
        isNot(contains('hidden')),
      );
      expect(
        world.readAsBytesSync(),
        utf8.encode(sample.replaceFirst('1  #', '2.5  #')),
      );
      expect(File(b.worldServerConfig).readAsStringSync(), original);
    });

    test('external edits, deletion, replacement with same bytes and modified time all retain draft', () async {
      final doc = (await vm.fetchConfig(a))!;
      final original = doc.source;
      final time = world.lastModifiedSync();
      doc.replaceSource('$original# pending\n');
      vm.remember(a, doc);
      world.writeAsStringSync('Outside = 3');
      await expectLater(vm.storeConfig(a, doc), throwsA(isA<ConfigConflict>()));
      expect(world.readAsStringSync(), 'Outside = 3');
      world.renameSync(root.inside('removed.conf'));
      await expectLater(vm.storeConfig(a, doc), throwsA(isA<ConfigConflict>()));
      world.writeAsStringSync(original);
      world.setLastModifiedSync(time);
      await expectLater(vm.storeConfig(a, doc), throwsA(isA<ConfigConflict>()));
      expect(await vm.fetchConfig(a), same(doc));
      expect(doc.hasChanges, isTrue);
      expect((await vm.fetchConfig(a, reload: true))!.hasChanges, isFalse);
    });

    test('audit previews missing files and blocks stale templates or drafts before writing anything', () async {
      const original = '\uFEFFCustom = 9\r\nRate.Old = 2\nKeep = 3';
      world.writeAsStringSync(original);
      write(
        'worldserver.conf.dist',
        'Keep = 4\n# Description: Added setting\nRate.New = 8  # comment\n',
      );
      final dist = write('modules/frost.conf.dist', '\uFEFFEnable = 1\r\n');
      final plan = await vm.inspect(a);
      expect(plan.issues, isEmpty);
      expect(plan.files.length, 3);
      expect(plan.changes().length, 2);
      expect(plan.files.first.diff.extra.map((e) => e.key), [
        'Custom',
        'Rate.Old',
      ]);
      final module = File(root.inside('modules/frost.conf'));
      expect(module.existsSync(), isFalse);
      dist.writeAsStringSync('Enable = 2');
      await expectLater(vm.synchronize(plan), throwsStateError);
      expect(world.readAsBytesSync(), utf8.encode(original));
      final next = await vm.inspect(a);
      final doc = (await vm.fetchConfig(a))!
        ..replaceSource('$original\n# draft');
      vm.remember(a, doc);
      await expectLater(vm.synchronize(next), throwsStateError);
      expect(world.readAsBytesSync(), utf8.encode(original));
      vm.discard(doc);
      await vm.synchronize(next);
      expect(module.readAsStringSync(), 'Enable = 2');
      expect(
        world.readAsBytesSync(),
        utf8.encode(
          '$original\r\n# Description: Added setting\r\nRate.New = 8  # comment\r\n',
        ),
      );
      expect((await vm.inspect(a)).changes(), isEmpty);
    });

    test('duplicate template names, duplicate lines and invalid encodings block the whole batch', () async {
      write('worldserver.conf.dist', 'New = 1');
      write('modules/worldserver.conf.dist', 'Alt = 1');
      write('modules/bad.conf.dist', 'Enabled = 1\nEnabled = 0');
      write('modules/broken.conf', '').writeAsBytesSync([0xff, 0xfe]);
      final audit = await vm.inspect(a);
      expect(audit.issues.join(), contains('Conflicting template'));
      expect(audit.issues.join(), contains('L1, L2'));
      expect(audit.issues.join(), contains('UTF-8'));
      await expectLater(vm.synchronize(audit), throwsStateError);
      expect(world.readAsStringSync(), isNot(contains('New')));
    });

    test('second replacement fails, last success recorded, first restored with its original bytes', () {
      world.writeAsStringSync(sample);
      final oldAuth = auth.readAsStringSync();
      final tx = ConfigTransaction(
        app.get<PortablePaths>(),
        a,
        beforeReplace: (i) {
          if (i == 1) {
            expect(world.readAsStringSync(), 'New = 5');
            throw StateError('Injected replacement error');
          }
        },
      );
      expect(
        () => tx.commit({
          ConfigSnapshot.read(world.path): 'New = 5',
          ConfigSnapshot.read(auth.path): 'New = 6',
        }, []),
        throwsStateError,
      );
      expect(world.readAsBytesSync(), utf8.encode(sample));
      expect(auth.readAsStringSync(), oldAuth);
      final backup = Directory(root.inside('backups')).listSync().single.path;
      final journal = readJson(PortablePaths(backup), 'changes.json')!;
      expect(journal['status'], 'rolled back');
      expect(journal['completed'], 1);
      expect(journal['last'], 'worldserver.conf');
      expect(File(root.inside(configPending)).existsSync(), isFalse);
      expect(
        File(p.join(backup, '0-worldserver.conf')).readAsBytesSync(),
        utf8.encode(sample),
      );
    });

    test('external writes during rollback remain untouched and pending journal protects next operation', () async {
      final tx = ConfigTransaction(
        app.get<PortablePaths>(),
        a,
        beforeReplace: (i) {
          if (i == 1) {
            world.writeAsStringSync('External = 7');
            throw StateError('Replacement failed');
          }
        },
      );
      expect(
        () => tx.commit({
          ConfigSnapshot.read(world.path): 'New = 5',
          ConfigSnapshot.read(auth.path): 'New = 6',
        }, []),
        throwsStateError,
      );
      expect(world.readAsStringSync(), 'External = 7');
      final journal = readJson(root, configPending)!;
      expect(readJson(root, journal['journal'])!['status'], 'recovery needed');
      final doc = (await vm.fetchConfig(a))!..replaceSource('External = 8');
      await expectLater(vm.storeConfig(a, doc), throwsStateError);
      expect(doc.hasChanges, isTrue);
    });

    test('Auth transfer requires confirmed matching local host, port, schema and World update bit', () async {
      final db = Directory(root.inside('database/auth'))
        ..createSync(recursive: true);
      await app.servers.store(a.copyWith()..mysqlData = db.parent.path);
      a = app.servers.activeServer;
      const line =
          'LoginDatabaseInfo = "127.0.0.1;3306;user;hidden;auth"\nUpdates.EnableDatabases = ';
      auth.writeAsStringSync('${line}1 # keep');
      world.writeAsStringSync('${line}6');
      expect((await vm.inspect(a)).offerAuth, isFalse);
      for (final other in ['remote;3306', '127.0.0.1;3307']) {
        world.writeAsStringSync(
          '${line.replaceFirst("127.0.0.1;3306", other)}7',
        );
        final plan = await vm.inspect(a);
        expect(plan.offerAuth, isFalse);
        expect(plan.issues, isNotEmpty);
      }
      world.writeAsStringSync('${line}7');
      final plan = await vm.inspect(a);
      expect(plan.offerAuth, isTrue);
      await expectLater(vm.synchronize(plan), throwsStateError);
      expect(auth.readAsStringSync(), '${line}1 # keep');
      await vm.synchronize(plan, transferAuth: true);
      expect(auth.readAsStringSync(), '${line}0 # keep');
      expect(world.readAsStringSync(), '${line}7');
    });
  });
}
