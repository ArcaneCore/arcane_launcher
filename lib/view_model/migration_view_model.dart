import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/schema/application.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/schema/setting.dart';
import 'package:arcane_launcher/util/shared_preference_util.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/application_view_model.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';

class MigrationPreview {
  MigrationPreview(this.directory, this.theme, this.hasYaml);
  final String directory;
  final SettingEntity? theme;
  final bool hasYaml;
  final servers = <ServerEntity>[];
  final apps = <ApplicationEntity>[];
  final warnings = <String>[];
  String? activeId;
}

/// Preparing and dismissing the preview have no persistent side effects.
class MigrationViewModel {
  MigrationViewModel(this.servers, this.apps, this.settings, this.preferences);
  final ServerViewModel servers;
  final ApplicationViewModel apps;
  final SettingViewModel settings;
  final SharedPreferenceUtil preferences;
  InstanceRepository get repository => servers.repository;
  YamlStore get store => repository.store;

  Future<MigrationPreview?> preview(String directory) async {
    if (repository.migrated) return null;
    final legacy = YamlStore(PortablePaths(directory));
    final theme = store.exists(YamlStore.settings)
        ? null
        : await preferences.legacyTheme();
    final hasYaml =
        legacy.exists('servers.yaml') || legacy.exists('applications.yaml');
    if (!hasYaml && theme == null) {
      return null;
    }
    final plan = MigrationPreview(directory, theme, hasYaml);
    final known = [...servers.servers];
    plan.activeId = servers.activeServer.id;
    for (final row in await legacy.readList('servers.yaml')) {
      final s = ServerEntity.fromMap(row);
      if (s.id != null) s.id = 'legacy-${s.id}';
      final candidate = repository.normalize(s, legacyBase: directory);
      final key = InstanceRepository.identity(candidate);
      final match = known
          .where(
            (item) =>
                key.isNotEmpty && InstanceRepository.identity(item) == key,
          )
          .firstOrNull;
      if (match != null) {
        if (s.active) plan.activeId ??= match.id;
        plan.warnings.add(
          '${s.name} shares a directory with ${match.name}. Keeping one registration.',
        );
        continue;
      }
      if (known.any((item) => item.id == candidate.id)) {
        plan.warnings.add('${s.name} has a duplicate ID. Assigning a new ID.');
        candidate.id = InstanceRepository.newId();
      }
      YamlStore.profile(candidate.id!);
      if (s.active) plan.activeId ??= candidate.id;
      plan.servers.add(candidate);
      known.add(candidate);
    }
    final shortcuts = [...apps.applications];
    for (final row in await legacy.readList('applications.yaml')) {
      final app = ApplicationEntity.fromMap(row);
      app.path = legacy.paths.resolve(app.path);
      if (app.path.isNotEmpty &&
          shortcuts.any(
            (a) =>
                a.path.isNotEmpty &&
                PortablePaths.key(a.path) == PortablePaths.key(app.path),
          )) {
        plan.warnings.add('${app.name} already has a shortcut.');
        continue;
      }
      if (app.id == null || shortcuts.any((a) => a.id == app.id)) {
        app.id = ApplicationViewModel.nextId(shortcuts);
      }
      shortcuts.add(app);
      plan.apps.add(app);
    }
    return plan;
  }

  Future<void> confirm(MigrationPreview plan) async {
    if (repository.migrated) return;
    final all = [
      for (final item in [...servers.servers, ...plan.servers])
        item.copyWith(active: item.id == plan.activeId),
    ];
    if (all.isNotEmpty && !all.any((s) => s.active)) {
      throw StateError('Select the default instance first.');
    }
    await repository.save(
      all,
      changed: plan.servers,
      migrating: plan.hasYaml,
      extra: {
        if (!store.exists(YamlStore.settings))
          YamlStore.settings: {
            'schema_version': 1,
            ...(plan.theme ?? settings.setting).toMap(),
          },
        YamlStore.applications: apps.document([
          ...apps.applications,
          ...plan.apps,
        ]),
      },
    );
    await Future.wait([servers.fetch(), apps.fetch(), settings.fetch()]);
  }
}
