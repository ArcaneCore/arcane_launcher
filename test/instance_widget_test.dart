import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/di.dart';
import 'package:arcane_launcher/main.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/util/server_discovery.dart';
import 'package:arcane_launcher/util/shared_preference_util.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/log_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

class _Discovery extends ServerDiscovery {
  @override
  Future<ServerDiscoveryResult> discover({
    required String serverDir,
    required String clientDir,
    ServerEntity? mapped,
    Map<String, String> selected = const {},
    Iterable<String> otherRoots = const [],
  }) async {
    return ServerDiscoveryResult(
      ServerEntity(
        root: serverDir,
        name: 'Detected',
        worldServerPath: p.join(serverDir, 'worldserver.exe'),
      ),
    );
  }
}

void main() {
  final get = GetIt.instance;
  late Directory temp;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('Arcane widgets ');
    Di.instance.ensureInitialized(
      paths: PortablePaths(temp.path),
      preferences: SharedPreferenceUtil(roamingDirectory: temp.path),
    );
  });

  tearDown(() async {
    await get.reset();
    temp.deleteSync(recursive: true);
  });

  testWidgets(
    'paused logs stay put and never follow selection into another instance',
    (tester) async {
      Future<void> panel(String id, String line) => tester.pumpWidget(
        DesktopApp(
          home: SizedBox.expand(
            child: ArcaneLogView(
              key: ValueKey(id),
              watermark: 'World',
              logs: [line],
            ),
          ),
        ),
      );
      await panel('a', 'first');
      await tester.tap(find.byTooltip('Pause log'));
      await panel('a', 'second');
      expect(find.text('first'), findsOneWidget);
      await tester.tap(find.byTooltip('Jump to latest'));
      await tester.pump();
      expect(find.text('second'), findsOneWidget);
      await tester.tap(find.byTooltip('Pause log'));
      await panel('b', 'another instance');
      expect(find.text('second'), findsNothing);
      expect(find.text('another instance'), findsOneWidget);
    },
  );

  testWidgets('scrolling back freezes a long log until Jump to latest', (
    tester,
  ) async {
    Future<void> panel(int start) => tester.pumpWidget(
      DesktopApp(
        home: SizedBox.expand(
          child: ArcaneLogView(
            watermark: 'World',
            logs: List.generate(500, (i) => 'line ${i + start}'),
            live: true,
          ),
        ),
      ),
    );
    await panel(0);
    expect(find.text('line 499'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Jump to latest'), findsOneWidget);
    final visible = find.textContaining('line ').hitTestable().first;
    final before = tester.widget<Text>(visible).data;
    final position = tester.getTopLeft(visible);
    await panel(500);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(visible).data, before);
    expect(tester.getTopLeft(visible), position);
    await tester.tap(find.byTooltip('Jump to latest'));
    await tester.pumpAndSettle();
    expect(find.text('line 999'), findsOneWidget);
    expect(find.text(before!), findsNothing);
  });

  testWidgets(
    'cancel an import preview without changing the live selection or creating metadata',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final root = Directory(p.join(temp.path, 'new server'))..createSync();
      await get.unregister<ServerDiscovery>();
      get.registerSingleton<ServerDiscovery>(_Discovery());
      await tester.pumpWidget(
        const DesktopApp(home: SizedBox.expand(child: ServersPage())),
      );
      await tester.tap(find.text('Add instance'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enter paths manually'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).at(3), root.path);
      await tester.pump(const Duration(milliseconds: 401));
      await tester.pumpAndSettle();
      expect(find.text('Detected'), findsOneWidget);
      expect(find.text('generic · prebuilt'), findsOneWidget);
      await tester.tap(find.byIcon(LucideIcons.x));
      await tester.pumpAndSettle();
      expect(get<ServerViewModel>().servers, isEmpty);
      expect(get<YamlStore>().exists(YamlStore.index), isFalse);
      expect(root.listSync(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop home displays the persisted selection and settings open the correct editor',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await get<ServerViewModel>().store(
          ServerEntity(name: 'Test realm', local: false),
        );
        await loadPortableState();
      });
      await tester.pumpWidget(const ArcaneLauncher());
      await tester.pumpAndSettle();
      expect(find.text('Test realm'), findsOneWidget);
      await tester.tap(find.text('Switch instance'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Pressable, 'Test realm'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(LucideIcons.settings));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Portable paths'));
      await tester.pumpAndSettle();
      expect(find.textContaining(temp.path), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Instances'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test realm · Remote'));
      await tester.pumpAndSettle();
      expect(find.text('Client Executable'), findsOneWidget);
      expect(find.text('Server Directory'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
