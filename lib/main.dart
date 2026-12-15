import 'dart:io';

import 'package:arcane_launcher/di.dart';
import 'package:arcane_launcher/feature/catalog/catalog_manager.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/shell/launcher_shell.dart';
import 'package:arcane_launcher/feature/version/version_manager.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/application_view_model.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:signals/signals_flutter.dart';
import 'package:window_manager/window_manager.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await WindowInitializer.ensureInitialized();
  Di.instance.ensureInitialized();
  await loadPortableState();
  if (Platform.isWindows) {
    // The native title bar lives outside the Flutter tree. Follow the same
    // portable preference at startup and after a theme change or migration.
    const channel = MethodChannel('arcane/window');
    final settings = GetIt.instance<SettingViewModel>();
    effect(() {
      channel.invokeMethod<void>('darkTitleBar', settings.setting.darkMode);
    });
  }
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
  await get<EnvironmentManager>().load();
  await get<CatalogManager>().load();
  get<VersionManager>().start();
}

class ArcaneLauncher extends StatelessWidget {
  const ArcaneLauncher({super.key});

  @override
  Widget build(BuildContext context) {
    return SignalBuilder(
      builder: (context) {
        final s = GetIt.instance.get<SettingViewModel>().setting;
        return DesktopApp(
          title: 'Arcane Launcher',
          home: const LauncherShell(),
          theme: Arcane.theme(Color(s.color), dark: s.darkMode),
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
      minimumSize: Size(480, 400),
      title: 'Arcane Launcher',
    );
    windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }
}
