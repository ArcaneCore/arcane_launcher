import 'dart:io';

import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:arcane_launcher/view_model/migration_view_model.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:file_picker/file_picker.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

void showPortablePaths(BuildContext context) {
  final vm = GetIt.instance<MigrationViewModel>();
  final paths = vm.repository.paths;
  final entries = <String>[];
  void check(String label, String path) {
    if (path.isEmpty) return;
    final external = paths.isExternal(path);
    final missing =
        FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound;
    if (external || missing) {
      entries.add(
        [
          label,
          if (external) 'External',
          if (missing) 'Missing',
          path,
        ].join(' · '),
      );
    }
  }

  for (final server in vm.servers.servers) {
    check(server.name, server.root);
    for (final entry in server.paths.entries) {
      check('${server.name} · ${entry.key.replaceAll('_', ' ')}', entry.value);
    }
  }
  for (final app in vm.apps.applications) {
    check('Apps · ${app.name}', app.path);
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
  if (environment.warning case final warning?) entries.add(warning);
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Portable paths'),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: SelectableText(
            [
              paths.root,
              if (vm.store.readOnlyReason != null) vm.store.readOnlyReason!,
              if (entries.isEmpty)
                'All configured paths are present and inside the launcher folder.'
              else
                'Review external or missing paths before moving. Use Settings or External tools to rebind them.',
              ...entries,
            ].join('\n\n'),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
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
    return ListTile(
      leading: const Icon(Icons.warning_amber),
      title: Text(error, maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          content: SingleChildScrollView(child: SelectableText(error)),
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
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Import legacy settings'),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(plan.directory),
                  const Text(
                    'Original YAML files and system preferences will be kept.',
                  ),
                  const Divider(),
                  if (plan.theme != null)
                    Text(
                      'Theme · ${plan.theme!.darkMode ? "Dark" : "Light"} · #${plan.theme!.color.toRadixString(16)}',
                    ),
                  for (final s in plan.servers) ...[
                    Text('${s.name} · ${s.realmList}'),
                    SelectableText(s.root.isEmpty ? s.clientPath : s.root),
                    for (final path in s.paths.values.toSet())
                      if (path.isNotEmpty &&
                          vm.repository.paths.isExternal(path))
                        Text('External · $path'),
                  ],
                  for (final app in plan.apps)
                    Text('${app.name} · ${app.path}'),
                  for (final warning in plan.warnings) Text(warning),
                  if (all.isNotEmpty)
                    DropdownButton<String>(
                      isExpanded: true,
                      hint: const Text('Select the default instance'),
                      value: plan.activeId,
                      items: [
                        for (final s in all)
                          DropdownMenuItem(
                            value: s.id,
                            child: Text(
                              s.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (id) => setState(() => plan.activeId = id),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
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
