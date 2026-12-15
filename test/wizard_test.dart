import 'dart:io';

import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/feature/installation/checkout.dart';
import 'package:arcane_launcher/feature/installation/installation_manager.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/installation/wizard.dart';
import 'package:arcane_launcher/feature/installation/wizard_layout.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/desktop.dart';

void main() {
  setUpAll(desktopFonts);
  late DesktopFixture app;
  setUp(() => app = DesktopFixture());
  tearDown(() => app.dispose());
  Future<void> tap(WidgetTester tester, String name) async {
    final item = find.text(name).hitTestable().last;
    await tester.tap(item);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String name, String text) async {
    await tester.enterText(
      find.descendant(
        of: find.byKey(ValueKey(name)),
        matching: find.byType(EditableText),
      ),
      text,
    );
    await tester.pump();
  }

  testWidgets(
    'full-window source wizard, themes, keyboard, preflight and minimum window',
    (tester) async {
      await app.open(tester, size: const Size(1280, 720));
      await shortcut(tester, LogicalKeyboardKey.keyN);
      await app.capture(tester, 'setup');
      await tap(tester, 'Install from source');
      expect(find.byType(DesktopPanel), findsNothing);
      expect(find.text('Home'), findsNothing);
      expect(tester.getSize(find.byType(WizardLayout)), const Size(1280, 720));
      await app.capture(tester, 'source-setup');
      await tester.runAsync(
        () => app.get<SettingViewModel>().toggleBrightness(),
      );
      await tester.pumpAndSettle();
      await app.capture(tester, 'source-light');
      tester.view.physicalSize = const Size(480, 400);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(find.text('Check environment').hitTestable(), findsOneWidget);
      await app.capture(tester, 'setup-small');
      app.platform.ports[3306] = {555};
      await tap(tester, 'Check environment');
      expect(find.textContaining('3306 is in use'), findsOneWidget);
      expect(app.get<TaskQueue>().tasks, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(InstallationWizard), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'a saved build resumes at the client and never installs on preview or Escape',
    (tester) async {
      final paths = app.get<PortablePaths>();
      final plan = Setup.create(
        name: 'Frosthold',
        root: paths.inside('new'),
        source: const InstallSource(InstallSource.official, 'master'),
        ports: [3310, 3750, 8185],
      );
      final s = plan.server;
      Directory(s.root).createSync();
      final root = instanceRoot(s);
      for (final file in [
        'tools/mysqld.exe',
        'tools/mysql.exe',
        'game/Wow.exe',
      ]) {
        File(paths.inside(file)).createSync(recursive: true);
      }
      Directory(paths.inside('game/Data')).createSync();
      s.mysqldPath = paths.inside('tools/mysqld.exe');
      const id = '123456789abcdef123456789';
      saveJson(root, InstallationManager.marker, {'id': s.id});
      saveJson(root, '.arcane/staging/$id/manifest.json', {
        'instance': s.id,
        'build': id,
        'target': 'all',
        'commit': '123456789abc',
        'files': {'authserver.exe': 'sample'},
      });
      saveJson(
        paths,
        'storage/installations/${taskDigest(PortablePaths.key(s.root))}.json',
        {
          ...plan.inputs,
          'id': s.id,
          'build': id,
          'mysql': s.mysqldPath,
          'ports': plan.ports,
          'client': '',
          'hash': Candidate.read(s, id).hash,
        },
      );
      await app.open(tester);
      await tap(tester, 'Install from source');
      await tap(tester, 'Resume Frosthold');
      await tap(tester, 'Review setup');
      expect(find.textContaining('Your build is saved.'), findsWidgets);
      await enter(tester, 'client', paths.inside('game/Wow.exe'));
      await tap(tester, 'Review setup');
      expect(find.text('Confirm installation').hitTestable(), findsOneWidget);
      expect(find.text('127.0.0.1:3750'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(app.get<TaskQueue>().tasks, isEmpty);
      expect(Directory(root.inside('database')).existsSync(), isFalse);
      expect(Directory(root.inside('core')).existsSync(), isFalse);
    },
  );

  testWidgets(
    'directory report is read-only, can cancel or confirm and select the imported server',
    (tester) async {
      final root = Directory(p.join(app.root.path, '北风 · Legacy'));
      for (final name in [
        'core/worldserver.exe',
        'core/authserver.exe',
        'core/configs/authserver.conf',
        'code/CMakeLists.txt',
        'code/modules/frost/src/mod.cpp',
      ]) {
        File(p.join(root.path, name))
          ..createSync(recursive: true)
          ..writeAsStringSync('AzerothCore');
      }
      final prior = tree(root.path);
      await app.open(tester);
      for (final cancel in [true, false]) {
        await tap(tester, 'Import directory');
        await enter(tester, 'root', root.path);
        await app.capture(tester, 'directory');
        await tester.tap(find.text('Check paths'));
        await until(
          tester,
          () => find.text('Confirm import').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(find.text('Manage source'), findsOneWidget);
        await app.capture(tester, 'report');
        if (cancel) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(app.servers.servers, isEmpty);
        } else {
          await tester.tap(find.text('Confirm import'));
          await until(
            tester,
            () =>
                app.servers.servers.isNotEmpty &&
                find.byType(InstallationWizard).evaluate().isEmpty,
          );
          await tester.pumpAndSettle();
          expect(app.servers.activeServer.root, root.path);
          expect(app.servers.activeServer.mode, InstanceMode.source);
        }
        expect(tree(root.path), prior);
        expect(app.platform.children, isEmpty);
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'package report always registers prebuilt and exposes no compilation controls',
    (tester) async {
      final archive = Archive();
      for (final name in [
        'core/worldserver.exe',
        'setup.ps1',
        'code/CMakeLists.txt',
        'code/modules/sample/src/mod.cpp',
      ]) {
        archive.addFile(ArchiveFile.string(name, 'AzerothCore'));
      }
      final zip = File(p.join(app.root.path, 'server.zip'))
        ..writeAsBytesSync(ZipEncoder().encode(archive));
      final root = p.join(app.root.path, 'Local');
      await app.open(tester, size: const Size(1280, 720));
      await tap(tester, 'Local ZIP');
      await enter(tester, 'archive', zip.path);
      await enter(tester, 'root', root);
      await tester.tap(find.text('Check ZIP'));
      await until(tester, () => find.text('Extract ZIP').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await app.capture(tester, 'zip-review');
      expect(Directory(root).existsSync(), isFalse);
      await tester.tap(find.text('Extract ZIP'));
      await until(
        tester,
        () => find.text('Register package').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(find.text('Manage source'), findsNothing);
      expect(app.servers.servers, isEmpty);
      await tester.tap(find.text('Register package'));
      await until(
        tester,
        () =>
            app.servers.servers.isNotEmpty &&
            find.byType(InstallationWizard).evaluate().isEmpty,
      );
      await tester.pumpAndSettle();
      expect(app.servers.activeServer.mode, InstanceMode.prebuilt);
      expect(app.servers.activeServer.sourcePath, isEmpty);
      expect(app.get<TaskQueue>().tasks.single.operation, 'Unpack local ZIP');
      expect(app.platform.children, isEmpty);
      await shortcut(tester, LogicalKeyboardKey.digit2, alt: true);
      await until(
        tester,
        () => find.text('Detected modules').evaluate().isNotEmpty,
      );
      expect(find.text('Build options'), findsNothing);
      await tap(tester, 'Extract data');
      await app.capture(tester, 'extract');
      await tap(tester, 'Extract selected');
      expect(find.textContaining('live World'), findsOneWidget);
      await tap(tester, 'Cancel');
      expect(tester.takeException(), isNull);
    },
  );
}
