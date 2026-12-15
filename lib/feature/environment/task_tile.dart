import 'dart:async';
import 'dart:io';

import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:arcane_launcher/widget/tag.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

String sizeLabel(int bytes) => bytes >= 1073741824
    ? '${(bytes / 1073741824).toStringAsFixed(1)} GiB'
    : '${(bytes / 1048576).toStringAsFixed(1)} MiB';

Future<void> reviewInstall(
  BuildContext context,
  EnvironmentManager manager,
  TaskRecord task, {
  File? local,
  Dependency? catalogPackage,
}) async {
  final def = catalogPackage ?? manager.componentFor(task)!.definition;
  final accepted = await showPanel<bool>(
    context: context,
    builder: (context) => ReviewPanel(
      scrollable: true,
      width: 680,
      title: Text('${task.operation} ${def.version}'),
      content: SizedBox(
        width: 550,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${task.instanceName} · Windows x64',
              style: Arcane.of(context).textTheme.titleMedium,
            ),
            CopyText(task.instanceId, style: Arcane.code),
            if (catalogPackage != null)
              const Notice(
                'Verify this publisher and digest independently. Installation may run tools with your permissions. Select the installed folder separately in Environment.',
              ),
            const Hairline(height: 20),
            const SizedBox(height: 12),
            Text(
              def.system
                  ? 'This opens the Microsoft system installer with administrator access. Review the C++ workload, MSVC, MSBuild, Windows SDK, disk space and possible restart in that window. Cancel there once started.'
                  : 'Install a shared copy in ${def.location}. Up to ${def.spaceMiB} MiB of free space required. Service files and databases stay unchanged.',
            ),
            if (def.type == PackageType.inno)
              const Text('Arcane runs verified innoextract to unpack Boost.'),
            if (def.type == PackageType.inno && local != null)
              const Text(
                'For offline use, place innoextract-1.9-windows.zip next to the local package. Otherwise Arcane checks the cache and downloads it if needed.',
              ),
            for (final package in def.packages) ...[
              const SizedBox(height: 12),
              Text(
                '${package.filename} · ${sizeLabel(package.bytes)}',
                style: Arcane.of(context).textTheme.titleSmall,
              ),
              CopyText(
                package == def.package && local != null
                    ? local.path
                    : package.url,
              ),
              CopyText(
                'SHA-256  ${package.sha256}',
                style: Arcane.code.copyWith(
                  color: Arcane.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'Verified cached files are reused. Review progress in Activity.',
            ),
          ],
        ),
      ),
      actions: [
        ArcaneButton(
          tone: ButtonTone.quiet,
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ArcaneButton(
          tone: ButtonTone.primary,
          onPressed: () => Navigator.pop(context, true),
          child: Text(def.system ? 'Continue to installer' : 'Install'),
        ),
      ],
    ),
  );
  if (accepted == true) {
    manager.queue.approve(task);
  } else {
    manager.queue.cancel(task);
  }
}

class TaskTile extends StatefulWidget {
  const TaskTile({super.key, required this.manager, required this.task});
  final EnvironmentManager manager;
  final TaskRecord task;
  @override
  State<TaskTile> createState() => _TaskTileState();
}

class _TaskTileState extends State<TaskTile> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    if (widget.task.active) {
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!widget.task.active) timer.cancel();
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
    final task = widget.task;
    final manager = widget.manager;
    final theme = Arcane.of(context);
    final status = switch (task.status) {
      TaskStatus.queued => 'Queued',
      TaskStatus.running => 'Running',
      TaskStatus.waitingForUser => 'Waiting for confirmation',
      TaskStatus.cancelling => 'Cancelling',
      TaskStatus.cancelled => 'Cancelled',
      TaskStatus.interrupted => 'Interrupted',
      TaskStatus.succeeded => 'Completed',
      TaskStatus.failed => 'Failed',
    };
    final cs = theme.colorScheme;
    final (icon, ink) = switch (task.status) {
      TaskStatus.succeeded => (LucideIcons.circleCheck, Arcane.positive(cs)),
      TaskStatus.failed => (LucideIcons.circleAlert, cs.error),
      TaskStatus.interrupted ||
      TaskStatus.waitingForUser => (LucideIcons.clock, Arcane.caution(cs)),
      TaskStatus.cancelled => (LucideIcons.circleMinus, cs.onSurfaceVariant),
      _ => (LucideIcons.loader, cs.primary),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ArcaneTag(label: status, color: ink, icon: icon),
            Text(
              '${task.elapsed.inMinutes}m ${task.elapsed.inSeconds % 60}s',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          '${task.operation} · ${task.instanceName}',
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 5),
        CopyText(
          '#${task.id}  ·  ${task.instanceId}',
          style: Arcane.code.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        Text(task.step),
        if (task.progress != null) ...[
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: Arcane.controlRadius,
            child: ColoredBox(
              color: cs.surfaceContainerHigh,
              child: FractionallySizedBox(
                widthFactor: task.progress,
                alignment: Alignment.centerLeft,
                child: Container(height: 4, color: cs.primary),
              ),
            ),
          ),
          Text('${(task.progress! * 100).floor()}%'),
        ],
        if (task.error != null) ...[
          Notice(task.error!, error: true),
          Text(
            const {
                  'Deploy candidate',
                  'Restore deployment',
                }.contains(task.operation)
                ? 'Review the operation and recovery status in Source & paths before starting services.'
                : task.operation == 'Install new instance'
                ? 'Open the installation wizard to check saved files and resume. An initialized database is never reset.'
                : task.operation == 'Extract data' ||
                      task.operation == 'Restore extracted data'
                ? 'Check Extract data for recovery or retry. Backups stay in the instance folder.'
                : manager.componentFor(task) == Component.msvc
                ? 'Review Visual Studio components before retrying.'
                : 'Service files are unchanged. Check the log and retry.',
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 6,
          runSpacing: 8,
          children: [
            ArcaneButton(
              onPressed: () => showPanel<void>(
                context: context,
                builder: (context) => ReviewPanel(
                  scrollable: true,
                  width: 760,
                  title: Text('${task.operation} · ${task.instanceName}'),
                  content: SizedBox(
                    width: 700,
                    child: CopyText(
                      [
                        '${task.created} · ${task.logPath}',
                        if (task.retryOf != null) 'Retry of #${task.retryOf}',
                        if (task.lastCompleted != null)
                          'Last completed · ${task.lastCompleted}',
                        manager.queue.log(task),
                      ].join('\n'),
                      style: Arcane.code,
                    ),
                  ),
                  actions: [
                    ArcaneButton(
                      tone: ButtonTone.quiet,
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
              child: const Text('View log'),
            ),
            if (task.cancellable)
              ArcaneButton(
                tone: ButtonTone.quiet,
                onPressed: () => manager.queue.cancel(task),
                child: const Text('Cancel'),
              ),
            if (manager.canRetry(task))
              ArcaneButton(
                tone: ButtonTone.quiet,
                onPressed: () => runAction(context, () async {
                  final retry = manager.retry(task);
                  if (retry.status == TaskStatus.waitingForUser) {
                    await reviewInstall(context, manager, retry);
                  }
                }),
                child: const Text('Retry'),
              ),
          ],
        ),
      ],
    );
  }
}
