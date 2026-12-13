import 'dart:io';

import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/environment/task_tile.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:file_picker/file_picker.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals/signals_flutter.dart';

Future<void> showEnvironment(BuildContext context) {
  final manager = GetIt.instance<EnvironmentManager>();
  final id = manager.target;
  final space = manager.space;
  return showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 800),
        child: SignalBuilder(
          builder: (context) {
            final busy = manager.busy(id);
            final latest = manager.queue.tasks
                .where((t) => t.instanceId == id)
                .firstOrNull;
            final theme = Theme.of(context);
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Environment',
                          style: theme.textTheme.headlineSmall,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      Text(
                        '${manager.name(id)} · Windows x64',
                        style: theme.textTheme.titleMedium,
                      ),
                      SelectableText(
                        '${manager.store.paths.root} · ${space == null ? "Free space unknown" : "${sizeLabel(space)} free"}',
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Checks run local Git, CMake and Visual Studio tools. Only check trusted folders. Existing services do not need build tools.',
                      ),
                      if (manager.warning != null)
                        Text(
                          manager.warning!,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      if (!Platform.isWindows)
                        const Text(
                          'Detection and installation require Windows.',
                        ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: FilledButton.icon(
                            icon: const Icon(Icons.search),
                            label: const Text('Check environment'),
                            onPressed: busy || !Platform.isWindows
                                ? null
                                : () => runAction(context, () async {
                                    manager.start(id);
                                  }),
                          ),
                        ),
                      ),
                      if (latest != null)
                        ArcaneCard(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: TaskTile(
                            key: ValueKey(latest.id),
                            manager: manager,
                            task: latest,
                          ),
                        ),
                      for (final c in Component.values)
                        _ComponentRow(
                          manager: manager,
                          id: id,
                          component: c,
                          enabled: Platform.isWindows && !busy,
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

class _ComponentRow extends StatelessWidget {
  const _ComponentRow({
    required this.manager,
    required this.id,
    required this.component,
    required this.enabled,
  });
  final EnvironmentManager manager;
  final String id;
  final Component component;
  final bool enabled;

  Future<void> _install(BuildContext context, {bool local = false}) async {
    File? file;
    if (local) {
      final selected = await FilePicker.platform.pickFiles(
        dialogTitle: 'Choose ${component.definition.package.filename}',
      );
      if (selected == null || !context.mounted) return;
      file = File(selected.files.single.path!);
    }
    final task = manager.start(id, component: component, local: file);
    await reviewInstall(context, manager, task, local: file);
  }

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      final def = component.definition;
      final theme = Theme.of(context);
      final result = manager.result(id, component);
      final preferred = manager.preference(id, component);
      final packages = def.packages;
      final bytes = packages.fold<int>(0, (sum, p) => sum + p.bytes);
      return ArcaneCard(
        margin: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(component.title, style: theme.textTheme.titleMedium),
            Text(
              result == null
                  ? 'Not checked · ${component.requirement}'
                  : result.ready
                  ? 'Ready · ${result.version} · x64'
                  : result.error!,
              style: TextStyle(
                color: result == null
                    ? theme.colorScheme.onSurfaceVariant
                    : result.ready
                    ? theme.colorScheme.primary
                    : theme.colorScheme.error,
              ),
            ),
            if (preferred.isNotEmpty) SelectableText('Preferred · $preferred'),
            if (result != null && result.ready) SelectableText(result.path),
            if (result?.ready != true)
              Text(
                '${def.version} · ${sizeLabel(bytes)}${def.system ? " bootstrapper · administrator access" : " · shared"}',
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton(
                  onPressed: !enabled
                      ? null
                      : () => runAction(context, () async {
                          final dir = await FilePicker.platform.getDirectoryPath(
                            dialogTitle:
                                'Choose ${component.title} installation folder',
                          );
                          if (dir != null) {
                            await manager.choose(id, component, dir);
                          }
                        }),
                  child: const Text('Choose folder'),
                ),
                if (preferred.isNotEmpty)
                  TextButton(
                    onPressed: !enabled
                        ? null
                        : () => runAction(
                            context,
                            () => manager.choose(id, component, ''),
                          ),
                    child: const Text('Use automatic'),
                  ),
                if (result?.ready == false) ...[
                  FilledButton(
                    onPressed: !enabled
                        ? null
                        : () => runAction(context, () => _install(context)),
                    child: const Text('Review install'),
                  ),
                  TextButton(
                    onPressed: !enabled
                        ? null
                        : () => runAction(
                            context,
                            () => _install(context, local: true),
                          ),
                    child: const Text('Local package'),
                  ),
                ],
              ],
            ),
          ],
        ),
      );
    },
  );
}
