import 'dart:async';
import 'dart:io';

import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:material_ui/material_ui.dart';

String sizeLabel(int bytes) => bytes >= 1073741824
    ? '${(bytes / 1073741824).toStringAsFixed(1)} GiB'
    : '${(bytes / 1048576).toStringAsFixed(1)} MiB';

Future<void> reviewInstall(
  BuildContext context,
  EnvironmentManager manager,
  TaskRecord task, {
  File? local,
}) async {
  final def = manager.componentFor(task)!.definition;
  final accepted = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text('${task.operation} ${def.version}'),
      content: SizedBox(
        width: 550,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${task.instanceName} · Windows x64',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            SelectableText(task.instanceId),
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
              Text('${package.filename} · ${sizeLabel(package.bytes)}'),
              SelectableText(
                package == def.package && local != null
                    ? local.path
                    : package.url,
              ),
              SelectableText(
                'SHA-256  ${package.sha256}',
                style: Theme.of(context).textTheme.bodySmall,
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
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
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
    final theme = Theme.of(context);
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$status · ${task.elapsed.inMinutes}m ${task.elapsed.inSeconds % 60}s',
          style: theme.textTheme.labelLarge?.copyWith(
            color: task.error == null
                ? theme.colorScheme.primary
                : theme.colorScheme.error,
          ),
        ),
        Text(
          '${task.operation} · ${task.instanceName}',
          style: theme.textTheme.titleMedium,
        ),
        SelectableText(
          '#${task.id}  ·  ${task.instanceId}',
          style: theme.textTheme.bodySmall,
        ),
        Text(task.step),
        if (task.progress != null) ...[
          const SizedBox(height: 6),
          LinearProgressIndicator(value: task.progress),
          Text('${(task.progress! * 100).floor()}%'),
        ],
        if (task.error != null) ...[
          SelectableText(
            task.error!,
            style: TextStyle(color: theme.colorScheme.error),
          ),
          Text(
            const {
                  'Deploy candidate',
                  'Restore deployment',
                }.contains(task.operation)
                ? 'Review the operation and recovery status in Source & paths before starting services.'
                : manager.componentFor(task) == Component.msvc
                ? 'Review Visual Studio components before retrying.'
                : 'Service files are unchanged. Check the log and retry.',
          ),
        ],
        Wrap(
          spacing: 6,
          children: [
            TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  scrollable: true,
                  title: Text('${task.operation} · ${task.instanceName}'),
                  content: SizedBox(
                    width: 700,
                    child: SelectableText(
                      [
                        '${task.created} · ${task.logPath}',
                        if (task.retryOf != null) 'Retry of #${task.retryOf}',
                        if (task.lastCompleted != null)
                          'Last completed · ${task.lastCompleted}',
                        manager.queue.log(task),
                      ].join('\n'),
                      style: const TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 13,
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
              ),
              child: const Text('View log'),
            ),
            if (task.cancellable)
              TextButton(
                onPressed: () => manager.queue.cancel(task),
                child: const Text('Cancel'),
              ),
            if (manager.canRetry(task))
              TextButton(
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
