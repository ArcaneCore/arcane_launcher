import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/widget/config_form.dart';
import 'package:arcane_launcher/widget/switch.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/desktop.dart';

void main() {
  late DesktopFixture app;
  late File world;
  const original =
      '\uFEFF[worldserver]\r\nRate.XP.Kill = 1  # keep\n'
      'MaxPlayerLevel = 80\r\nUpdates.AutoSetup = 1\n'
      'Custom.Mode = 1\n';
  setUpAll(desktopFonts);
  setUp(() async {
    app = DesktopFixture();
    await app.register();
    world = File(app.servers.activeServer.worldServerConfig)
      ..writeAsStringSync(original);
  });
  tearDown(() => app.dispose());

  Future<void> tap(WidgetTester t, String name) async {
    final item = find.text(name).last;
    await t.ensureVisible(item);
    await t.pumpAndSettle();
    await t.tap(item);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t, {bool readOnly = false}) async {
    await app.open(t, size: const Size(1280, 800));
    await shortcut(t, LogicalKeyboardKey.digit3, alt: true, settle: false);
    await until(
      t,
      () => readOnly
          ? find.textContaining('Read-only').evaluate().isNotEmpty
          : find.byType(ConfigForm).evaluate().isNotEmpty,
    );
    await t.pumpAndSettle();
  }

  final fields = find.byType(EditableText);
  testWidgets(
    'localized form edits survive raw syntax errors, previews, cancellation and save',
    (t) async {
      await open(t);
      expect(find.byType(ArcaneSwitch), findsOneWidget);
      await t.tap(find.byType(ArcaneSwitch));
      await t.pump();
      await tap(t, 'Basic');
      await tap(t, '中文');
      expect(find.text('击杀经验倍率'), findsOneWidget);
      expect(find.text('Custom.Mode'), findsNothing);
      await t.enterText(fields.at(1), '2.5');
      await t.pump();
      expect(find.text('2 changed'), findsOneWidget);
      await app.capture(t, 'config-basic-zh');
      await tap(t, 'Full');
      await t.enterText(fields.first, '击杀');
      await t.pump();
      expect(find.text('Rate.XP.Kill'), findsOneWidget);
      expect(find.text('MaxPlayerLevel'), findsNothing);
      await tap(t, 'Source');
      expect(find.textContaining('plain text'), findsOneWidget);
      await tap(t, 'Show source');
      final expected = original
          .replaceFirst('1  #', '2.5  #')
          .replaceFirst('AutoSetup = 1', 'AutoSetup = 0');
      expect(t.widget<EditableText>(fields).controller.text, expected);
      await t.enterText(fields, '${expected}Broken line');
      await t.pumpAndSettle();
      expect(find.textContaining('L6 · Expected'), findsOneWidget);
      await app.capture(t, 'config-source-problem');
      await tap(t, 'Full');
      await shortcut(t, LogicalKeyboardKey.keyS);
      expect(find.text('Confirm save'), findsNothing);
      await tap(t, 'Source');
      await tap(t, 'Show source');
      expect(
        t.widget<EditableText>(fields).controller.text,
        endsWith('Broken line'),
      );
      await t.enterText(fields, expected);
      await t.pump();
      await tap(t, 'Full');
      await shortcut(t, LogicalKeyboardKey.keyS);
      expect(find.textContaining('1  →  2.5'), findsOneWidget);
      await app.capture(t, 'config-review');
      await tap(t, 'Keep draft');
      expect(world.readAsBytesSync(), utf8.encode(original));
      await tap(t, 'Save');
      await tap(t, 'Confirm save');
      expect(world.readAsBytesSync(), utf8.encode(expected));
      expect(find.text('No changes'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'template default, masked conflict, draft retention and explicit reload',
    (t) async {
      world.writeAsStringSync('Password = "hidden"\nRate.XP.Kill = 2.5');
      File('${world.path}.dist').writeAsStringSync('Rate.XP.Kill = 1');
      await open(t);
      expect(t.widget<EditableText>(fields.at(1)).obscureText, isTrue);
      await t.tap(find.byTooltip('Restore from .conf.dist · 1'));
      await t.pumpAndSettle();
      await tap(t, 'Save');
      expect(find.text('Defaults from worldserver.conf.dist'), findsOneWidget);
      await tap(t, 'Keep draft');
      world.writeAsStringSync('Password = "external"\nRate.XP.Kill = 5');
      await tap(t, 'Save');
      expect(find.text('Configuration changed on disk'), findsOneWidget);
      expect(find.textContaining('external'), findsNothing);
      expect(find.textContaining('hidden'), findsNothing);
      expect(find.textContaining('Password    ••••••'), findsOneWidget);
      await app.capture(t, 'config-conflict');
      await tap(t, 'Keep draft');
      expect(find.text('1 changed'), findsOneWidget);
      await tap(t, 'Save');
      await t.tap(find.text('Discard and reload'));
      await until(t, () => find.text('5').evaluate().isNotEmpty);
      await t.pumpAndSettle();
      expect(find.text('5'), findsOneWidget);
      expect(find.text('No changes'), findsOneWidget);
      expect(world.readAsStringSync(), contains('external'));
    },
  );

  testWidgets(
    'templates preview adds a new module and refreshes the active document',
    (t) async {
      File('${world.path}.dist')
          .writeAsStringSync('Rate.XP.Kill = 1\n# New option\nSnow = high\n');
      final module = File(p.join(world.parent.path, 'modules', 'winter.conf'));
      File('${module.path}.dist')
        ..createSync(recursive: true)
        ..writeAsStringSync('Winter.Enable = 1');
      await open(t);
      await tap(t, 'Templates');
      expect(find.textContaining('Add 1 key'), findsOneWidget);
      expect(find.textContaining('Create from template'), findsOneWidget);
      expect(module.existsSync(), isFalse);
      await app.capture(t, 'config-templates');
      await t.tap(find.text('Apply changes'));
      await until(
        t,
        () =>
            module.existsSync() &&
            t
                .widgetList<ConfigForm>(find.byType(ConfigForm))
                .any((form) => form.document.unique('Snow') != null),
      );
      await t.pumpAndSettle();
      expect(module.readAsStringSync(), 'Winter.Enable = 1');
      expect(world.readAsStringSync(), contains('# New option\r\nSnow = high'));
      await t.enterText(fields.first, 'snow');
      await t.pump();
      expect(find.text('Snow'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('bad UTF-8 stays read-only without echoing undecodable lines', (
    t,
  ) async {
    final bytes = [...utf8.encode('Password = hidden'), 0xff];
    world.writeAsBytesSync(bytes);
    await open(t, readOnly: true);
    expect(find.byType(ConfigForm), findsNothing);
    expect(find.textContaining('hidden'), findsNothing);
    expect(world.readAsBytesSync(), bytes);
  });
}
