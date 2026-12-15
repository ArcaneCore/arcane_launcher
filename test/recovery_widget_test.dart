import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/recovery/recovery.dart';
import 'package:arcane_launcher/feature/recovery/recovery_panel.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:arcane_launcher/widget/switch.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/desktop.dart';

void main() {
  setUpAll(desktopFonts);
  late DesktopFixture app;
  late File world;
  late String id;
  late RecoveryManager manager;
  setUp(() async {
    app = DesktopFixture();
    await app.register();
    final s = app.servers.activeServer;
    world = File(s.worldServerConfig)
      ..writeAsStringSync('Rate.XP.Kill = 1\nToken = "p10-private"\n');
    id = s.id!;
    manager = app.get<RecoveryManager>();
  });
  tearDown(() => app.dispose());

  Future<void> tap(WidgetTester t, String text) async {
    final target = find.text(text).last;
    await t.ensureVisible(target);
    await t.pump();
    await t.tap(target);
    await t.pump();
  }

  Future<void> waitFor(WidgetTester t, String text) async {
    await until(t, () => find.textContaining(text).evaluate().isNotEmpty);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    await app.open(t, size: const Size(1280, 800));
    await openSection(t, LauncherSection.instance, settle: false);
    await until(t, () => find.text('Backups & recovery').evaluate().isNotEmpty);
    await t.pumpAndSettle();
    await tap(t, 'Backups & recovery');
    await waitFor(t, 'Restore points');
  }

  testWidgets(
    'prebuilt configuration backup, masked preview, cancel and confirm restore',
    (t) async {
      await open(t);
      expect(find.byType(RecoveryPanel), findsOneWidget);
      await tap(t, 'Back up configs');
      await waitFor(t, 'Confirm backup');
      expect(find.textContaining('p10-private'), findsNothing);
      await app.capture(t, 'recovery-create');
      await tap(t, 'Confirm backup');
      await waitFor(t, 'Restore points · 1');
      world.writeAsStringSync('Rate.XP.Kill = 3\nToken = "other-private"\n');
      Future<void> review() async {
        await t.tap(find.textContaining('Configuration  ·'));
        await t.pump();
        await waitFor(t, 'Confirm restore');
        expect(find.textContaining('p10-private'), findsNothing);
        expect(find.textContaining('other-private'), findsNothing);
        expect(find.textContaining('••••••'), findsOneWidget);
      }

      await review();
      await app.capture(t, 'recovery-restore');
      await tap(t, 'Cancel');
      await t.pumpAndSettle();
      expect(world.readAsStringSync(), contains('3'));
      await review();
      await tap(t, 'Confirm restore');
      await waitFor(t, 'Restore points · 2');
      expect(world.readAsStringSync(), contains('Rate.XP.Kill = 1'));
      expect(find.textContaining('Before restore  ·'), findsOneWidget);
      await app.capture(t, 'recovery-history');
      await tap(t, 'Move');
      await waitFor(t, 'Check portable paths');
      await app.capture(t, 'recovery-move');
      t.view.physicalSize = const Size(480, 400);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      t.platformDispatcher.textScaleFactorTestValue = 1.5;
      await t.pumpAndSettle();
      await app.capture(t, 'recovery-small');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'cleanup is opt-in, displays the exact selection and rechecks the last surviving point',
    (t) async {
      await t.runAsync(() async {
        for (var i = 0; i < 2; i++) {
          final task = manager.create(await manager.previewBackup(id));
          await manager.queue.wait(task);
          expect(task.status, TaskStatus.succeeded);
          await Future<void>.delayed(const Duration(milliseconds: 15));
        }
      });
      await open(t);
      await tap(t, 'Storage');
      await waitFor(t, 'Selective cleanup');
      expect(find.textContaining('Review cleanup'), findsNothing);
      await t.tap(find.byType(ArcaneSwitch).last);
      await t.pumpAndSettle();
      await app.capture(t, 'recovery-storage');
      await tap(t, 'Review cleanup (1)');
      await t.pumpAndSettle();
      expect(find.textContaining('Permanently delete 1'), findsOneWidget);
      await tap(t, 'Cancel');
      await t.pumpAndSettle();
      expect(await t.runAsync(() => manager.history(id)), hasLength(2));
      await tap(t, 'Review cleanup (1)');
      await t.pumpAndSettle();
      await tap(t, 'Delete selected');
      await waitFor(t, 'No eligible files');
      expect(await t.runAsync(() => manager.history(id)), hasLength(1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'interrupted P9 configuration offers an explicit recovery action',
    (t) async {
      final s = app.servers.activeServer;
      final root = PortablePaths(s.root);
      await t.runAsync(() async {
        final vm = app.get<WorldServerViewModel>();
        final doc = (await vm.fetchConfig(s))!;
        doc.entries.first.updateDisplayValue('2.5');
        await vm.storeConfig(s, doc);
        final point = (await manager.history(id)).single;
        saveJson(root, configPending, {
          'instance': id,
          'journal': 'backups/${point.folder}/changes.json',
        });
      });
      await open(t);
      expect(find.text('Back up configs'), findsNothing);
      expect(find.text('Review interrupted configuration'), findsOneWidget);
      await app.capture(t, 'recovery-pending');
      await tap(t, 'Review interrupted configuration');
      await waitFor(t, 'Confirm restore');
      await tap(t, 'Confirm restore');
      await waitFor(t, 'Restore points · 2');
      expect(fileHash(root, configPending), isNull);
      expect(world.readAsStringSync(), contains('Rate.XP.Kill = 1'));
      expect(t.takeException(), isNull);
    },
  );
}
