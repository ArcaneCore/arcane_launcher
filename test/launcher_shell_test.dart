import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/model/service_activity.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/game_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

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
      expect(find.textContaining('Listening on port 8085'), findsNothing);
      await app.capture(tester, 'home');
      await app.capture(tester, 'home-preview', ratio: .50);
      await tester.tap(find.text('Service logs'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Listening on port 8085'), findsOneWidget);
      await app.capture(tester, 'console');
      await tester.tap(byLabel('Pause log'));
      await tester.pump();
      tester.view.physicalSize = const Size(680, 520);
      await tester.pumpAndSettle();
      expect(byLabel('Jump to latest'), findsOneWidget);
      await app.capture(tester, 'console-compact');
      tester.view.physicalSize = const Size(1440, 1000);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SceneOption, 'Auth Server'));
      await tester.pumpAndSettle();
      expect(find.text('Added realm'), findsOneWidget);
      const update = '19:43:31   World state saved';
      app.platform.children.last.stdout.add(utf8.encode('$update\n'));
      await tester.tap(find.widgetWithText(SceneOption, 'World Server'));
      await tester.pumpAndSettle();
      expect(find.text(update), findsNothing);
      await tester.tap(byLabel('Jump to latest'));
      await tester.pumpAndSettle();
      expect(find.text(update), findsOneWidget);
      await openSection(tester, LauncherSection.home);
      await tester.tap(find.text('Database client'));
      await until(tester, () => app.programs.launched.isNotEmpty);
      expect(app.programs.launched.single, app.apps.applications.first.path);
      tester.view.physicalSize = const Size(1280, 720);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('empty and read-only home retains usable setup and navigation', (
    tester,
  ) async {
    app.get<YamlStore>().readOnlyReason = 'Read-only · ${app.root.path}';
    app.get<YamlStore>().sessionOnly = true;
    await app.open(tester, size: const Size(1280, 720));
    expect(find.text('Add instance'), findsOneWidget);
    expect(find.text('Import directory'), findsNothing);
    expect(find.text('Add client only'), findsNothing);
    expect(find.text('Import legacy settings'), findsNothing);
    expect(find.text('Configuration'), findsNothing);
    expect(find.text('Play'), findsNothing);
    await app.capture(tester, 'empty');
    await tester.tap(find.text('Add instance'));
    await tester.pumpAndSettle();
    expect(find.text('Install from source'), findsOneWidget);
    expect(find.text('Import directory'), findsOneWidget);
    expect(find.text('Add client only'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(DesktopPanel), findsNothing);
    await openSection(tester, LauncherSection.settings);
    expect(byLabel('Add instance'), findsNothing);
    await tester.tap(find.text('Add instance'));
    await tester.pumpAndSettle();
    expect(find.text('Install from source'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(DesktopPanel), findsNothing);
    expect(find.byIcon(LucideIcons.sun), findsNothing);
    expect(find.byIcon(LucideIcons.moon), findsNothing);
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
      await tester.tap(byLabel('Launch options'));
      await tester.pumpAndSettle();
      expect(find.text('Launch Client'), findsOneWidget);
      expect(find.text('Stop All Services'), findsOneWidget);
      await app.capture(tester, 'launch-menu');
      await tester.tap(find.text('Start All Services'));
      await until(tester, () => app.platform.children.isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('Waiting for MySQL'), findsOneWidget);
      final activity = manager.activity.single;
      expect(activity.instanceId, a.id);
      await tester.tap(find.text('Switch instance'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, '第二');
      await tester.pumpAndSettle();
      expect(find.text('第二个实例'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await until(tester, () => app.servers.activeServer.id != a.id);
      await tester.pumpAndSettle();
      expect(find.text('Source & paths'), findsOneWidget);
      expect(find.text('Waiting for MySQL'), findsNothing);
      await openSection(tester, LauncherSection.tools);
      expect(manager.loading(a.id), isTrue);
      await tester.tap(find.byIcon(LucideIcons.chevronsUpDown).first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionRow, 'Frosthold'));
      await until(tester, () => app.servers.activeServer.id == a.id);
      await tester.pumpAndSettle();
      await openSection(tester, LauncherSection.home);
      expect(find.text('Waiting for MySQL'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await until(tester, () => !manager.loading(a.id));
      await tester.pumpAndSettle();
      expect(manager.activity.single.status, ActivityStatus.cancelled);
      expect(app.programs.launched, isEmpty);
      expect(app.platform.stops, isEmpty);
      expect(find.text('Add a quick tool'), findsOneWidget);
      expect(find.text('Action could not be completed'), findsNothing);
    },
  );

  testWidgets(
    'config drafts and saves are isolated by instance and file',
    (tester) async {
      await tester.runAsync(() async {
        await app.register();
        await app.register(name: 'Second', offset: 1);
      });
      final a = app.servers.servers.first;
      final b = app.servers.servers.last;
      await app.open(tester);
      await openSection(tester, LauncherSection.config, settle: false);
      await until(tester, () => find.text('PlayerLimit').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, 'player');
      await tester.pump();
      expect(find.text('DataDir'), findsNothing);
      await tester.enterText(find.byType(EditableText).last, '777');
      await tester.pump();
      expect(find.text('1 changed'), findsOneWidget);
      await tester.tap(find.widgetWithText(ArcaneSegment, 'Auth Server'));
      await until(tester, () => find.text('MaxPingTime').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ArcaneSegment, 'World Server'));
      await tester.pumpAndSettle();
      expect(find.text('777'), findsOneWidget);
      expect(find.text('player'), findsOneWidget);
      await tester.runAsync(() => app.servers.activate(b));
      await tester.pump();
      await until(tester, () => find.text('data1').evaluate().isNotEmpty);
      expect(find.text('777'), findsNothing);
      await tester.runAsync(() => app.servers.activate(a));
      await tester.pumpAndSettle();
      expect(find.text('777'), findsOneWidget);
      await app.capture(tester, 'config');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        File(a.worldServerConfig).readAsStringSync(),
        isNot(contains('777')),
      );
      await tester.tap(find.text('Confirm save'));
      await until(tester, () => find.text('No changes').evaluate().isNotEmpty);
      expect(File(a.worldServerConfig).readAsStringSync(), contains('777'));
      expect(
        File(b.worldServerConfig).readAsStringSync(),
        isNot(contains('777')),
      );
    },
  );

  testWidgets(
    'external tools support save, edit, launch, durable pinning and safe confirmation',
    (tester) async {
      await tester.runAsync(app.register);
      final path = (File(
        '${app.root.path}/tool.exe',
      )..createSync()).absolute.path;
      await app.open(tester);
      await openSection(tester, LauncherSection.tools);
      await tester.tap(find.text('Add tool'));
      await tester.pumpAndSettle();
      final inputs = find.descendant(
        of: find.byType(DesktopPanel),
        matching: find.byType(EditableText),
      );
      await tester.enterText(inputs.first, 'Editor');
      await tester.enterText(inputs.last, path);
      await tester.tap(find.text('Save'));
      await until(tester, () => app.apps.applications.length == 1);
      await tester.pumpAndSettle();
      expect(find.text('Editor'), findsOneWidget);
      await tester.tap(find.text('Launch'));
      await until(tester, () => app.programs.launched.isNotEmpty);
      await tester.tap(byLabel('Unpin from Home'));
      await until(tester, () => !app.apps.applications.single.pinned);
      await tester.tap(byLabel('Edit tool'));
      await tester.pumpAndSettle();
      await app.capture(tester, 'edit-tool');
      await tester.enterText(inputs.first, 'Renamed');
      await tester.tap(find.text('Save'));
      await until(tester, () => app.apps.applications.single.name == 'Renamed');
      await tester.pumpAndSettle();
      await tester.runAsync(app.apps.fetch);
      await tester.pumpAndSettle();
      expect(app.apps.applications.single.pinned, isFalse);
      await openSection(tester, LauncherSection.home);
      expect(find.text('Renamed'), findsNothing);
      await tester.tap(find.text('Pin tools to Home'));
      await tester.pumpAndSettle();
      await tester.tap(byLabel('Pin to Home'));
      await until(tester, () => app.apps.applications.single.pinned);
      await tester.tap(byLabel('Remove shortcut'));
      await tester.pumpAndSettle();
      expect(find.text('Remove shortcut').hitTestable(), findsOneWidget);
      await app.capture(tester, 'remove-tool');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(app.apps.applications.length, 1);
      expect(find.text('Remove shortcut'), findsNothing);
      await tester.tap(byLabel('Remove shortcut'));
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
        if (ratio == 1.25) {
          expect(
            byLabel('Start World Server').hitTestable(),
            findsOneWidget,
          );
        }
        await openSection(tester, LauncherSection.instance);
        if (find.text('Recheck paths').evaluate().isEmpty) {
          await tester.drag(find.byType(ListView).last, const Offset(0, 1000));
          await tester.pumpAndSettle();
        }
        expect(find.text('Recheck paths'), findsOneWidget);
        expect(find.text('Build directory'), findsNothing);
        expect(find.text('Source directory'), findsNothing);
        final toggle = byLabel('Expand path').first;
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        await app.capture(tester, 'info-$ratio');
        for (final destination in [
          LauncherSection.tools,
          LauncherSection.settings,
          LauncherSection.home,
        ]) {
          await openSection(tester, destination);
          if (destination == LauncherSection.settings) {
            await app.capture(tester, 'settings-$ratio');
          }
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets(
    'narrow access to configuration, instance paths and dialogs',
    (tester) async {
      await tester.runAsync(() => app.register(name: '测试实例 · Frosthold'));
      await app.open(tester, size: const Size(480, 400));
      await openSection(tester, LauncherSection.instance);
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
      final copy = byLabel('Copy Instance directory');
      await tester.dragUntilVisible(
        copy,
        find.byType(ListView).last,
        const Offset(0, -160),
      );
      await tester.pumpAndSettle();
      await tester.tap(copy);
      await tester.pump();
      expect(copied, app.servers.activeServer.root);
      await openSection(tester, LauncherSection.config, settle: false);
      await until(
        tester,
        () => find.text('Search settings').evaluate().isNotEmpty,
      );
      await app.capture(tester, 'narrow-config');
      await tester.enterText(find.byType(EditableText).first, 'player');
      await tester.pumpAndSettle();
      expect(find.text('PlayerLimit'), findsOneWidget);
      expect(find.text('DataDir'), findsNothing);
      await tester.tap(find.byIcon(LucideIcons.chevronsUpDown).first);
      await tester.pumpAndSettle();
      expect(find.text('Search instances'), findsOneWidget);
      expect(find.text('Add instance'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await openSection(tester, LauncherSection.settings);
      await tester.tap(find.text('Add instance'));
      await tester.pumpAndSettle();
      expect(find.text('Install from source'), findsOneWidget);
      await tester.tap(byLabel('Close'));
      await tester.pumpAndSettle();
      await openSection(tester, LauncherSection.config);
      expect(find.text('player'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'opens tools, filters, switches sections and registers a client',
    (tester) async {
      await tester.runAsync(app.tools);
      final store = app.get<YamlStore>();
      await app.open(tester);
      await openSection(tester, LauncherSection.tools);
      expect(find.text('Search tools'), findsOneWidget);
      await tester.enterText(find.byType(EditableText).first, 'map');
      await tester.pump();
      expect(find.text('Database client'), findsNothing);
      expect(find.text('Map viewer'), findsOneWidget);
      await openSection(tester, LauncherSection.home);
      await openSection(tester, LauncherSection.tools);
      expect(find.text('map'), findsOneWidget);
      await openSection(tester, LauncherSection.settings);
      await tester.tap(find.text('Add instance'));
      await tester.pumpAndSettle();
      expect(find.text('Enter paths manually'), findsOneWidget);
      await tester.tap(find.text('Enter paths manually'));
      await tester.pumpAndSettle();
      expect(find.byType(DesktopPanel), findsNothing);
      expect(find.text('Enter paths manually'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Add client only'), findsOneWidget);
      await tester.tap(find.text('Add client only'));
      await tester.pumpAndSettle();
      expect(find.byType(DesktopPanel), findsNothing);
      expect(find.text('Add client only'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enter paths manually'));
      await tester.pumpAndSettle();
      tester.testTextInput.enterText('New instance');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await until(
        tester,
        () => app.servers.activeServer.name == 'New instance',
      );
      await tester.pumpAndSettle();
      expect(store.exists(YamlStore.index), isTrue);
      expect(find.text('Set up client'), findsOneWidget);
      expect(find.text('0 of 0 ready'), findsNothing);
      expect(find.text('Not configured'), findsNothing);
      await app.capture(tester, 'unconfigured');
      await tester.tap(find.text('Set up local services'));
      await tester.pumpAndSettle();
      expect(find.text('Server Directory'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Service logs'));
      await tester.pumpAndSettle();
      expect(find.text('World Server logs'), findsOneWidget);
      await tester.tap(find.byIcon(LucideIcons.chevronsUpDown).first);
      await tester.pumpAndSettle();
      expect(find.text('Search instances'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await openSection(tester, LauncherSection.config, settle: false);
      await until(
        tester,
        () => find.text('Edit instance').evaluate().isNotEmpty,
      );
    },
  );

  testWidgets(
    'launcher renders no tooltips and ignores removed custom shortcuts',
    (tester) async {
      await tester.runAsync(() async {
        await app.register();
        await app.tools();
      });
      await app.open(tester);
      expect(find.byType(RawTooltip), findsNothing);
      expect(find.byIcon(LucideIcons.activity), findsNothing);
      expect(find.text('Activity'), findsNothing);
      await sendKeyCombo(tester, LogicalKeyboardKey.keyN);
      expect(find.text('Install from source'), findsNothing);
      await sendKeyCombo(tester, LogicalKeyboardKey.keyI);
      expect(find.text('Search instances'), findsNothing);
      await sendKeyCombo(tester, LogicalKeyboardKey.keyJ);
      expect(find.text('No activity this session'), findsNothing);
      await sendKeyCombo(tester, LogicalKeyboardKey.digit2, alt: true);
      expect(find.text('Recheck paths'), findsNothing);
      await openSection(tester, LauncherSection.config, settle: false);
      await until(tester, () => find.text('PlayerLimit').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.byType(RawTooltip), findsNothing);
      await sendKeyCombo(tester, LogicalKeyboardKey.keyF);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.enterText(find.byType(EditableText).last, '777');
      await tester.pump();
      await sendKeyCombo(tester, LogicalKeyboardKey.keyS);
      expect(find.text('Confirm save'), findsNothing);
      await openSection(tester, LauncherSection.settings);
      expect(find.text('Keyboard shortcuts'), findsNothing);
      expect(find.byType(RawTooltip), findsNothing);
      await tester.tap(find.text('Add instance'));
      await tester.pumpAndSettle();
      expect(find.text('Install from source'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Install from source'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Install from source'), findsNothing);
    },
  );

  testWidgets(
    'setup actions reveal the requested path even in a short window',
    (tester) async {
      await tester.runAsync(app.register);
      await app.open(tester, size: const Size(650, 470));
      final add = find.text('Add a quick tool');
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.text('Program'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      final s = app.servers.activeServer.copyWith(
        clientPath: '',
        worldServerPath: '',
        worldServerConfig: '',
      );
      await tester.runAsync(() => app.servers.store(s));
      await tester.pumpAndSettle();
      Future<void> check(Finder action, String label) async {
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(byLabel(label).hitTestable(), findsOneWidget);
        final field = find.ancestor(
          of: byLabel(label),
          matching: find.byType(ArcaneInput),
        );
        final edit = tester.widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        expect(edit.focusNode.hasFocus, isTrue);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }

      await check(find.text('Set up client'), 'Choose Client Executable');
      await check(
        byLabel('Configure World Server'),
        'Choose World Server',
      );
      await openSection(tester, LauncherSection.config, settle: false);
      await until(tester, () => find.text('MaxPingTime').evaluate().isNotEmpty);
      await tester.tap(find.widgetWithText(ArcaneSegment, 'World Server'));
      await tester.pumpAndSettle();
      await check(find.text('Edit instance'), 'Choose World Server Config');
    },
  );

  testWidgets(
    'single controls, start all, play and reverse stop use the real manager',
    (tester) async {
      await tester.runAsync(app.register);
      app.platform.autoReady = true;
      final manager = app.get<ServiceManager>();
      await app.open(tester, size: const Size(1280, 720));
      await tester.tap(byLabel('Start MySQL'));
      await until(
        tester,
        () => manager.activity.isNotEmpty && !manager.activity.first.active,
      );
      expect(app.platform.children.length, 1);
      await tester.tap(byLabel('Stop MySQL'));
      await until(tester, () => app.platform.stops.isNotEmpty);
      await tester.tap(find.text('Play'));
      await until(tester, () => app.programs.launched.isNotEmpty);
      expect(find.text('3 of 3 ready'), findsOneWidget);
      await tester.tap(byLabel('Launch options'));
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
    'service failures stay visible and settings open directly to instances',
    (tester) async {
      await tester.runAsync(app.register);
      await app.open(tester);
      await tester.tap(byLabel('Start World Server'));
      await until(tester, () => app.platform.children.isNotEmpty);
      app.platform.children.single.exit(8);
      await tester.pumpAndSettle();
      expect(find.text('Action could not be completed'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Failed'), findsOneWidget);
      await openSection(tester, LauncherSection.console);
      expect(find.text('World exited (8).'), findsOneWidget);
      await tester.tap(find.byIcon(LucideIcons.settings));
      await tester.pumpAndSettle();
      await app.capture(tester, 'settings');
      expect(find.text('Manage instances'), findsOneWidget);
      expect(find.text('Appearance'), findsNothing);
    },
  );
}
