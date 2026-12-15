import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/catalog/catalog_manager.dart';
import 'package:arcane_launcher/feature/environment/dependency_installer.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/environment/package_cache.dart';
import 'package:arcane_launcher/feature/installation/installation_manager.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/feature/modules/module_manager.dart';
import 'package:arcane_launcher/feature/recovery/recovery.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/version/version_manager.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:arcane_launcher/platform/windows/windows_services.dart';
import 'package:arcane_launcher/util/process_util.dart';
import 'package:arcane_launcher/util/server_discovery.dart';
import 'package:arcane_launcher/util/shared_preference_util.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/application_view_model.dart';
import 'package:arcane_launcher/view_model/auth_server_view_model.dart';
import 'package:arcane_launcher/view_model/game_view_model.dart';
import 'package:arcane_launcher/view_model/migration_view_model.dart';
import 'package:arcane_launcher/view_model/mysqld_view_model.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:get_it/get_it.dart';

class Di {
  static final Di instance = Di._();
  Di._();

  void ensureInitialized({
    PortablePaths? paths,
    ProcessUtil? processes,
    ServicePlatform? platform,
    SharedPreferenceUtil? preferences,
  }) {
    final get = GetIt.instance;
    final root = get.registerSingleton(paths ?? PortablePaths());
    final process = get.registerSingleton(processes ?? ProcessUtil());
    final store = get.registerSingleton(YamlStore(root));
    final repository = get.registerSingleton(InstanceRepository(store));
    final servers = get.registerSingleton(ServerViewModel(repository));
    final queue = get.registerSingleton(
      TaskQueue(root),
      dispose: (q) => q.dispose(),
    );
    final environment = get.registerSingleton(
      EnvironmentManager(
        store,
        servers,
        queue,
        DependencyInstaller(PackageCache(root), WindowsToolchain(root)),
      ),
    );
    final catalog = get.registerSingleton(CatalogManager(environment));
    final apps = get.registerSingleton(ApplicationViewModel(store, process));
    final settings = get.registerSingleton(SettingViewModel(store));
    get.registerSingleton(ServerDiscovery());
    get.registerSingleton(
      MigrationViewModel(
        servers,
        apps,
        settings,
        preferences ?? SharedPreferenceUtil(),
      ),
    );
    final manager = get.registerSingleton(
      ServiceManager(
        root,
        platform ??
            (Platform.isWindows ? WindowsServices(root) : DesktopServices()),
      ),
      dispose: (manager) => manager.dispose(),
    );
    get.registerSingleton(InstallationManager(environment, manager));
    get.registerSingleton(MysqldViewModel(servers, manager));
    final versions = get.registerSingleton(
      VersionManager(environment, manager, catalog: catalog),
      dispose: (versions) => versions.dispose(),
    );
    get.registerSingleton(ModuleManager(versions));
    get.registerSingleton(
      AuthServerViewModel(servers, manager, catalog: catalog),
    );
    final editor = get.registerSingleton(
      WorldServerViewModel(servers, manager, catalog: catalog),
    );
    get.registerSingleton(
      RecoveryManager(
        servers,
        manager,
        queue,
        hasDrafts: editor.hasDrafts,
        onChange: (id) {
          editor.refreshEditors();
          versions.invalidate(id);
        },
      ),
    );
    final game = get.registerSingleton(
      GameViewModel(servers, process, manager),
    );
    servers.isBusy = (id) => game.isBusy(id) || environment.busy(id);
    servers.refreshServices = manager.refresh;
  }
}
