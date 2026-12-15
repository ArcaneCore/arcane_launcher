import 'package:arcane_launcher/feature/environment/task_tile.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/menu.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:arcane_launcher/widget/switch.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

import 'builder.dart';
import 'candidate.dart';
import 'files.dart';
import 'source.dart';
import 'version_manager.dart';

class VersionCard extends StatefulWidget {
  const VersionCard({super.key, required this.server});
  final ServerEntity server;
  @override
  State<VersionCard> createState() => _VersionCardState();
}

class _VersionCardState extends State<VersionCard> {
  final manager = GetIt.instance<VersionManager>();
  String get id => widget.server.id!;
  BuildTarget target = BuildTarget.all;
  bool rebuild = false, regenerate = false, defer = true;
  int jobs = 4, minutes = 60;
  int? revision;
  late Future<Json?> deployed;
  late Future<List<Candidate>> candidates;

  Future<bool> _confirm(String title, String action, List<String> lines) async {
    return await showPanel<bool>(
          context: context,
          builder: (context) => ReviewPanel(
            width: 690,
            title: Text(title),
            content: SizedBox(
              width: 650,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.server.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Arcane.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Flexible(
                    child: SingleChildScrollView(
                      child: CopyRegion(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              id,
                              style: Arcane.of(context).textTheme.bodySmall,
                            ),
                            Text(widget.server.root, style: Arcane.code),
                            const Hairline(height: 24),
                            for (final line in lines)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Text(line),
                              ),
                          ],
                        ),
                      ),
                    ),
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
                child: Text(action),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _build(
    SourceState state, {
    bool local = false,
    bool automatic = false,
  }) async {
    final request = BuildRequest(
      local: local,
      target: target,
      clean: rebuild,
      regenerate: regenerate,
      jobs: jobs,
    );
    state.requireBuildable(local: local);
    final origin = [
      state.core.record['repository'],
      state.core.branch,
    ].whereType<String>().where((value) => value.trim().isNotEmpty).join(' · ');
    final accept = await _confirm(
      automatic ? 'Trust automatic preparation?' : 'Review build',
      automatic ? 'Trust and enable' : 'Build candidate',
      [
        'This runs third-party source and module build logic with your user permissions. Only build trusted code.',
        if (origin.isNotEmpty) origin,
        if (widget.server.catalog != null)
          'Installed from ${widget.server.catalog!.key}. Trust applies to the checkout above. Catalog updates cannot redirect it.',
        local
            ? 'Local snapshot with current edits · ${state.content}'
            : 'Remote commit · ${state.remote}',
        if (!local) 'Local core edits are excluded. Module copies come from code/modules.',
        'Enabled modules · ${state.enabled.isEmpty ? "None" : state.enabled.join(', ')}',
        for (final entry in state.modules.entries)
          '${entry.key} · ${entry.value['source']} · ${entry.value['repository']} · ${entry.value['commit']} · ${entry.value['digest']}',
        if (automatic)
          'Follow this branch every $minutes minutes. Prepare all targets with up to $jobs jobs. ${defer ? 'Defer while services run.' : ''}'
        else
          '${target.title} · $jobs jobs · ${regenerate
              ? 'New project'
              : rebuild
              ? 'Clean first'
              : 'Incremental'}',
        'Only a separate deployment confirmation can stop services or change the installation.',
      ],
    );
    if (!mounted || !accept) return;
    if (automatic) {
      manager.automate(id, state, jobs: jobs, minutes: minutes, defer: defer);
    } else {
      manager.build(id, state, request);
    }
  }

