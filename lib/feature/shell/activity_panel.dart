import 'dart:async';

import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/environment/task_tile.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/model/service_activity.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:arcane_launcher/widget/tag.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

class ActivityPanel extends StatelessWidget {
  const ActivityPanel({super.key, required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final manager = GetIt.instance<ServiceManager>();
    final environment = GetIt.instance<EnvironmentManager>();
    final servers = GetIt.instance<ServerViewModel>();
    final theme = Arcane.of(context);
    return SizedBox(
      width: 424,
      child: ColoredBox(
        color: theme.colorScheme.surface,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PanelHeading(Text('Activity')),
              const Hairline(),
              Expanded(
                child: SignalBuilder(
                  builder: (context) {
                    final tasks = environment.queue.tasks;
                    final entries = <Object>[
                      ...manager.activity.where((e) => e.active),
                      ...tasks.where((t) => t.active),
                      ...manager.activity.where((e) => !e.active),
                      ...tasks.where((t) => !t.active),
                    ];
                    if (environment.queue.warning case final warning?) {
                      entries.insert(0, warning);
                    }
                    final instances = servers.servers;
                    if (entries.isEmpty) {
                      return const EmptyState(
                        LucideIcons.history,
                        'No activity this session',
                        message:
                            'Service actions, builds and installs appear here.',
                      );
                    }
                    return ListView.separated(
                      itemCount: entries.length,
                      separatorBuilder: (_, _) => const Hairline(),
                      itemBuilder: (context, index) {
                        final item = entries[index];
                        if (item is String) {
                          return Padding(
                            padding: const EdgeInsets.all(20),
                            child: Notice(item),
                          );
                        }
                        if (item is TaskRecord) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 16,
                              horizontal: 22,
                            ),
                            child: TaskTile(
                              key: ValueKey(item.id),
                              manager: environment,
                              task: item,
                            ),
                          );
                        }
                        final entry = item as ServiceActivity;
                        final target = instances
                            .where((s) => s.id == entry.instanceId)
                            .firstOrNull;
                        final (icon, label, color) = switch (entry.status) {
                          ActivityStatus.active => (
                            LucideIcons.loader,
                            'In progress',
                            theme.colorScheme.primary,
                          ),
                          ActivityStatus.cancelled => (
                            LucideIcons.circleMinus,
                            'Cancelled',
                            theme.colorScheme.onSurfaceVariant,
                          ),
                          ActivityStatus.failed => (
                            LucideIcons.circleAlert,
                            'Failed',
                            theme.colorScheme.error,
                          ),
                          ActivityStatus.succeeded => (
                            LucideIcons.circleCheck,
                            'Completed',
                            Arcane.positive(theme.colorScheme),
                          ),
                        };
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 16,
                            horizontal: 22,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: ArcaneTag(
                                      label: label,
                                      color: color,
                                      icon: icon,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  _Elapsed(
                                    key: ValueKey(entry.id),
                                    entry: entry,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                entry.action,
                                style: theme.textTheme.titleMedium,
                              ),
                              if (entry.status != ActivityStatus.succeeded)
                                Text(entry.step),
                              const SizedBox(height: 6),
                              Text(
                                entry.instanceName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              CopyText(
                                '#${entry.id}  ·  ${entry.instanceId}',
                                style: Arcane.code.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              Wrap(
                                spacing: 8,
                                children: [
                                  if (target != null)
                                    ArcaneButton(
                                      tone: ButtonTone.quiet,
                                      onPressed: () async {
                                        if (!target.active &&
                                            !await runAction(
                                              context,
                                              () => servers.activate(target),
                                            )) {
                                          return;
                                        }
                                        if (!context.mounted) return;
                                        Navigator.pop(context);
                                        onOpen();
                                      },
                                      child: const Text('View instance'),
                                    ),
                                  if (entry.cancellable && entry.active)
                                    ArcaneButton(
                                      tone: ButtonTone.quiet,
                                      onPressed: () => manager.cancel(
                                        entry.instanceId,
                                        activityId: entry.id,
                                      ),
                                      child: const Text('Cancel startup'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Elapsed extends StatefulWidget {
  const _Elapsed({super.key, required this.entry});
  final ServiceActivity entry;
  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.entry.active) {
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!widget.entry.active) timer.cancel();
        setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = widget.entry.elapsed;
    return Text(
      "${elapsed.inMinutes}m ${elapsed.inSeconds % 60}s",
      style: Arcane.of(context).textTheme.bodySmall,
    );
  }
}
