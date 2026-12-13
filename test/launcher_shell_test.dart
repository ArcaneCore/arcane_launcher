import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/model/service_activity.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/game_view_model.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'support/desktop.dart';

void main() {
  late DesktopFixture app;
  setUpAll(desktopFonts);
  setUp(() => app = DesktopFixture());
  tearDown(() => app.dispose());

  testWidgets(
    'Home renders live status, isolated tabs, paused snapshots and pinned tools',
    (tester) async {
      await tester.runAsync(() async {
        await app.register();
        await app.tools();
        final start = app.get<GameViewModel>().startServices();
        (await app.platform.child(0)).ready();
        (await app.platform.child(1)).ready();
        final world = await app.platform.child(2);
        for (final line in [
          '19:42:18   Loading world configuration',
          '19:42:18   Connected to the character database',
          '19:42:20   Loading maps and game data',
          '19:42:30   World initialized in 12 seconds',
          '19:42:30   Listening on port 8085',
          '19:42:30   ${world.spec.kind.marker}',
          '19:42:31   Realm Frosthold is online',
        ]) {
          world.stdout.add(utf8.encode('$line\n'));
        }
        await start;
      });
      await app.open(tester);
      expect(find.text('3 of 3 ready'), findsOneWidget);
      expect(find.textContaining('Listening on port 8085'), findsOneWidget);
      await app.capture(tester, 'home');
      await tester.tap(find.byTooltip('Pause log'));
      await tester.pump();
      await tester.tap(find.widgetWithText(Tab, 'Auth Server'));
      await tester.pumpAndSettle();
      expect(find.text('Added realm'), findsOneWidget);
      const update = '19:43:31   World state saved';
      app.platform.children.last.stdout.add(utf8.encode('$update\n'));
      await tester.tap(find.widgetWithText(Tab, 'World Server'));
      await tester.pumpAndSettle();
      expect(find.text(update), findsNothing);
      await tester.tap(find.byTooltip('Jump to latest'));
      await tester.pumpAndSettle();
      expect(find.text(update), findsOneWidget);
      await tester.tap(find.text('Database client'));
      await until(tester, () => app.programs.launched.isNotEmpty);
      expect(app.programs.launched.single, app.apps.applications.first.path);
      await tester.runAsync(
        () => app.get<SettingViewModel>().toggleBrightness(),
      );
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1280, 720);
      await tester.pumpAndSettle();
      await app.capture(tester, 'light');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('empty and read-only home retains usable setup and navigation', (
    tester,
  ) async {
    app.get<YamlStore>().readOnlyReason = 'Read-only · ${app.root.path}';
    app.get<YamlStore>().sessionOnly = true;
    await app.open(tester, size: const Size(1280, 720));
    expect(find.text('Import directory'), findsOneWidget);
    expect(find.text('Add client only'), findsOneWidget);
    expect(find.text('Import legacy settings'), findsOneWidget);
    expect(find.text('Configuration'), findsNothing);
    expect(find.text('Play'), findsNothing);
    await app.capture(tester, 'empty');
    await shortcut(tester, LogicalKeyboardKey.keyN);
    expect(find.widgetWithText(Dialog, 'Add instance'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.byIcon(LucideIcons.sun));
    await tester.pumpAndSettle();
    expect(app.get<SettingViewModel>().setting.darkMode, isFalse);
    expect(app.root.listSync(), isEmpty);
  });

  testWidgets(
    'searchable instance picker changes capabilities without losing the target of a running action',
    (tester) async {
      await tester.runAsync(() async {
        await app.register();
        await app.register(name: '第二个实例', source: true, offset: 1);
      });
      final manager = app.get<ServiceManager>();
      final a = app.servers.activeServer;
      await app.open(tester);
      expect(find.text('Source & paths'), findsNothing);
      await tester.tap(find.byTooltip('Launch options'));
      await tester.pumpAndSettle();
      expect(find.text('Launch Client'), findsOneWidget);
      expect(find.text('Stop All Services'), findsOneWidget);
      await tester.tap(find.text('Start All Services'));
      await until(tester, () => app.platform.children.isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('Waiting for MySQL'), findsOneWidget);
      final activity = manager.activity.single;
      expect(activity.instanceId, a.id);
      await shortcut(tester, LogicalKeyboardKey.keyI);
      await tester.enterText(find.byType(TextField).first, '第二');
      await tester.pumpAndSettle();
      expect(find.text('第二个实例'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await until(tester, () => app.servers.activeServer.id != a.id);
      await tester.pumpAndSettle();
      expect(find.text('Source & paths'), findsOneWidget);
      expect(find.text('Waiting for MySQL'), findsNothing);
      await tester.tap(find.byIcon(LucideIcons.blocks));
      await tester.pumpAndSettle();
      expect(manager.loading(a.id), isTrue);
      await tester.tap(find.byIcon(LucideIcons.activity));
      await tester.pumpAndSettle();
      expect(find.text('Frosthold'), findsOneWidget);
      expect(find.text('Waiting for MySQL'), findsOneWidget);
      await app.capture(tester, 'activity');
      await tester.tap(find.text('Cancel startup'));
      await until(tester, () => !manager.loading(a.id));
      await tester.pumpAndSettle();
      expect(manager.activity.single.status, ActivityStatus.cancelled);
      expect(app.servers.activeServer.name, '第二个实例');
      expect(app.programs.launched, isEmpty);
      expect(app.platform.stops, isEmpty);
      await tester.tap(find.text('View instance'));
      await until(tester, () => app.servers.activeServer.id == a.id);
      await tester.pumpAndSettle();
      expect(find.text('Quick tools'), findsOneWidget);
      expect(find.text('Action could not be completed'), findsNothing);
    },
  );

  testWidgets(
    'keyboard navigation, config drafts and saves are isolated by instance and file',
    (tester) async {
      await tester.runAsync(() async {
        await app.register();
        await app.register(name: 'Second', offset: 1);
      });
      final a = app.servers.servers.first;
      final b = app.servers.servers.last;
      await app.open(tester);
      await shortcut(
        tester,
        LogicalKeyboardKey.digit3,
        alt: true,
        settle: false,
      );
      await until(tester, () => find.text('PlayerLimit').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await shortcut(tester, LogicalKeyboardKey.keyF);
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('player');
      await tester.pump();
      expect(find.text('DataDir'), findsNothing);
      await tester.enterText(find.byType(TextField).last, '777');
      await tester.pump();
      expect(find.text('1 changed'), findsOneWidget);
      await tester.tap(find.widgetWithText(Tab, 'Auth Server'));
      await until(tester, () => find.text('MaxPingTime').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, 'World Server'));
      await tester.pumpAndSettle();
      expect(find.text('777'), findsOneWidget);
      await tester.runAsync(() => app.servers.activate(b));
      await tester.pump();
      await until(tester, () => find.text('data1').evaluate().isNotEmpty);
      expect(find.text('777'), findsNothing);
      await tester.runAsync(() => app.servers.activate(a));
      await tester.pumpAndSettle();
      expect(find.text('777'), findsOneWidget);
      await app.capture(tester, 'config');
      await tester.tap(find.text('777'));
      await shortcut(tester, LogicalKeyboardKey.keyS);
      await until(tester, () => find.text('No changes').evaluate().isNotEmpty);
      expect(File(a.worldServerConfig).readAsStringSync(), contains('777'));
      expect(
        File(b.worldServerConfig).readAsStringSync(),
        isNot(contains('777')),
      );
    },
  );

  testWidgets(
    'external tools support keyboard save, edit, launch, durable pinning and safe confirmation',
    (tester) async {
      await tester.runAsync(app.register);
      final path = (File(
        '${app.root.path}/tool.exe',
      )..createSync()).absolute.path;
      await app.open(tester);
      await tester.tap(find.byIcon(LucideIcons.blocks));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add tool'));
      await tester.pumpAndSettle();
      final inputs = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(inputs.first, 'Editor');
      await tester.enterText(inputs.last, path);
      await shortcut(tester, LogicalKeyboardKey.keyS);
      await until(tester, () => app.apps.applications.length == 1);
      await tester.pumpAndSettle();
      expect(find.text('Editor'), findsOneWidget);
      await tester.tap(find.text('Launch'));
      await until(tester, () => app.programs.launched.isNotEmpty);
      await tester.tap(find.byTooltip('Unpin from Home'));
      await until(tester, () => !app.apps.applications.single.pinned);
      await tester.tap(find.byTooltip('Edit tool'));
      await tester.pumpAndSettle();
      await tester.enterText(inputs.first, 'Renamed');
      await tester.tap(find.text('Save'));
      await until(tester, () => app.apps.applications.single.name == 'Renamed');
      await tester.pumpAndSettle();
      await tester.runAsync(app.apps.fetch);
      await tester.pumpAndSettle();
      expect(app.apps.applications.single.pinned, isFalse);
      await tester.tap(find.byIcon(LucideIcons.house));
      await tester.pumpAndSettle();
      expect(find.text('Renamed'), findsNothing);
      await tester.tap(find.text('Manage'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Pin to Home'));
      await until(tester, () => app.apps.applications.single.pinned);
      await tester.tap(find.byTooltip('Remove shortcut'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.apps.applications.length, 1);
      expect(find.text('Confirm'), findsNothing);
      await tester.tap(find.byTooltip('Remove shortcut'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await until(tester, () => app.apps.applications.isEmpty);
      expect(File(path).existsSync(), isTrue);
    },
  );

  testWidgets(
    'long bilingual paths remain usable at 125%, 150% and narrow widths',
    (tester) async {
      await tester.runAsync(() async {
        await app.register(
          name: '冰封王座 · A very long private realm name for testing 窗口缩放及导航标题',
        );
        await app.tools();
      });
      await app.open(tester, size: const Size(1280, 720), ratio: 1.25);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final (ratio, size, scale) in [
        (1.25, const Size(1280, 720), 1.0),
        (1.5, const Size(1440, 1000), 1.0),
        (1.0, const Size(520, 580), 1.5),
      ]) {
        tester.view.devicePixelRatio = ratio;
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpAndSettle();
        expect(find.text('Play'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await app.capture(tester, 'scale-$ratio');
        await tester.tap(find.byTooltip('Instance info  ·  Alt+2'));
        await tester.pumpAndSettle();
        if (find.text('Recheck paths').evaluate().isEmpty) {
          await tester.drag(find.byType(ListView).last, const Offset(0, 1000));
          await tester.pumpAndSettle();
        }
        expect(find.text('Recheck paths'), findsOneWidget);
        expect(find.text('Build directory'), findsNothing);
        expect(find.text('Source directory'), findsNothing);
        final toggle = find.byTooltip('Expand path').first;
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        await app.capture(tester, 'info-$ratio');
        for (final icon in [
          LucideIcons.blocks,
          LucideIcons.settings,
          LucideIcons.house,
        ]) {
          await tester.tap(find.byIcon(icon).first);
          await tester.pumpAndSettle();
          if (icon == LucideIcons.settings) {
            await app.capture(tester, 'settings-$ratio');
          }
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets(
    'narrow keyboard access to configuration, instance paths and dialogs',
    (tester) async {
      await tester.runAsync(() => app.register(name: '测试实例 · Frosthold'));
      await app.open(tester, size: const Size(480, 400));
      await shortcut(tester, LogicalKeyboardKey.digit2, alt: true);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final copy = find.byTooltip('Copy Instance directory');
      await tester.dragUntilVisible(
        copy,
        find.byType(ListView).last,
        const Offset(0, -160),
      );
      await tester.pumpAndSettle();
      await tester.tap(copy);
      await tester.pump();
      expect(copied, app.servers.activeServer.root);
      await shortcut(
        tester,
        LogicalKeyboardKey.digit3,
        alt: true,
        settle: false,
      );
      await until(
        tester,
        () => find.text('Search settings').evaluate().isNotEmpty,
      );
      await app.capture(tester, 'narrow-config');
      await shortcut(tester, LogicalKeyboardKey.keyF);
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('player');
      await tester.pumpAndSettle();
      expect(find.text('PlayerLimit'), findsOneWidget);
      expect(find.text('DataDir'), findsNothing);
      await shortcut(tester, LogicalKeyboardKey.keyI);
      expect(find.text('Search instances'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await shortcut(tester, LogicalKeyboardKey.keyN);
      expect(find.widgetWithText(Dialog, 'Add instance'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('player'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keyboard only opens tools, filters, switches sections, opens activity and registers a client',
    (tester) async {
      await tester.runAsync(app.tools);
      final store = app.get<YamlStore>();
      await tester.runAsync(
        () => app.get<SettingViewModel>().updateColor(0xff4877ed),
      );
      await app.open(tester);
      await shortcut(tester, LogicalKeyboardKey.digit4, alt: true);
      expect(find.text('Search tools'), findsOneWidget);
      await shortcut(tester, LogicalKeyboardKey.keyF);
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('map');
      await tester.pump();
      expect(find.text('Database client'), findsNothing);
      expect(find.text('Map viewer'), findsOneWidget);
      await shortcut(tester, LogicalKeyboardKey.digit1, alt: true);
      await shortcut(tester, LogicalKeyboardKey.keyJ);
      expect(find.text('No activity this session'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await shortcut(tester, LogicalKeyboardKey.digit4, alt: true);
      await shortcut(tester, LogicalKeyboardKey.keyF);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.text('map'), findsOneWidget);
      await shortcut(tester, LogicalKeyboardKey.keyN);
      expect(find.widgetWithText(Dialog, 'Add instance'), findsOneWidget);
      tester.testTextInput.enterText('New instance');
      await tester.pump();
      await shortcut(tester, LogicalKeyboardKey.keyS);
      await until(
        tester,
        () => app.servers.activeServer.name == 'New instance',
      );
      await tester.pumpAndSettle();
      expect(store.exists(YamlStore.index), isTrue);
      await shortcut(tester, LogicalKeyboardKey.digit1, alt: true);
      expect(find.text('Set up client'), findsOneWidget);
    },
  );

  testWidgets(
    'single controls, start all, play and reverse stop use the real manager',
    (tester) async {
      await tester.runAsync(app.register);
      app.platform.autoReady = true;
      final manager = app.get<ServiceManager>();
      await app.open(tester, size: const Size(1280, 720));
      await tester.tap(find.byTooltip('Start MySQL'));
      await until(
        tester,
        () => manager.activity.isNotEmpty && !manager.activity.first.active,
      );
      expect(app.platform.children.length, 1);
      await tester.tap(find.byTooltip('Stop MySQL'));
      await until(tester, () => app.platform.stops.isNotEmpty);
      await tester.tap(find.text('Play'));
      await until(tester, () => app.programs.launched.isNotEmpty);
      expect(find.text('3 of 3 ready'), findsOneWidget);
      await tester.tap(find.byTooltip('Launch options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop All Services'));
      await until(tester, () => app.platform.stops.length == 4);
      expect(app.platform.stops.map((s) => s.name), [
        'mysql',
        'world',
        'auth',
        'mysql',
      ]);
      expect(app.programs.launched.single, app.servers.activeServer.clientPath);
      await tester.pumpAndSettle();
      expect(find.text('0 of 3 ready'), findsOneWidget);
    },
  );

  testWidgets(
    'service failures stay visible and switching themes persists the accent',
    (tester) async {
      await tester.runAsync(app.register);
      await app.open(tester);
      await tester.tap(find.byTooltip('Start World Server'));
      await until(tester, () => app.platform.children.isNotEmpty);
      app.platform.children.single.exit(8);
      await tester.pumpAndSettle();
      expect(find.text('Action could not be completed'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Failed'), findsOneWidget);
      expect(find.text('World exited (8).'), findsOneWidget);
      await tester.tap(find.byIcon(LucideIcons.settings));
      await tester.pumpAndSettle();
      await app.capture(tester, 'settings');
      final theme = app.get<SettingViewModel>();
      await tester.tap(find.byTooltip('Teal'));
      await until(tester, () => theme.setting.color == Colors.teal.toARGB32());
      await tester.tap(find.byIcon(LucideIcons.sun));
      await until(tester, () => !theme.setting.darkMode);
      await tester.runAsync(theme.fetch);
      expect(theme.setting.darkMode, isFalse);
      expect(theme.setting.color, Colors.teal.toARGB32());
    },
  );
}