  Future<void> _deploy(Candidate candidate) async {
    final plan = await manager.preview(id, candidate);
    if (!mounted) return;
    final db = plan.database;
    final changes = plan.changes.toList();
    final modules = candidate.manifest['modules'] as Map;
    final accepted = await _confirm('Review deployment', 'Confirm deployment', [
      candidate.label,
      'Build ${candidate.id} · ${candidate.commit}',
      'Manifest SHA-256 · ${candidate.hash}',
      if (plan.previous != null)
        'Previous deployment · ${plan.previous!['build']}',
      if (db != null) ...[
        'Stop · ${plan.running.isEmpty ? 'Currently offline' : plan.running.entries.map((e) => '${e.key} (PID ${e.value})').join(', ')}',
        'Temporarily start MySQL, Auth and World to validate. SQL may run. Restore prior service state on success.',
        'Back up the entire private MySQL directory including ${db.schemas.join(', ')}. Confirm no other application uses this database.',
        if (plan.legacy) 'Confirm code/ contains the matching prior SQL. Cancel if the previous source is unknown.',
        'SQL · ${changes.where((n) => n.endsWith('.sql')).length} files changed in core/sql-source/',
        for (final name in changes.where(
          (n) => n.endsWith('.sql') && plan.after[n] == null,
        ))
          'Remove old SQL · $name',
        for (final config in plan.configs.keys)
          config.startsWith('core/configs/modules/')
              ? '$config · create from reviewed module template'
              : '$config · set SourceDirectory = "./sql-source"',
        'World modules · ${modules.keys.where((id) => modules[id]['enabled'] == true).join(', ')}',
        for (final name in modules.keys) '$name · ${modules[name]['digest']}',
      ] else
        'Tools only. No service restart or database migration.',
      'Back up to ${widget.server.root}/backups/<operation ID>/ · estimated ${sizeLabel(plan.bytes)}',
      if (plan.audit.isNotEmpty) ...[
        'Template review · existing live settings preserved',
        ...plan.audit,
      ],
      '${changes.length} changes',
      for (final k in changes.where((k) => !k.endsWith('.sql')))
        '${plan.after[k] == null
            ? 'Remove'
            : plan.before[k] == null
            ? 'Add'
            : 'Replace'} · $k',
      if (changes.any((n) => n.endsWith('.sql')))
        'Review SQL paths and hashes in ${candidate.folder}/manifest.json before confirming.',
    ]);
    if (mounted && accepted) manager.deploy(plan);
  }

  Future<void> _recover() async {
    final plan = await manager.reviewRecovery(id);
    if (!mounted) return;
    final accepted = await _confirm(
      'Review interrupted deployment',
      'Confirm recovery',
      [
        'Operation ${plan.id} · ${plan.pending['phase']}',
        if (plan.backup != null)
          'Restore original files from backups/${plan.id}/. Preserve the failed installation in the rescue folder.'
        else
          'No switch began. Verify original files and close the pending operation.',
        if (plan.sql)
          'Restore the complete MySQL data directory including ${plan.backup?['schemas']}. Changes since ${plan.pending['created']} will be lost from the active instance.',
        'Services will remain stopped. Check the installation before restarting.',
      ],
    );
    if (mounted && accepted) manager.restore(id, plan);
  }

  Widget _choice<T>(
    String title,
    T value,
    Map<T, String> values,
    void Function(T) set,
  ) => ArcaneSelect<T>(
    value: value,
    prefix: title,
    options: values,
    onChanged: (v) => setState(() => set(v)),
  );

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      final busy = manager.environment.busy(id);
      final state = manager.checked(id);
      final task = manager.queue.tasks
          .where((t) => t.instanceId == id)
          .firstOrNull;
      try {
        final root = instanceRoot(widget.server);
        final pending = readJson(root, operationFile);
        if (pending != null) {
          return ArcaneCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionTitle('Deployment needs attention'),
                Text('${pending['phase']} · ${pending['operation']}'),
                const Notice(
                  'Startup and configuration writes are blocked. Stop remaining services before recovery.',
                ),
                ArcaneButton(
                  tone: ButtonTone.primary,
                  onPressed: busy ? null : () => runAction(context, _recover),
                  child: const Text('Review recovery'),
                ),
              ],
            ),
          );
        }
        if (revision != manager.revision) {
          revision = manager.revision;
          deployed = verifiedDeployment(widget.server);
          candidates = Candidate.history(widget.server);
        }
        final remote = manager.metadata(id, 'remote');
        final auto = manager.metadata(id, 'automatic');
        final active = auto?['approved'] != null;
        return ArcaneCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('Versions'),
              const SizedBox(height: 12),
              DetailRow(
                'Remote',
                remote == null
                    ? 'Not checked'
                    : '${remote['branch']} · ${remote['commit']} · ${remote['time']}',
                icon: LucideIcons.cloud,
              ),
              DetailRow(
                'Local',
                state == null
                    ? 'Not checked'
                    : state.core.head.isEmpty
                    ? 'Local directory'
                    : '${state.core.branch} · ${state.core.head}',
                icon: LucideIcons.gitBranch,
              ),
              if (state != null) ...[
                Text(
                  '${state.ahead} ahead · ${state.behind} behind · ${state.enabled.length} modules selected',
                ),
                if (state.pause != null) Notice(state.pause!),
                if (state.core.dirty)
                  Disclosure(
                    title: const Text('Working tree changes'),
                    children: [CopyText(state.core.changes)],
                  ),
              ],
              FutureBuilder<Json?>(
                future: deployed,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Notice(
                      'Deployment unverified · ${snapshot.error}',
                      error: true,
                    );
                  }
                  final data = snapshot.data;
                  return DetailRow(
                    'Deployed',
                    data == null
                        ? 'Unknown'
                        : '${data['build']}\n${(data['targets'] as Map).entries.map((e) => '${e.key} · ${e.value['mode']} ${e.value['commit']}').join('\n')}',
                    icon: LucideIcons.packageCheck,
                  );
                },
              ),
              const Hairline(height: 24),
              if (task != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    '${task.operation} · ${task.status.name} · ${task.error ?? task.step}',
                    style: TextStyle(
                      color: task.error == null
                          ? Arcane.of(context).colorScheme.primary
                          : Arcane.of(context).colorScheme.error,
                    ),
                  ),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ArcaneButton(
                    tone: ButtonTone.primary,
                    icon: const Icon(LucideIcons.refreshCw),
                    onPressed: busy
                        ? null
                        : () => runAction(context, () async {
                            manager.check(id);
                          }),
                    child: const Text('Check updates'),
                  ),
                  ArcaneButton(
                    onPressed: busy
                        ? null
                        : () => runAction(context, () async {
                            manager.inspectLocal(id);
                          }),
                    child: const Text('Inspect local'),
                  ),
                  ArcaneButton(
                    onPressed: busy || state?.remote == null
                        ? null
                        : () => runAction(context, () => _build(state!)),
                    child: const Text('Prepare remote'),
                  ),
                  ArcaneButton(
                    onPressed: busy || state == null
                        ? null
                        : () => runAction(
                            context,
                            () => _build(state, local: true),
                          ),
                    child: const Text('Build local code'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Disclosure(
                leading: const Icon(LucideIcons.slidersVertical, size: 18),
                title: const Text('Build options'),
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      _choice('Target', target, {
                        for (final t in BuildTarget.values) t: t.title,
                      }, (v) => target = v),
                      _choice('Jobs', jobs, {
                        for (final n in [1, 2, 4, 8, 16]) n: '$n',
                      }, (n) => jobs = n),
                    ],
                  ),
                  ArcaneSwitch(
                    checkbox: true,
                    title: const Text('Clean before build'),
                    value: rebuild,
                    onChanged: (v) => setState(() => rebuild = v),
                  ),
                  ArcaneSwitch(
                    checkbox: true,
                    title: const Text('Regenerate project'),
                    value: regenerate,
                    onChanged: (v) => setState(() => regenerate = v),
                  ),
                  if (widget.server.sourcePolicy == 'managed') ...[
                    if (manager.catalogPaused(widget.server, auto))
                      const Notice(
                        'Automatic preparation paused. The catalog source changed or is unavailable. Disable preparation, check the checkout and approve it again.',
                      ),
                    if (!active) ...[
                      _choice('Interval', minutes, {
                        15: '15 min',
                        60: '1 hour',
                        360: '6 hours',
                        1440: 'Daily',
                      }, (n) => minutes = n),
                      ArcaneSwitch(
                        checkbox: true,
                        title: const Text('Defer while services run'),
                        value: defer,
                        onChanged: (v) => setState(() => defer = v),
                      ),
                    ] else
                      Text(
                        'Automatic checks every ${auto!['minutes']} min · ${auto['jobs']} jobs',
                      ),
                    ArcaneButton(
                      tone: ButtonTone.quiet,
                      onPressed: busy
                          ? null
                          : active
                          ? () => runAction(context, () async {
                              manager.automate(id, null);
                            })
                          : state?.safe == true
                          ? () => runAction(
                              context,
                              () => _build(state!, automatic: true),
                            )
                          : null,
                      child: Text(
                        active
                            ? 'Disable automatic preparation'
                            : 'Enable automatic preparation',
                      ),
                    ),
                  ],
                ],
              ),
              const Hairline(height: 18),
              FutureBuilder<List<Candidate>>(
                future: candidates,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Text(
                      'Candidate history unavailable · ${snapshot.error}',
                    );
                  }
                  final items = snapshot.data ?? [];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Candidates · ${items.length}',
                        style: Arcane.of(context).textTheme.titleSmall,
                      ),
                      for (final c in items)
                        Wrap(
                          spacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(c.label),
                            ArcaneButton(
                              tone: ButtonTone.quiet,
                              onPressed: busy
                                  ? null
                                  : () => runAction(context, () => _deploy(c)),
                              child: const Text('Review deployment'),
                            ),
                          ],
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        );
      } catch (e) {
        return ArcaneCard(
          child: Notice('Source inspection unavailable · $e', error: true),
        );
      }
    },
  );
}
