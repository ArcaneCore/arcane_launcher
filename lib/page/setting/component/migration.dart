import 'dart:io';

import 'package:arcane_launcher/feature/catalog/catalog_manager.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/recovery/portability.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/migration_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/menu.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:arcane_launcher/widget/tag.dart';
import 'package:file_picker/file_picker.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:signals/signals_flutter.dart';

void showPortablePaths(BuildContext context) {
  showPanel<void>(
    context: context,
    builder: (context) => ReviewPanel(
      title: const Text('Portable paths'),
      width: 660,
      content: const SizedBox(
        width: 580,
        child: SingleChildScrollView(child: PortablePathsView()),
      ),
      actions: [
        ArcaneButton(
          tone: ButtonTone.quiet,
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

class PortablePathsView extends StatelessWidget {
  const PortablePathsView({super.key});

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      final vm = GetIt.instance<MigrationViewModel>();
      final paths = vm.repository.paths;
      final entries =
          <({String label, String path, bool external, bool missing})>[];
      void check(String label, String path) {
        if (path.isEmpty) return;
        final external = paths.isExternal(path);
        final missing =
            FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound;
        if (external || missing) {
          entries.add((
            label: label,
            path: path,
            external: external,
            missing: missing,
          ));
        }
      }

      for (final server in vm.servers.servers) {
        check(server.name, server.root);
        for (final entry in server.paths.entries) {
          check(
            '${server.name} · ${entry.key.replaceAll('_', ' ')}',
            entry.value,
          );
        }
      }
      for (final app in vm.apps.applications) {
        check('Apps · ${app.name}', app.path);
      }
      for (final source in GetIt.instance<CatalogManager>().sources) {
        if (p.isAbsolute(source.address)) {
          check('Catalog · ${source.id}', source.address);
        }
      }
      final environment = GetIt.instance<EnvironmentManager>();
      for (final (id, name) in [
        (EnvironmentManager.shared, 'Shared environment'),
        for (final server in vm.servers.servers) (server.id!, server.name),
      ]) {
        for (final component in Component.values) {
          final label = '$name · ${component.title}';
          final preferred = environment.preference(id, component);
          check('$label · Preferred', preferred);
          final result = environment.result(id, component);
          if (result != null && result.ready && result.path != preferred) {
            check('$label · Last check', result.path);
          }
        }
      }
      final warning = environment.warning;
      final checks = [
        for (final server in vm.servers.servers)
          for (final issue in moveWarnings(server, paths))
            '${server.name} · $issue',
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DetailRow('Launcher folder', paths.root, mono: true),
          if (vm.store.readOnlyReason != null)
            Notice(vm.store.readOnlyReason!),
          const SizedBox(height: 12),
          if (warning != null) Notice(warning),
          for (final issue in checks) Notice(issue),
          if (entries.isEmpty && warning == null && checks.isEmpty)
            const Text(
              'All configured paths are present and inside the launcher folder.',
            ),
          if (entries.isNotEmpty) ...[
            const Text(
              'Review external or missing paths before moving. Use Settings or External tools to rebind them.',
            ),
            for (final entry in entries) ...[
              const Hairline(height: 20),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        entry.label,
                        style: Arcane.of(context).textTheme.titleSmall,
                      ),
                      if (entry.external) const ArcaneTag(label: 'External'),
                      if (entry.missing)
                        ArcaneTag(
                          label: 'Missing',
                          color: Arcane.of(context).colorScheme.error,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  CopyText(
                    entry.path,
                    style: Arcane.code.copyWith(
                      color: Arcane.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      );
    },
  );
}

/// Show a preview on first launch. Users whose old shortcut had a different
/// working directory can choose it explicitly from Settings.
class PortableNotice extends StatefulWidget {
  const PortableNotice({super.key});

  @override
  State<PortableNotice> createState() => _PortableNoticeState();
}

class _PortableNoticeState extends State<PortableNotice> {
  @override
  void initState() {
    super.initState();
    final store = GetIt.instance<YamlStore>();
    if (store.readOnlyReason != null ||
        store.exists(YamlStore.index) ||
        store.exists(YamlStore.settings)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showMigration(context, automatic: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final error = GetIt.instance<YamlStore>().readOnlyReason;
    if (error == null) return const SizedBox.shrink();
    const color = Arcane.gold;
    return ColoredBox(
      color: const Color(0xb50b182b),
      child: ActionRow(
        contentPadding: const EdgeInsets.symmetric(horizontal: 18),
        leading: Icon(LucideIcons.triangleAlert, color: color),
        trailing: Icon(LucideIcons.chevronRight, size: 16, color: color),
        title: Text(
          error,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: color),
        ),
        onTap: () => showPanel<void>(
          context: context,
          builder: (context) => ReviewPanel(
            title: const Text('Storage details'),
            content: SingleChildScrollView(child: CopyText(error)),
            actions: [
              ArcaneButton(
                tone: ButtonTone.quiet,
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showMigration(
  BuildContext context, {
  bool automatic = false,
}) async {
  final vm = GetIt.instance<MigrationViewModel>();
  await runAction(context, () async {
    final dir = automatic
        ? vm.store.paths.root
        : await FilePicker.platform.getDirectoryPath();
    if (dir == null) return;
    final plan = await vm.preview(dir);
    if (!context.mounted) return;
    if (plan == null) {
      if (!automatic) throw StateError('No legacy records found in $dir.');
      return;
    }
    final all = [...vm.servers.servers, ...plan.servers];
    await showPanel<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => ReviewPanel(
          title: const Text('Import legacy settings'),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DetailRow('Import from', plan.directory, mono: true),
                  const SizedBox(height: 8),
                  const Text(
                    'Original YAML files and system preferences will be kept.',
                  ),
                  const Hairline(height: 24),
                  if (plan.theme != null)
                    Text(
                      'Theme · ${plan.theme!.darkMode ? "Dark" : "Light"} · #${plan.theme!.color.toRadixString(16)}',
                    ),
                  for (final s in plan.servers) ...[
                    const SizedBox(height: 12),
                    Text(
                      '${s.name} · ${s.realmList}',
                      style: Arcane.of(context).textTheme.titleSmall,
                    ),
                    CopyText(
                      s.root.isEmpty ? s.clientPath : s.root,
                      style: Arcane.code,
                    ),
                    for (final path in s.paths.values.toSet())
                      if (path.isNotEmpty &&
                          vm.repository.paths.isExternal(path))
                        Text('External · $path'),
                  ],
                  for (final app in plan.apps)
                    DetailRow(app.name, app.path, mono: true),
                  for (final warning in plan.warnings) Notice(warning),
                  if (all.isNotEmpty)
                    ArcaneSelect<String>(
                      placeholder: 'Select the default instance',
                      value: plan.activeId,
                      options: {for (final s in all) s.id!: s.name},
                      onChanged: (id) => setState(() => plan.activeId = id),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            ArcaneButton(
              tone: ButtonTone.quiet,
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ArcaneButton(
              tone: ButtonTone.primary,
              onPressed: all.isNotEmpty && plan.activeId == null
                  ? null
                  : () async {
                      final saved = await runAction(
                        context,
                        () => vm.confirm(plan),
                      );
                      if (saved && context.mounted) {
                        Navigator.pop(context);
                      }
                    },
              child: const Text('Import'),
            ),
          ],
        ),
      ),
    );
  });
}
