import 'package:arcane_launcher/di.dart';
import 'package:arcane_launcher/page/launcher/launcher.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/application_view_model.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals/signals_flutter.dart';
import 'package:window_manager/window_manager.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await WindowInitializer.ensureInitialized();
  Di.instance.ensureInitialized();
  await loadPortableState();
  runApp(const ArcaneLauncher());
}

Future<void> loadPortableState() async {
  final get = GetIt.instance;
  final store = get<YamlStore>();
  final errors = <String>[];
  for (final load in [
    store.recover,
    get<ServerViewModel>().fetch,
    get<ApplicationViewModel>().fetch,
    get<SettingViewModel>().fetch,
    store.checkWritable,
  ]) {
    try {
      await load();
    } catch (error) {
      errors.add(error.toString());
    }
  }
  if (errors.isNotEmpty) {
    store.sessionOnly = false;
    store.readOnlyReason =
        'Read-only · ${store.paths.root}\n${errors.join('\n')}';
  }
}

class ArcaneLauncher extends StatelessWidget {
  const ArcaneLauncher({super.key});

  @override
  Widget build(BuildContext context) {
    return SignalBuilder(
      builder: (context) {
        final s = GetIt.instance.get<SettingViewModel>().setting;
        return MaterialApp(
          title: 'Arcane Launcher',
          home: const LauncherPage(),
          theme: ThemeData(
            brightness: s.darkMode ? Brightness.dark : Brightness.light,
            colorSchemeSeed: Color(s.color),
            fontFamily: 'Microsoft YaHei UI',
            // Flutter's desktop default for buttons is `SystemMouseCursors.basic`
            // (arrow); match the click cursor used by the hand-built tiles.
            elevatedButtonTheme: const ElevatedButtonThemeData(
              style: ButtonStyle(mouseCursor: WidgetStateMouseCursor.clickable),
            ),
          ),
        );
      },
    );
  }
}

class WindowInitializer {
  static Future<void> ensureInitialized() async {
    await windowManager.ensureInitialized();
    const windowOptions = WindowOptions(
      center: true,
      size: Size(1440, 1000),
      title: 'Arcane Launcher',
    );
    windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }
}
