import 'dart:io';

import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/dependency_installer.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/environment/package_cache.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'support/desktop.dart';

class _Missing extends WindowsToolchain {
  _Missing(super.paths);
  @override
  Future<ToolResult> find(
    Component component,
    TaskContext context, {
    String instance = '',
    String mysql = '',
    String selected = '',
  }) async => const ToolResult('', '', error: 'Missing');
}

void main() {
  late DesktopFixture app;
  setUpAll(desktopFonts);
  setUp(() async {
    app = DesktopFixture();
    final get = app.get;
    await get.unregister<EnvironmentManager>();
    final paths = get<YamlStore>().paths;
    get.registerSingleton(
      EnvironmentManager(
        get<YamlStore>(),
        app.servers,
        get<TaskQueue>(),
        DependencyInstaller(
          PackageCache(
            paths,
            download: (_, _, _) async => fail('No download expected'),
          ),
          _Missing(paths),
        ),
      ),
    );
  });
  tearDown(() => app.dispose());

  testWidgets('portable paths include missing environment preferences', (
    tester,
  ) async {
    final environment = app.get<EnvironmentManager>();
    final missing = environment.store.paths.inside('missing-cmake');
    await tester.runAsync(
      () => environment.choose(environment.target, Component.cmake, missing),
    );
    await app.open(tester);
    await openSection(tester, LauncherSection.settings);
    await tester.tap(find.text('Portable paths'));
    await tester.pumpAndSettle();
    final path = find.textContaining('missing-cmake');
    expect(path, findsOneWidget);
    final record = find.ancestor(of: path, matching: find.byType(Column)).first;
    expect(
      find.descendant(
        of: record,
        matching: find.textContaining('CMake · Preferred'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: record, matching: find.text('Missing')),
      findsOneWidget,
    );
    await app.capture(tester, 'missing-dependency');
  });

  testWidgets(
    'Settings checks the source instance and Activity retains the review target',
    (tester) async {
      await tester.runAsync(() => app.register(source: true));
      await app.open(tester);
      await openSection(tester, LauncherSection.settings);
      await tester.tap(find.text('Environment'));
      await tester.pumpAndSettle();
      expect(find.text('Frosthold · Windows x64'), findsOneWidget);
      await tester.tap(find.text('Check environment'));
      await tester.pumpAndSettle();
      expect(
        find.text('6 missing or incompatible · review Environment'),
        findsOneWidget,
      );
      await app.capture(tester, 'environment-check');
      final review = find.text('Review install').first;
      await tester.ensureVisible(review);
      await tester.tap(review);
      await tester.pumpAndSettle();
      await app.capture(tester, 'review-install');
      expect(find.textContaining('SHA-256'), findsOneWidget);
      expect(find.textContaining('MinGit-'), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final queue = app.get<TaskQueue>();
      expect(queue.tasks.first.status, TaskStatus.cancelled);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(LucideIcons.activity));
      await tester.pumpAndSettle();
      expect(find.text('Install Git · Frosthold'), findsOneWidget);
      await app.capture(tester, 'task-activity');
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(queue.tasks.first.status, TaskStatus.waitingForUser);
      expect(queue.tasks.first.retryOf, queue.tasks[1].id);
      await tester.tap(find.widgetWithText(ArcaneButton, 'Cancel').last);
      await tester.pumpAndSettle();
      expect(queue.tasks.first.status, TaskStatus.cancelled);
      await tester.tap(find.text('View log').first);
      await tester.pumpAndSettle();
      await app.capture(tester, 'task-log');
      expect(find.textContaining('logs/tasks/'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    skip: !Platform.isWindows,
  );

  testWidgets(
    'prebuilt uses shared tools only, with narrow window and no automatic checks',
    (tester) async {
      await tester.runAsync(() => app.register());
      await app.open(tester, size: const Size(720, 600), ratio: 1.5);
      await openSection(tester, LauncherSection.settings);
      await tester.ensureVisible(find.text('Environment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Environment'));
      await tester.pumpAndSettle();
      expect(find.text('Shared environment · Windows x64'), findsOneWidget);
      expect(app.get<TaskQueue>().tasks, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
