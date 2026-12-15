import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/version_manager.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/desktop.dart';

void main() {
  late DesktopFixture app;
  setUpAll(desktopFonts);
  setUp(() => app = DesktopFixture());
  tearDown(() => app.dispose());

  testWidgets(
    'source controls are scoped, narrow layout and dismissing trust does not build',
    (tester) async {
      await tester.runAsync(() async {
        await app.register(source: true);
        await app.register(name: 'prebuilt', offset: 1);
      });
      final manager = app.get<VersionManager>();
      final source = app.servers.activeServer;
      final other = app.servers.servers.last;
      expect(() => manager.check(other.id!), throwsStateError);
      await app.open(tester, size: const Size(550, 720));
      await openSection(tester, LauncherSection.instance);
      expect(find.text('Check updates'), findsOneWidget);
      expect(find.text('Build local code'), findsOneWidget);
      expect(find.text('Review deployment'), findsNothing);
      expect(app.get<TaskQueue>().tasks, isEmpty);
      await tester.tap(find.text('Build options'));
      await tester.pumpAndSettle();
      expect(find.text('Regenerate project'), findsOneWidget);
      expect(find.text('Enable automatic preparation'), findsNothing);
      if (Platform.isWindows) {
        await tester.runAsync(() async {
          final task = manager.check(source.id!);
          await manager.queue.wait(task);
          expect(task.error, isNull);
        });
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Build local code'));
        await tester.tap(find.text('Build local code'));
        await tester.pumpAndSettle();
        expect(find.text('Review build'), findsOneWidget);
        expect(find.text(' · '), findsNothing);
        expect(find.text('Enabled modules · None'), findsOneWidget);
        await app.capture(tester, 'review-build');
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(manager.queue.tasks, hasLength(1));
      }
      await tester.runAsync(() => app.servers.activate(other));
      await tester.pumpAndSettle();
      await until(
        tester,
        () => find.text('User-supplied installation').evaluate().isNotEmpty,
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Build local code'), findsNothing);
      expect(find.text('Check updates'), findsNothing);
      expect(
        Directory(PortablePaths(source.root).inside('.arcane/staging'))
            .existsSync(),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );

  test('a stale editor cannot overwrite deployed changes or write through maintenance', () async {
    await app.register(source: true);
    final server = app.servers.activeServer;
    final vm = app.get<WorldServerViewModel>();
    final doc = (await vm.fetchConfig(server))!;
    final status = app.get<ServiceManager>();
    doc.entries.first.updateDisplayValue('78');
    final f = File(server.worldServerConfig);
    final original = f.readAsStringSync();
    f.writeAsStringSync('external');
    await expectLater(vm.storeConfig(server, doc), throwsStateError);
    expect(f.readAsStringSync(), 'external');
    f.writeAsStringSync(original);
    await status.maintenance(server, () async {
      await expectLater(vm.storeConfig(server, doc), throwsStateError);
    });
    saveJson(PortablePaths(server.root), operationFile, {
      'phase': 'validating',
    });
    await expectLater(vm.storeConfig(server, doc), throwsStateError);
    expect(f.readAsStringSync(), original);
    expect(doc.hasChanges, isTrue);
  });
}
