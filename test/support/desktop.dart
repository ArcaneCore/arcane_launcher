import 'dart:io';
import 'dart:ui' as ui;

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/di.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/main.dart';
import 'package:arcane_launcher/schema/application.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/util/process_util.dart';
import 'package:arcane_launcher/util/shared_preference_util.dart';
import 'package:arcane_launcher/view_model/application_view_model.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:path/path.dart' as p;

import 'fake_services.dart';

const preview = bool.fromEnvironment('ARCANE_PREVIEW');

Future<void> desktopFonts() async {
  final fonts = Platform.isWindows
      ? {
          'Segoe UI': [
            for (final name in ['segoeui.ttf', 'seguisb.ttf', 'segoeuib.ttf'])
              p.join(Platform.environment['SystemRoot']!, 'Fonts', name),
          ],
          'Georgia': [
            for (final name in ['georgia.ttf', 'georgiab.ttf'])
              p.join(Platform.environment['SystemRoot']!, 'Fonts', name),
          ],
          'Consolas': [
            p.join(Platform.environment['SystemRoot']!, 'Fonts', 'consola.ttf'),
          ],
          'Microsoft YaHei UI': [
            p.join(Platform.environment['SystemRoot']!, 'Fonts', 'msyh.ttc'),
          ],
        }
      : Platform.isMacOS
      ? {
          'Segoe UI': ['/System/Library/Fonts/Helvetica.ttc'],
          'Georgia': [
            '/System/Library/Fonts/Supplemental/Georgia.ttf',
            '/System/Library/Fonts/Supplemental/Georgia Bold.ttf',
          ],
          'Consolas': ['/System/Library/Fonts/SFNSMono.ttf'],
        }
      : const <String, List<String>>{};
  for (final entry in fonts.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      final file = File(path);
      if (file.existsSync()) {
        loader.addFont(file.readAsBytes().then((b) => ByteData.sublistView(b)));
      }
    }
    await loader.load();
  }
  for (final (name, asset) in [
    (
      'packages/lucide_icons_flutter/Lucide',
      'packages/lucide_icons_flutter/assets/lucide.ttf',
    ),
  ]) {
    await (FontLoader(name)..addFont(rootBundle.load(asset))).load();
  }
}

class _Stub implements Process {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class RecordingPrograms extends ProcessUtil {
  final launched = <String>[];
  @override
  Future<Process> startHidden(String name, {List<String>? arguments}) async {
    launched.add(name);
    return _Stub();
  }
}

class DesktopFixture {
  final root = Directory(
    Directory.systemTemp.resolveSymbolicLinksSync(),
  ).createTempSync('Arcane UI ');
  final platform = FakeServices();
  final programs = RecordingPrograms();
  final boundary = GlobalKey();
  final get = GetIt.instance;
  ServerViewModel get servers => get<ServerViewModel>();
  ApplicationViewModel get apps => get<ApplicationViewModel>();

  DesktopFixture() {
    Di.instance.ensureInitialized(
      paths: PortablePaths(root.path),
      processes: programs,
      platform: platform,
      preferences: SharedPreferenceUtil(roamingDirectory: root.path),
    );
  }

  Future<void> register({
    String name = 'Frosthold',
    bool source = false,
    int offset = 0,
  }) async {
    final dir = Directory(p.join(root.path, 'instance$offset'))..createSync();
    String file(String path, [String value = '']) =>
        (File(p.join(dir.path, path))..writeAsStringSync(value)).path;
    final code = Directory(p.join(dir.path, 'code'))..createSync();
    if (source) {
      File(p.join(code.path, 'CMakeLists.txt'))
          .writeAsStringSync('project(AzerothCore)');
    }
    await servers.store(
      ServerEntity(
        name: name,
        root: dir.path,
        version: '3.3.5a',
        adapter: 'azerothcore',
        mode: source ? InstanceMode.source : InstanceMode.prebuilt,
        sourcePath: source ? code.path : '',
        buildPath: p.join(dir.path, 'build'),
        mysqldPath: file('mysqld.exe'),
        mysqlPort: 3306 + offset,
        mysqlData: dir.path,
        worldServerPath: file('worldserver.exe'),
        worldPort: 8085 + offset,
        worldServerConfig: file(
          'worldserver.conf',
          'RealmID = 1\nPlayerLimit = 500\nDataDir = "data$offset"\n',
        ),
        authServerPath: file('authserver.exe'),
        authPort: 3724 + offset,
        authServerConfig: file('authserver.conf', 'MaxPingTime = 30\n'),
        clientPath: file('Wow.exe'),
      ),
    );
  }

  Future<void> tools() async {
    for (final tool in ['Database client', 'Map viewer', 'Config editor']) {
      final path = File(p.join(root.path, '$tool.exe'))..createSync();
      await apps.store(ApplicationEntity(name: tool, path: path.path));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1440, 1000),
    double ratio = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(key: boundary, child: const ArcaneLauncher()),
    );
    await tester.runAsync(() async {
      final context = tester.element(find.byType(CupertinoApp).first);
      await precacheImage(const AssetImage('asset/frost.png'), context);
      if (!context.mounted) return;
      await precacheImage(const AssetImage('asset/gateway.png'), context);
    });
    await tester.pumpAndSettle();
  }

  Future<void> capture(
    WidgetTester tester,
    String name, {
    double? ratio,
  }) async {
    if (!preview) return;
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await render.toImage(
        pixelRatio: ratio ?? tester.view.devicePixelRatio,
      );
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      const output = String.fromEnvironment(
        'ARCANE_PREVIEW_DIR',
        defaultValue: 'build/phase3',
      );
      await Directory(output).create(recursive: true);
      await File('$output/$name.png').writeAsBytes(bytes.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> dispose() async {
    await get.reset();
    platform.dispose();
    await root.delete(recursive: true);
  }
}

Finder byLabel(String label) => find.byWidgetPredicate(
  (w) =>
      (w is Pressable && w.semanticLabel == label) ||
      (w is Icon && w.semanticLabel == label),
);

Future<void> openSection(
  WidgetTester tester,
  LauncherSection section, {
  bool settle = true,
}) async {
  final title = section.title(GetIt.instance<ServerViewModel>().activeServer);
  final iconTab = find.byWidgetPredicate(
    (w) => w is Icon && w.icon == section.icon && w.semanticLabel == title,
  );
  final target = iconTab.evaluate().isNotEmpty
      ? iconTab.first
      : find.widgetWithText(Pressable, title).first;
  await tester.tap(target);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> sendKeyCombo(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool alt = false,
  bool settle = true,
}) async {
  final modifier = alt
      ? LogicalKeyboardKey.altLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(modifier);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

/// File reads leave the test's fake clock. Allow real completions to interleave
/// with scheduled animation frames without waiting for an indeterminate spinner.
Future<void> until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 100 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 30));
  }
  expect(ready(), isTrue);
  await tester.pump();
}
