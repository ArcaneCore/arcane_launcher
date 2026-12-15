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
      width: 456,
      child: DecoratedBox(
        decoration: theme.colorScheme
            .plate(floating: true)
            .copyWith(
              borderRadius: BorderRadius.zero,
              border: Border(left: BorderSide(color: theme.colorScheme.edge)),
            ),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PanelHeading(Text('Activity')),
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
                      separatorBuilder: (_, _) =>
                          const Hairline(indent: 22, endIndent: 22),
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
                            vertical: 22,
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
                                  const Spacer(),
                                  _Elapsed(
                                    key: ValueKey(entry.id),
                                    entry: entry,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              Text(
                                entry.action,
                                style: theme.textTheme.titleLarge,
                              ),
                              const SizedBox(height: 5),
                              if (entry.status != ActivityStatus.succeeded)
                                Text(entry.step),
                              const SizedBox(height: 16),
                              Text(
                                entry.instanceName,
                                style: theme.textTheme.titleSmall,
                              ),
                              CopyText(
                                '#${entry.id}  ·  ${entry.instanceId}',
                                style: Arcane.code.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  if (target != null)
                                    ArcaneButton(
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
      style: Arcane.of(context).textTheme.bodySmall
          .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
    );
  }
}
