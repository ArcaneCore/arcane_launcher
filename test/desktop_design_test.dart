import 'dart:io';

import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/setting.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/widget/config_form.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/menu.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/desktop.dart';

void main() {
  setUpAll(desktopFonts);

  test('text and status colors remain legible with every accent', () {
    double contrast(Color first, Color second) {
      final a = first.computeLuminance() + .05;
      final b = second.computeLuminance() + .05;
      return a > b ? a / b : b / a;
    }

    for (final dark in [false, true]) {
      for (final seed in [
        const Color(SettingEntity.defaultColor),
        ...ArcanePalette.accents,
      ]) {
        final cs = Arcane.theme(seed, dark: dark).colorScheme;
        for (final color in [
          cs.primary,
          cs.onSurface,
          cs.onSurfaceVariant,
          Arcane.positive(cs),
          Arcane.caution(cs),
          cs.error,
        ]) {
          for (final fill in [
            cs.surface,
            cs.surfaceContainerLow,
            cs.surfaceContainerLowest,
          ]) {
            expect(
              contrast(color, fill),
              greaterThanOrEqualTo(4.5),
              reason: '$seed · $color on $fill',
            );
          }
        }
        expect(contrast(cs.primary, cs.onPrimary), greaterThanOrEqualTo(4.5));
      }
    }
    expect(contrast(Arcane.gold, Arcane.onGold), greaterThanOrEqualTo(4.5));
  });

  testWidgets(
    'section filtering preserves invalid input and prevents a stale save',
    (tester) async {
      final doc = ConfigDocument.parse(
        '########################\n# NETWORK\nPort = 8085\n########################\n# PLAYERS\nPlayerLimit = 500\n',
      );
      expect(doc.sections, hasLength(2));
      var saves = 0;
      await tester.pumpWidget(
        DesktopApp(
          theme: Arcane.theme(
            const Color(SettingEntity.defaultColor),
            dark: true,
          ),
          home: SizedBox.expand(
            child: ConfigForm(
              document: doc,
              onSave: () async {
                saves++;
              },
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(EditableText).last, '600');
      await tester.enterText(find.byType(EditableText).last, '6x');
      await tester.pump();
      expect(find.text('Enter a whole number'), findsOneWidget);
      await tester.tap(find.byTooltip('Filter by section'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Pressable, 'NETWORK').last);
      await tester.pumpAndSettle();
      expect(find.text('PlayerLimit'), findsNothing);
      await shortcut(tester, LogicalKeyboardKey.keyS);
      expect(saves, 0);
      await tester.tap(find.text('Fix PlayerLimit'));
      await tester.pumpAndSettle();
      expect(find.text('6x'), findsOneWidget);
      await tester.enterText(find.byType(EditableText).last, '750');
      await shortcut(tester, LogicalKeyboardKey.keyS);
      expect(saves, 1);
      expect(doc.entries.last.value, '750');
      expect(doc.hasChanges, isFalse);
    },
  );

  group('Desktop layouts', () {
    late DesktopFixture app;
    setUp(() => app = DesktopFixture());
    tearDown(() => app.dispose());

    testWidgets(
      'source, instance picker, environment, tools and appearance previews',
      (tester) async {
        await tester.runAsync(() async {
          await app.register(source: true);
          await app.register(name: '雪山营地', offset: 1);
          await app.tools();
        });
        await app.open(tester, size: const Size(1280, 800));
        await shortcut(tester, LogicalKeyboardKey.digit2, alt: true);
        await until(
          tester,
          () => find.textContaining('Candidates').evaluate().isNotEmpty,
        );
        await app.capture(tester, 'source');
        await tester.tap(find.text('Build options'));
        await tester.pumpAndSettle();
        await app.capture(tester, 'build-options');
        tester.view.physicalSize = const Size(1000, 760);
        await tester.pumpAndSettle();
        expect(find.text('Clean before build'), findsOneWidget);
        tester.view.physicalSize = const Size(1280, 800);
        await tester.pumpAndSettle();
        await shortcut(tester, LogicalKeyboardKey.keyI);
        expect(find.text('雪山营地'), findsOneWidget);
        await app.capture(tester, 'picker');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await shortcut(tester, LogicalKeyboardKey.digit4, alt: true);
        await app.capture(tester, 'tools');
        await tester.tap(find.text('Add tool'));
        await tester.pumpAndSettle();
        await app.capture(tester, 'new-tool');
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await shortcut(tester, LogicalKeyboardKey.digit5, alt: true);
        await tester.tap(find.text('Environment'));
        await tester.pumpAndSettle();
        await app.capture(tester, 'environment');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Light mode').last);
        await until(
          tester,
          () => !app.get<SettingViewModel>().setting.darkMode,
        );
        await tester.pumpAndSettle();
        await app.capture(tester, 'settings-light');
        await tester.tap(find.text('Instances'));
        await tester.pumpAndSettle();
        await app.capture(tester, 'instances');
        await shortcut(tester, LogicalKeyboardKey.keyN);
        await app.capture(tester, 'new-instance');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'large configurations support section navigation, search and compact filters',
      (tester) async {
        await tester.runAsync(() async {
          await app.register();
          final config = File(app.servers.activeServer.worldServerConfig);
          const rule = '####################################';
          config.writeAsStringSync(
            [
              rule,
              '# NETWORK',
              '# Description: Listening port for world connections.',
              'WorldServerPort = 8085',
              'BindIP = "127.0.0.1"',
              'Network.Threads = 4',
              rule,
              '# PLAYERS',
              '# Description: Maximum concurrent players.',
              'PlayerLimit = 500',
              'MaxPlayerLevel = 80',
              'StartPlayerLevel = 10',
              'AllowTwoSide.Accounts = 1',
              rule,
              '# DIRECTORIES',
              'DataDir = "data"',
              'LogsDir = "logs"',
              rule,
              '# RATES',
              for (var i = 0; i < 120; i++) 'Rate.$i = 3.0',
            ].join('\n'),
          );
        });
        await app.open(tester, size: const Size(1280, 800));
        await shortcut(
          tester,
          LogicalKeyboardKey.digit3,
          alt: true,
          settle: false,
        );
        await until(
          tester,
          () => find.text('All settings').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        await app.capture(tester, 'sections');
        await tester.tap(find.widgetWithText(Pressable, 'PLAYERS').first);
        await tester.pumpAndSettle();
        expect(find.text('BindIP'), findsNothing);
        expect(find.text('PlayerLimit'), findsOneWidget);
        tester.view.physicalSize = const Size(640, 540);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('PLAYERS'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('BindIP'), findsNothing);
        await shortcut(tester, LogicalKeyboardKey.keyF);
        expect(tester.testTextInput.isVisible, isTrue);
        tester.testTextInput.enterText('MaxPlayer');
        await tester.pumpAndSettle();
        expect(find.text('PlayerLimit'), findsNothing);
        expect(find.text('MaxPlayerLevel'), findsOneWidget);
      },
    );

    testWidgets(
      'keyboard menu skips disabled entries and survives a narrow resize',
      (tester) async {
        String? result;
        await tester.pumpWidget(
          DesktopApp(
            home: Align(
              alignment: Alignment.bottomRight,
              child: ArcaneMenu<String>(
                choices: const [
                  MenuChoice('a', 'First'),
                  MenuChoice('b', 'Unavailable', enabled: false),
                  MenuChoice('c', 'Last'),
                ],
                onSelected: (choice) => result = choice,
                child: const Text('Options'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Options'));
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(480, 400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpAndSettle();
        expect(find.text('Last').hitTestable(), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(result, 'c');
      },
    );

    testWidgets('minimum size keeps actions visible with large text', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await app.register(
          source: true,
          name: '冰封王座 · Frosthold long local instance',
        );
        await app.tools();
      });
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      await app.open(tester, size: const Size(480, 400));
      await shortcut(tester, LogicalKeyboardKey.keyN);
      expect(find.text('Save').hitTestable(), findsOneWidget);
      await app.capture(tester, 'new-small');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await shortcut(tester, LogicalKeyboardKey.digit2, alt: true);
      await tester.ensureVisible(find.text('Build options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Build options'));
      await tester.pumpAndSettle();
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
      await tester.pumpAndSettle();
      await app.capture(tester, 'minimum-config');
      await shortcut(tester, LogicalKeyboardKey.keyF);
      tester.testTextInput.enterText('player');
      await tester.pumpAndSettle();
      expect(find.text('PlayerLimit'), findsOneWidget);
      await shortcut(tester, LogicalKeyboardKey.digit4, alt: true);
      await shortcut(tester, LogicalKeyboardKey.digit5, alt: true);
      await shortcut(tester, LogicalKeyboardKey.digit6, alt: true);
      await tester.tap(find.widgetWithText(ArcaneSegment, 'MySQL'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Start MySQL').hitTestable(), findsOneWidget);
      for (final width in [
        720.0,
        810.0,
        1020.0,
        1160.0,
        1440.0,
        1530.0,
        1680.0,
        480.0,
      ]) {
        tester.view.physicalSize = Size(width, width == 480 ? 400 : 770);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Width $width');
      }
      await shortcut(tester, LogicalKeyboardKey.keyI);
      expect(find.text('Search instances'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
