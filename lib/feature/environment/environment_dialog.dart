import 'dart:io';

import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/environment/task_tile.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:file_picker/file_picker.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

class EnvironmentView extends StatefulWidget {
  const EnvironmentView({super.key});

  @override
  State<EnvironmentView> createState() => _EnvironmentViewState();
}

class _EnvironmentViewState extends State<EnvironmentView> {
  final manager = GetIt.instance<EnvironmentManager>();
  late final int? space = manager.space;

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      final id = manager.target;
      final busy = manager.busy(id);
      final latest = manager.queue.tasks
          .where((t) => t.instanceId == id)
          .firstOrNull;
      final theme = Arcane.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${manager.name(id)} · Windows x64',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          CopyText(
            '${manager.store.paths.root} · ${space == null ? "Free space unknown" : "${sizeLabel(space!)} free"}',
            style: Arcane.code.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Checks run local Git, CMake and Visual Studio tools. Only check trusted folders. Existing services do not need build tools.',
            style: theme.textTheme.bodyMedium,
          ),
          if (manager.warning != null) Notice(manager.warning!, error: true),
          if (!Platform.isWindows) ...[
            const SizedBox(height: 6),
            Text(
              'Detection and installation require Windows.',
              style: theme.textTheme.bodySmall,
            ),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: ArcaneButton(
                tone: ButtonTone.primary,
                onPressed: busy || !Platform.isWindows
                    ? null
                    : () => runAction(context, () async {
                        manager.start(id);
                      }),
                child: const Text('Check environment'),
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
          for (final c in Component.values) ...[
            if (c != Component.values.first) const Hairline(),
            EnvironmentComponentRow(
              manager: manager,
              id: id,
              component: c,
              enabled: Platform.isWindows && !busy,
            ),
          ],
          const SizedBox(height: 6),
        ],
      );
    },
  );
}

class EnvironmentComponentRow extends StatelessWidget {
  const EnvironmentComponentRow({
    super.key,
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
      final theme = Arcane.of(context);
      final result = manager.result(id, component);
      final preferred = manager.preference(id, component);
      final packages = def.packages;
      final bytes = packages.fold<int>(0, (sum, p) => sum + p.bytes);
      final details = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                result == null
                    ? LucideIcons.circleMinus
                    : result.ready
                    ? LucideIcons.circleCheck
                    : LucideIcons.circleAlert,
                size: 18,
                color: result == null
                    ? theme.colorScheme.onSurfaceVariant
                    : result.ready
                    ? Arcane.positive(theme.colorScheme)
                    : theme.colorScheme.error,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  component.title,
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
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
                  ? Arcane.positive(theme.colorScheme)
                  : theme.colorScheme.error,
            ),
          ),
          if (preferred.isNotEmpty) CopyText('Preferred · $preferred'),
          if (result != null && result.ready)
            CopyText(result.path, style: Arcane.code),
          if (result?.ready != true)
            Text(
              '${def.version} · ${sizeLabel(bytes)}${def.system ? " bootstrapper · administrator access" : " · shared"}',
              style: theme.textTheme.bodySmall,
            ),
        ],
      );
      final actions = Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          ArcaneButton(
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
            ArcaneButton(
              tone: ButtonTone.quiet,
              onPressed: !enabled
                  ? null
                  : () => runAction(
                      context,
                      () => manager.choose(id, component, ''),
                    ),
              child: const Text('Use automatic'),
            ),
          if (result?.ready == false) ...[
            ArcaneButton(
              tone: ButtonTone.primary,
              onPressed: !enabled
                  ? null
                  : () => runAction(context, () => _install(context)),
              child: const Text('Review install'),
            ),
            ArcaneButton(
              tone: ButtonTone.quiet,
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
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth < MediaQuery.textScalerOf(context).scale(560) ||
                preferred.isNotEmpty ||
                result?.ready == false) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [details, const SizedBox(height: 10), actions],
              );
            }
            return Row(
              children: [
                Expanded(child: details),
                const SizedBox(width: 16),
                actions,
              ],
            );
          },
        ),
      );
    },
  );
}
