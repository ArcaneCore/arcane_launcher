import 'dart:io';

import 'package:arcane_launcher/feature/config/fields.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/page/setting/component/licenses.dart';
import 'package:arcane_launcher/schema/setting.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/widget/config_form.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/menu.dart';
import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'support/desktop.dart';

void main() {
  setUpAll(desktopFonts);

  testWidgets('opaque panel content leaves all four rounded borders visible', (
    tester,
  ) async {
    final boundary = GlobalKey();
    await tester.pumpWidget(
      DesktopApp(
        home: Center(
          child: SizedBox.square(
            dimension: 96,
            child: RepaintBoundary(
              key: boundary,
              child: const DesktopPanel(
                child: SizedBox.expand(
                  child: ColoredBox(color: ArcanePalette.white),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final panel = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(boundary),
    );
    await tester.runAsync(() async {
      final image = await panel.toImage(pixelRatio: 4);
      addTearDown(image.dispose);
      final pixels = (await image.toByteData())!;
      int pixel(int x, int y) => pixels.getUint32(4 * (y * image.width + x));

      // At 4x, sample halfway through the stroke at 45° on each 12px corner.
      const edge = 16 * 4;
      const corner = edge + 15;
      final stroke = pixel(image.width ~/ 2, edge + 2);
      for (final x in [corner, image.width - 1 - corner]) {
        for (final y in [corner, image.height - 1 - corner]) {
          expect(pixel(x, y), stroke, reason: 'corner at ($x, $y)');
        }
      }
    });
  });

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
              fields: ConfigFields.forFile(
                ServerEntity(adapter: 'azerothcore'),
                'worldserver',
                [],
              ),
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
      await tester.tap(byLabel('Filter by section'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Pressable, 'NETWORK').last);
      await tester.pumpAndSettle();
      expect(find.text('PlayerLimit'), findsNothing);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(saves, 0);
      await tester.tap(find.text('Fix PlayerLimit'));
      await tester.pumpAndSettle();
      expect(find.text('6x'), findsOneWidget);
      await tester.enterText(find.byType(EditableText).last, '750');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(saves, 1);
      expect(doc.entries.last.value, '750');
      expect(doc.hasChanges, isFalse);
    },
  );

  testWidgets('license search preserves all shared and individual notices', (
    tester,
  ) async {
    await tester.pumpWidget(
      const DesktopApp(
        home: PackageLicenses(
          entries: [
            LicenseEntryWithLineBreaks(['first', 'second'], 'Shared terms'),
            LicenseEntryWithLineBreaks(['first'], 'Other terms'),
          ],
        ),
      ),
    );
    expect(find.text('first'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), 'fir');
    await tester.pumpAndSettle();
    expect(find.text('second'), findsNothing);
    await tester.tap(find.text('first'));
    await tester.pumpAndSettle();
    expect(find.text('first, second'), findsOneWidget);
    expect(find.text('Shared terms'), findsOneWidget);
    expect(find.text('Other terms'), findsOneWidget);
    await tester.tap(byLabel('Back to packages'));
    await tester.pumpAndSettle();
    expect(find.text('fir'), findsOneWidget);
    expect(find.text('second'), findsNothing);
  });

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
        await openSection(tester, LauncherSection.instance);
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
        await tester.tap(find.byIcon(LucideIcons.chevronsUpDown).first);
        await tester.pumpAndSettle();
        expect(find.text('雪山营地'), findsOneWidget);
        await app.capture(tester, 'picker');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await openSection(tester, LauncherSection.tools);
        await app.capture(tester, 'tools');
        await tester.tap(find.text('Add tool'));
        await tester.pumpAndSettle();
        await app.capture(tester, 'new-tool');
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await openSection(tester, LauncherSection.settings);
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
        await tester.tap(byLabel('Add instance'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Enter paths manually'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Enter paths manually'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Saving registers').hitTestable(),
          findsOneWidget,
        );
        await app.capture(tester, 'new-instance');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'secondary windows share the scene and restore the page on Escape',
      (tester) async {
        await tester.runAsync(() => app.register());
        await app.open(tester, size: const Size(1280, 800));
        Future<void> dismiss() async {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        await openSection(tester, LauncherSection.instance);
        await app.capture(tester, 'instance');
        await tester.tap(find.text('Edit instance'));
        await tester.pumpAndSettle();
        expect(find.text('Game client'), findsWidgets);
        await app.capture(tester, 'edit-instance');
        await tester.tap(find.text('Advanced'));
        await tester.pumpAndSettle();
        await app.capture(tester, 'advanced');
        await dismiss();

        await openSection(tester, LauncherSection.tools);
        expect(find.text('No tools yet'), findsOneWidget);
        await app.capture(tester, 'tools-empty');
        await tester.tap(find.text('Add tool'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Choose a program'), findsOneWidget);
        expect(tester.testTextInput.isVisible, isTrue);
        expect(find.text('Cancel').hitTestable(), findsOneWidget);
        await app.capture(tester, 'missing-program');
        await dismiss();
        expect(find.text('Add tool').hitTestable(), findsOneWidget);
        expect(app.apps.applications, isEmpty);

        await tester.tap(byLabel('Add instance'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Enter paths manually'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Enter paths manually'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.text('Enter an instance name.'), findsOneWidget);
        await app.capture(tester, 'missing-name');
        tester.testTextInput.enterText('New instance');
        await tester.pumpAndSettle();
        expect(find.text('Enter an instance name.'), findsNothing);
        await dismiss();

        await openSection(tester, LauncherSection.settings);
        expect(find.text('Keyboard shortcuts'), findsNothing);
        for (final (option, screen) in [
          ('Portable paths', 'portable-paths'),
          ('About', 'about'),
        ]) {
          await tester.tap(find.text(option));
          await tester.pumpAndSettle();
          expect(byLabel('Close').hitTestable(), findsOneWidget);
          await app.capture(tester, screen);
          if (option == 'About') {
            expect(
              tester.getRect(find.text('Licenses')).top -
                  tester.getRect(find.text('Arcane Launcher')).top,
              lessThan(200),
            );
            await tester.tap(find.text('Licenses'));
            await tester.pumpAndSettle();
            expect(find.text('Open source licenses'), findsOneWidget);
            await app.capture(tester, 'licenses');
            await dismiss();
            expect(find.text('Licenses'), findsOneWidget);
          }
          await dismiss();
          expect(find.text('Theme').hitTestable(), findsOneWidget);
        }
        await tester.tap(find.text('All colors'));
        await tester.pumpAndSettle();
        expect(byLabel('Arcane blue'), findsOneWidget);
        expect(byLabel('Arcane gold'), findsOneWidget);
        await app.capture(tester, 'accents');
        await tester.tap(find.text('Instances'));
        await tester.pumpAndSettle();
        await tester.tap(byLabel('Unregister'));
        await tester.pumpAndSettle();
        await app.capture(tester, 'unregister');
        await dismiss();
        expect(app.servers.servers, hasLength(1));
        await tester.tap(find.byIcon(LucideIcons.activity));
        await tester.pumpAndSettle();
        await app.capture(tester, 'activity-empty');
        await dismiss();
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
        await openSection(tester, LauncherSection.config, settle: false);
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
        await tester.tap(byLabel('PLAYERS'));
        await tester.pumpAndSettle();
        await app.capture(tester, 'section-picker');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('BindIP'), findsNothing);
        await tester.enterText(find.byType(EditableText).first, 'MaxPlayer');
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
      await openSection(tester, LauncherSection.instance);
      await tester.tap(byLabel('Add instance'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Enter paths manually'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enter paths manually'));
      await tester.pumpAndSettle();
      expect(find.text('Save').hitTestable(), findsOneWidget);
      await app.capture(tester, 'new-small');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Build options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Build options'));
      await tester.pumpAndSettle();
      await openSection(tester, LauncherSection.config, settle: false);
      await until(
        tester,
        () => find.text('Search settings').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      await app.capture(tester, 'minimum-config');
      await tester.enterText(find.byType(EditableText).first, 'player');
      await tester.pumpAndSettle();
      expect(find.text('PlayerLimit'), findsOneWidget);
      await openSection(tester, LauncherSection.tools);
      await openSection(tester, LauncherSection.settings);
      await openSection(tester, LauncherSection.console);
      await tester.tap(find.widgetWithText(ArcaneSegment, 'MySQL'));
      await tester.pumpAndSettle();
      expect(byLabel('Start MySQL').hitTestable(), findsOneWidget);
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
      await tester.tap(find.byIcon(LucideIcons.chevronsUpDown).first);
      await tester.pumpAndSettle();
      expect(find.text('Search instances'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
