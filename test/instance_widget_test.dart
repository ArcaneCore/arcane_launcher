import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/di.dart';
import 'package:arcane_launcher/main.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/server_discovery.dart';
import 'package:arcane_launcher/util/shared_preference_util.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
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
    'cancel an import preview without changing the live selection or creating metadata',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final root = Directory(p.join(temp.path, 'new server'))..createSync();
      await get.unregister<ServerDiscovery>();
      get.registerSingleton<ServerDiscovery>(_Discovery());
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ServersPage())),
      );
      await tester.tap(find.text('Add Server'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(3), root.path);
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
      await tester.tap(find.byIcon(LucideIcons.settings));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Portable paths'));
      await tester.pumpAndSettle();
      expect(find.textContaining(temp.path), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test realm · Remote'));
      await tester.pumpAndSettle();
      expect(find.text('Client Executable'), findsOneWidget);
      expect(find.text('Server Directory'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
