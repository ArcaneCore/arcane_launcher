import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/catalog/catalog.dart';
import 'package:arcane_launcher/feature/catalog/catalog_manager.dart';
import 'package:arcane_launcher/feature/installation/wizard.dart';
import 'package:arcane_launcher/feature/modules/module_manager.dart';
import 'package:arcane_launcher/feature/modules/module_panel.dart';
import 'package:arcane_launcher/feature/modules/requirements.dart';
import 'package:arcane_launcher/feature/modules/selection.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:arcane_launcher/widget/config_form.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/desktop.dart';

void main() {
  late DesktopFixture app;
  late PortablePaths paths;
  setUpAll(desktopFonts);
  setUp(() async {
    app = DesktopFixture();
    paths = app.get<PortablePaths>();
    final source = Directory(paths.inside('catalog'))..createSync();
    File(paths.inside('catalog/catalog.yaml')).writeAsStringSync('''
schema_version: 1
id: north
name: Northern Realms
resources:
  - {kind: modules, id: mod-frost, path: frost.yaml}
  - {kind: modules, id: mod-playerbots, path: playerbots.yaml}
''');
    File(paths.inside('catalog/frost.yaml')).writeAsStringSync('''
schema_version: 1
id: mod-frost
name: {en_US: Frost Market, zh_CN: 冰霜市场}
description: A custom module for market listings.
repository: {url: https://github.com/north/mod-frost.git, branch: stable}
compatibility: {adapters: [azerothcore]}
conflicts: [mod-summer]
configuration: [frost.conf]
database: {contains_sql: true}
manual_steps: ['Review the realm economy before deployment.']
''');
    File(paths.inside('catalog/playerbots.yaml')).writeAsStringSync('''
schema_version: 1
id: mod-playerbots
name: Playerbots
repository: {url: https://github.com/mod-playerbots/mod-playerbots.git, branch: master}
''');
    final catalog = app.get<CatalogManager>();
    await catalog.publish(await catalog.preview(SourceType.local, source.path));
  });
  tearDown(() => app.dispose());

  Future<void> tap(WidgetTester t, String name) async {
    final item = find.text(name).last;
    await t.ensureVisible(item);
    await t.pumpAndSettle();
    await t.tap(item);
    await t.pumpAndSettle();
  }

  Future<void> escape(WidgetTester t) async {
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
  }

  Finder field(String id) => find.descendant(
    of: find.byKey(ValueKey(id)),
    matching: find.byType(EditableText),
  );
  Future<void> open(WidgetTester t, {bool source = true}) async {
    await t.runAsync(() => app.register(source: source));
    await app.open(t, size: const Size(1280, 720));
    await openSection(t, LauncherSection.instance);
    await tap(t, 'Modules');
    if (source) {
      // Real filesystem reads and verification isolates outlive the fake clock.
      await until(t, () => find.text('Checking instance…').evaluate().isEmpty);
      await t.pumpAndSettle();
    }
    expect(find.byType(ModulePanel), findsOneWidget);
  }

  testWidgets(
    'market search, metadata, undo, and dedicated Playerbots wizard leave the original alone',
    (t) async {
      await open(t);
      await app.capture(t, 'module-market');
      expect(find.textContaining('Incompatible'), findsOneWidget);
      await t.enterText(find.byType(EditableText).last, '冰霜');
      await t.pumpAndSettle();
      expect(find.text('Playerbots'), findsNothing);
      await tap(t, 'Frost Market');
      expect(find.text('SQL included'), findsOneWidget);
      expect(find.textContaining('realm economy'), findsOneWidget);
      await app.capture(t, 'module-details');
      await tap(t, 'Select module');
      await tap(t, 'Add to plan');
      await tap(t, 'Changes (1)');
      expect(find.text('add · mod-frost'), findsOneWidget);
      await tap(t, 'Undo');
      await tap(t, 'Market');
      await t.enterText(find.byType(EditableText).last, '');
      await t.pumpAndSettle();
      await tap(t, 'Playerbots');
      expect(find.text('Select module'), findsNothing);
      await tap(t, 'New Playerbots instance');
      expect(find.byType(InstallationWizard), findsOneWidget);
      expect(t.widget<EditableText>(field('url')).controller.text, botsCore);
      expect(
        t.widget<EditableText>(field('branch')).controller.text,
        botsBranch,
      );
      expect(app.servers.servers, hasLength(1));
      expect(app.get<TaskQueue>().tasks, hasLength(1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'local selection can be reviewed and saved with no build, compact sizing',
    (t) async {
      final local = Directory(paths.inside('local'));
      File(p.join(local.path, 'src/mod.cpp'))
        ..createSync(recursive: true)
        ..writeAsStringSync('// test');
      await open(t);
      await tap(t, 'My modules');
      await tap(t, 'Register local');
      await t.enterText(field('module-name'), 'mod-extra');
      await t.enterText(field('module-path'), local.path);
      await tap(t, 'Add to plan');
      await tap(t, 'Changes (1)');
      await t.tap(find.text('Review changes'));
      await until(
        t,
        () => find.text('Review module plan').evaluate().isNotEmpty,
      );
      await t.pumpAndSettle();
      await app.capture(t, 'module-plan');
      expect(find.textContaining('register · mod-extra'), findsOneWidget);
      expect(find.text('Build World'), findsOneWidget);
      final root = instanceRoot(app.servers.activeServer);
      expect(readModules(root), isNull);
      await t.tap(find.text('Save plan'));
      await until(
        t,
        () => find.textContaining('Deployed unknown').evaluate().isNotEmpty,
      );
      await t.pumpAndSettle();
      expect(readModules(root)!['mod-extra']!['enabled'], true);
      expect(find.textContaining('Deployed unknown'), findsOneWidget);
      await app.capture(t, 'module-selection');
      await t.runAsync(() => app.get<SettingViewModel>().toggleBrightness());
      t.view.physicalSize = const Size(480, 400);
      t.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.pumpAndSettle();
      await tap(t, 'Market');
      await app.capture(t, 'module-small');
      expect(t.takeException(), isNull);
      expect(app.platform.children, isEmpty);
    },
    skip: !Platform.isWindows,
  );

  testWidgets('prebuilt can browse and edit existing module configs only', (
    t,
  ) async {
    await open(t, source: false);
    final s = app.servers.activeServer;
    final dir = p.join(p.dirname(s.worldServerConfig), 'modules');
    final config = File(p.join(dir, 'frost.conf'))
      ..createSync(recursive: true)
      ..writeAsStringSync('# Kept\r\nRate = 25\r\n');
    File(p.join(dir, 'frost.conf.dist')).writeAsStringSync('Rate = 99');
    expect(find.text('My modules'), findsNothing);
    expect(find.text('Changes (0)'), findsNothing);
    await tap(t, 'Frost Market');
    expect(find.text('Select module'), findsNothing);
    await escape(t);
    await tap(t, 'Configs');
    expect(find.textContaining('frost.conf.dist'), findsNothing);
    await t.tap(find.text('frost.conf'));
    await until(t, () => find.byType(ConfigForm).evaluate().isNotEmpty);
    await t.pumpAndSettle();
    await app.capture(t, 'module-config');
    await t.enterText(find.byType(EditableText).last, '42');
    await tap(t, 'Save');
    expect(config.readAsStringSync(), contains('25'));
    await t.tap(find.text('Confirm save'));
    await until(t, () => config.readAsStringSync().contains('42'));
    expect(config.readAsStringSync(), '# Kept\r\nRate = 42\r\n');
    expect(
      File(p.join(dir, 'frost.conf.dist')).readAsStringSync(),
      'Rate = 99',
    );
    expect(app.get<TaskQueue>().tasks, hasLength(1));
    expect(t.takeException(), isNull);
  });

  test('prebuilt backend, linked paths, stale config and cross-instance writes are protected', () async {
    await app.register();
    final s = app.servers.activeServer;
    await expectLater(app.get<ModuleManager>().scan(s.id!), throwsStateError);
    final vm = app.get<WorldServerViewModel>();
    final dir = p.join(p.dirname(s.worldServerConfig), 'modules');
    final config = File(p.join(dir, 'frost.conf'))
      ..createSync(recursive: true)
      ..writeAsStringSync('Rate = 10');
    await expectLater(
      vm.fetchConfig(s, module: '../worldserver.conf'),
      throwsStateError,
    );
    final doc = (await vm.fetchConfig(s, module: 'frost.conf'))!;
    doc.entries.single.updateDisplayValue('90');
    config.writeAsStringSync('external edit');
    await expectLater(
      vm.storeConfig(s, doc, module: 'frost.conf'),
      throwsStateError,
    );
    await app.register(offset: 1);
    await app.servers.activate(app.servers.servers.last);
    await expectLater(
      vm.storeConfig(s, doc, module: 'frost.conf'),
      throwsStateError,
    );
    expect(config.readAsStringSync(), 'external edit');
  });
}
