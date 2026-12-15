import 'dart:io';

import 'package:arcane_launcher/feature/catalog/catalog.dart';
import 'package:arcane_launcher/feature/catalog/catalog_manager.dart';
import 'package:arcane_launcher/feature/catalog/source_editor.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/desktop.dart';

void main() {
  late DesktopFixture app;
  late CatalogManager manager;
  late Directory root;
  setUpAll(desktopFonts);
  setUp(() {
    app = DesktopFixture();
    manager = app.get<CatalogManager>();
    root = Directory(p.join(app.root.path, 'north'))..createSync();
    File(p.join(root.path, 'catalog.yaml')).writeAsStringSync('''
schema_version: 1
id: north
name: Northern Realms
resources:
  - kind: emulators
    id: azerothcore-wotlk
    path: emulator.yaml
''');
    File(p.join(root.path, 'emulator.yaml')).writeAsStringSync('''
schema_version: 1
id: azerothcore-wotlk
name: AzerothCore
description: Northern Realms Fork
adapter: azerothcore
platforms: [windows-x64]
repository:
  url: https://github.com/north/azerothcore.git
  branch: stable
''');
  });
  tearDown(() => app.dispose());
  Future<void> tap(WidgetTester tester, String title) async {
    final text = find.text(title).last;
    await tester.ensureVisible(text);
    await tester.pumpAndSettle();
    await tester.tap(text);
    await tester.pumpAndSettle();
  }

  Future<void> escape(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  }

  Finder field(String key) => find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(EditableText),
  );

  testWidgets(
    'Settings reviews, enables, filters and removes a source with references',
    (tester) async {
      await tester.runAsync(() => app.register(source: true));
      await app.open(tester, size: const Size(1280, 720));
      await openSection(tester, LauncherSection.settings);
      await tap(tester, 'Extension sources');
      expect(find.byType(DesktopPanel), findsNothing);
      expect(find.textContaining('No cached listings'), findsOneWidget);
      await tap(tester, 'Add source');
      await tester.enterText(field('catalog-address'), root.path);
      await tester.tap(find.text('Check source'));
      await until(
        tester,
        () => find.text('Review catalog').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(manager.source('north'), isNull);
      expect(find.textContaining('stable'), findsOneWidget);
      await app.capture(tester, 'catalog-preview');
      await tester.tap(find.text('Add & enable'));
      await until(
        tester,
        () =>
            manager.source('north') != null &&
            find.byType(SourceEditor).evaluate().isEmpty,
      );
      await tester.pumpAndSettle();
      await app.capture(tester, 'catalog-sources');
      await tap(tester, 'Resources');
      await tester.enterText(find.byType(EditableText).last, 'Northern');
      await tester.pumpAndSettle();
      expect(find.text('AzerothCore'), findsOneWidget);
      await tap(tester, 'AzerothCore');
      expect(find.text('Use definition'), findsNothing);
      expect(find.textContaining('Unverified listing'), findsOneWidget);
      await escape(tester);
      await tap(tester, 'Sources');
      final s = app.servers.activeServer.copyWith()
        ..catalog = const CatalogBinding(
          'north/emulators/azerothcore-wotlk',
          'https://github.com/north/azerothcore.git',
          'stable',
          'test',
        );
      await tester.runAsync(() => app.servers.store(s));
      await tester.pumpAndSettle();
      await tap(tester, 'Remove');
      expect(find.textContaining('Frosthold · north/'), findsOneWidget);
      await tester.tap(find.text('Remove source'));
      await until(tester, () => manager.source('north') == null);
      await tester.pumpAndSettle();
      expect(app.servers.activeServer.catalog!.branch, 'stable');
      expect(app.programs.launched, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wizard compares parallel Forks, applies one and detaches on manual edit',
    (tester) async {
      await tester.runAsync(() async {
        await manager.publish(
          await manager.preview(SourceType.local, root.path),
        );
        await app.get<SettingViewModel>().toggleBrightness();
      });
      await app.open(tester);
      await tap(tester, 'Install from source');
      await tap(tester, 'Choose emulator');
      expect(find.text('AzerothCore').hitTestable(), findsNWidgets(2));
      await app.capture(tester, 'catalog-forks');
      tester.view.physicalSize = const Size(480, 400);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await app.capture(tester, 'catalog-small');
      await tap(tester, 'AzerothCore');
      await tap(tester, 'Use definition');
      expect(
        tester.widget<EditableText>(field('url')).controller.text,
        'https://github.com/north/azerothcore.git',
      );
      expect(
        tester.widget<EditableText>(field('branch')).controller.text,
        'stable',
      );
      expect(find.text('north/emulators/azerothcore-wotlk'), findsOneWidget);
      await tester.enterText(field('branch'), 'development');
      await tester.pump();
      expect(find.text('Custom repository'), findsOneWidget);
      expect(app.servers.servers, isEmpty);
      expect(app.platform.children, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
