import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/task_tile.dart';
import 'package:arcane_launcher/feature/installation/data_panel.dart';
import 'package:arcane_launcher/feature/installation/extraction.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/version_manager.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/switch.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'portability.dart';
import 'recovery.dart';

enum _Tab {
  history('History'),
  storage('Storage'),
  move('Move');

  const _Tab(this.title);
  final String title;
}

String _time(DateTime value) => value.toLocal().toString().split('.').first;
String _size(int bytes) => bytes < 1024
    ? '$bytes B'
    : bytes < 1048576
    ? '${(bytes / 1024).toStringAsFixed(1)} KiB'
    : sizeLabel(bytes);

class RecoveryPanel extends StatefulWidget {
  const RecoveryPanel({super.key, required this.server});
  final ServerEntity server;
  @override
  State<RecoveryPanel> createState() => _RecoveryPanelState();
}

class _RecoveryPanelState extends State<RecoveryPanel> {
  final manager = GetIt.instance<RecoveryManager>();
  ServerEntity get server => widget.server;
  String get id => server.id!;
  _Tab tab = _Tab.history;
  List<BackupEntry> entries = [];
  CleanupPlan? plan;
  List<String> warnings = [];
  final selected = <String>{};
  bool busy = false, failed = false;
  String? message, interrupted, phase;
  bool deployment = false, data = false;
  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _run(Future<void> Function() work) async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
      message = null;
    });
    try {
      await work();
    } catch (e) {
      failed = true;
      message = e is StateError ? redact(e.message) : 'Cannot verify files. Check access, backup contents and available space. Originals and operation records are retained.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _load() async {
    final root = PortablePaths(server.root);
    selected.clear();
    plan = null;
    if (tab == _Tab.history) {
      final pending = readJson(root, restorePending);
      interrupted = pending?['target'] ?? pendingConfig(root, id);
      phase = pending?['phase'];
      deployment = File(root.inside(operationFile)).existsSync();
      data = File(root.inside(extractionJournal)).existsSync();
      entries = await manager.history(id);
    } else if (tab == _Tab.storage) {
      plan = await manager.storage(id);
    } else {
      warnings = moveWarnings(server, manager.queue.paths);
    }
  }

  Future<bool> _confirm(
    String title,
    String action,
    List<String> lines, {
    bool danger = false,
  }) async {
    if (!mounted) return false;
    return await showPanel<bool>(
              context: context,
              builder: (ctx) => ReviewPanel(
                title: Text(title),
                width: 740,
                content: ListView.builder(
                  shrinkWrap: true,
                  itemCount: lines.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      final cs = Arcane.of(context).colorScheme;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            server.name,
                            style: Arcane.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          CopyText(
                            server.root,
                            style: Arcane.code.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const Hairline(height: 22),
                        ],
                      );
                    }
                    final line = lines[index - 1];
                    final isCode =
                        line.startsWith('L') ||
                        line.startsWith('backups/') ||
                        line.endsWith('.conf');
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        line,
                        style: isCode ? Arcane.code : null,
                      ),
                    );
                  },
                ),
                actions: [
                  ArcaneButton(
                    autofocus: true,
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel'),
                  ),
                  ArcaneButton(
                    tone: danger ? ButtonTone.danger : ButtonTone.primary,
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(action),
                  ),
                ],
              ),
            ) ==
            true &&
        mounted;
  }

  Future<void> _track(TaskRecord task) async {
    await manager.queue.wait(task);
    if (!mounted) return;
    await _load();
    failed = task.status != TaskStatus.succeeded;
    message = failed
        ? task.error ?? 'Review the task log before retrying.'
        : task.step;
  }

  Future<void> _backup(bool full) async {
    final preview = await manager.previewBackup(id, full: full);
    final db = preview.database;
    if (await _confirm('Create backup', 'Confirm backup', [
      '${preview.files.length} ${preview.files.length == 1 ? "file" : "files"} · ${_size(preview.bytes)} · backups/',
      if (db != null)
        'Copy the entire stopped MySQL directory including ${db.schemas.join(", ")}. Confirm this is a private instance with no other writers, external tablespaces or separate key storage.',
      'Backups can contain credentials and player data in plain text. Protect this folder.',
      ...preview.files.keys,
    ])) {
      await _track(manager.create(preview));
    }
  }

  Future<void> _restore(String key) async {
    final preview = await manager.previewRestore(id, key);
    if (await _confirm('Review restore', 'Confirm restore', [
      '${preview.entry.kind.label} · ${_time(preview.entry.created)} · ${_size(preview.entry.bytes)}',
      'backups/$key',
      if (preview.interrupted) 'An interrupted operation was found. Verified steps will be rechecked before continuing.',
      if (preview.paired)
        'All private MySQL schemas will be replaced, including ${preview.schemas.join(", ")}. New characters, trades and other changes since ${_time(preview.entry.created)} will be lost from the active instance.',
      'Keep services stopped. A private safety copy preserves the current state before replacement. Verify the result before restarting.',
      if (preview.differences.isEmpty) 'Files already match this point.',
      ...preview.differences,
    ], danger: true)) {
      await _track(manager.restore(preview));
    }
  }

  Future<void> _deployment() async {
    final versions = GetIt.instance<VersionManager>();
    final review = await versions.reviewRecovery(id);
    if (await _confirm('Interrupted deployment', 'Confirm recovery', [
      '${review.id} · ${review.pending["phase"]}',
      if (review.backup == null)
        'Verify original files and close the interrupted operation.'
      else
        'Restore matching files from backups/${review.id}. Keep the failed installation for inspection.',
      if (review.sql)
        'Restore the entire MySQL directory including ${review.backup?["schemas"]}. Changes since ${review.pending["created"]} will be lost from the active instance.',
      'Services remain stopped.',
    ], danger: true)) {
      await _track(versions.restore(id, review));
    }
  }

  Future<void> _clean() async {
    final current = plan!;
    final chosen = current.select(selected);
    if (await _confirm('Review cleanup', 'Delete selected', [
      'Permanently delete ${chosen.length} selected items · ${_size(chosen.fold<int>(0, (n, item) => n + item.bytes))}.',
      if (chosen.any((item) => item.backup))
        'Selected restore points will no longer be available.',
      if (chosen.any((item) => item.package != null))
        'Shared downloads may need to be fetched again.',
      for (final item in chosen)
        '${item.category} · ${_size(item.bytes)}\n${item.key}',
    ], danger: true)) {
      await _track(manager.clean(current, selected));
    }
  }

  Widget _button(
    String label,
    Future<void> Function() action, {
    bool primary = false,
  }) => ArcaneButton(
    onPressed: busy ? null : () => _run(action),
    tone: primary ? ButtonTone.primary : ButtonTone.secondary,
    child: Text(label),
  );

  List<Widget> _history() {
    final blocked = interrupted != null || deployment || data;
    return [
      if (blocked) ...[
        const Notice(
          'An operation needs attention. Keep services stopped until the recovery is verified.',
          error: true,
        ),
        if (interrupted != null)
          ActionRow(
            leading: const Icon(LucideIcons.history),
            title: Text(
              phase == null
                  ? 'Review interrupted configuration'
                  : 'Resume interrupted restore',
            ),
            subtitle: Text('$interrupted · ${phase ?? "configuration"}'),
            onTap: () => _run(() => _restore(interrupted!)),
            trailing: const Icon(LucideIcons.chevronRight),
          ),
        if (deployment) _button('Review interrupted deployment', _deployment),
        if (data)
          Align(
            alignment: Alignment.centerLeft,
            child: ExtractButton(server: server),
          ),
      ] else ...[
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            _button(
              'Back up configs',
              () => _backup(false),
              primary: true,
            ),
            if (server.adapter == 'azerothcore' && server.mysqlData.isNotEmpty)
              _button(
                'Server & database',
                () => _backup(true),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Stop services first. Review checks the files and shows what will change. Backups can contain credentials.',
          style: Arcane.of(context).textTheme.bodySmall,
        ),
      ],
      const Hairline(height: 24),
      SectionTitle('Restore points · ${entries.length}'),
      if (entries.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Text(
            'No local backups yet. Create a configuration backup or review the portable folder before moving.',
          ),
        ),
      for (final entry in entries) ...[
        ActionRow(
          leading: Icon(
            entry.problem != null
                ? LucideIcons.circleAlert
                : entry.kind == BackupKind.configuration
                ? LucideIcons.fileText
                : LucideIcons.archive,
          ),
          title: Text('${entry.kind.label}  ·  ${_time(entry.created)}'),
          subtitle: Text(
            entry.problem ??
                '${entry.count} ${entry.count == 1 ? "file" : "files"}  ·  ${_size(entry.bytes)}${entry.version.isEmpty ? "" : "  ·  Build ${entry.version}"}\n${entry.folder}',
          ),
          trailing: blocked || entry.problem != null
              ? null
              : const Icon(LucideIcons.chevronRight),
          onTap: blocked || entry.problem != null
              ? null
              : () => _run(() => _restore(entry.folder)),
        ),
        const Hairline(),
      ],
    ];
  }

  List<Widget> _storage() {
    final snapshot = plan;
    if (snapshot == null) return [];
    return [
      const SectionTitle('Selective cleanup'),
      const SizedBox(height: 8),
      const Text(
        'Select verified items to remove. The newest restore points, referenced builds, source files and task logs are protected.',
      ),
      const SizedBox(height: 12),
      if (snapshot.items.isEmpty) const Notice('No eligible files to remove.'),
      for (final item in snapshot.items)
        ActionRow(
          title: Text('${item.category} · ${_size(item.bytes)}'),
          subtitle: Text(item.key),
          selected: selected.contains(item.key),
          onTap: () => setState(() {
            if (!selected.remove(item.key)) selected.add(item.key);
          }),
          trailing: ArcaneSwitch(
            checkbox: true,
            value: selected.contains(item.key),
            onChanged: (v) => setState(() {
              if (v) {
                selected.add(item.key);
              } else {
                selected.remove(item.key);
              }
            }),
          ),
        ),
      if (snapshot.protected.isNotEmpty) ...[
        const Hairline(height: 20),
        Disclosure(
          title: Text('Protected · ${snapshot.protected.length}'),
          children: [for (final reason in snapshot.protected) Text(reason)],
        ),
      ],
    ];
  }

  List<Widget> _move() => [
    const SectionTitle('Move this installation'),
    const SizedBox(height: 12),
    for (final text in [
      '1. Save drafts, stop World, Auth and MySQL, then finish active tasks.',
      '2. Verify a backup, exit Arcane and copy the entire launcher folder including config, storage, instances and backups.',
      '3. Open the copy offline. Rebind external tools and clients. Check SQL, MySQL and log paths before starting services.',
    ])
      Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(text)),
    for (final warning in warnings) Notice(warning),
    const SizedBox(height: 6),
    Align(
      alignment: Alignment.centerLeft,
      child: ArcaneButton(
        onPressed: () => showPortablePaths(context),
        child: const Text('Check portable paths'),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    return ReviewPanel(
      title: const Text('Backups & recovery'),
      width: 920,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 850, maxHeight: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    server.name,
                    style: theme.textTheme.titleLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ArcaneIconButton(
                  icon: const Icon(LucideIcons.refreshCw),
                  semanticLabel: 'Refresh history',
                  onPressed: busy ? null : () => _run(_load),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 4,
                children: [
                  for (final item in _Tab.values)
                    ArcaneSegment(
                      item.title,
                      selected: tab == item,
                      onSelect: () {
                        if (!busy) {
                          _run(() async {
                            tab = item;
                            await _load();
                          });
                        }
                      },
                    ),
                ],
              ),
            ),
            const Hairline(height: 18),
            Flexible(
              child: busy && ModalRoute.of(context)?.isCurrent == true
                  ? const SizedBox(
                      height: 140,
                      child: Center(child: CupertinoActivityIndicator()),
                    )
                  : ListView(
                      key: ValueKey(tab),
                      shrinkWrap: true,
                      children: [
                        if (message != null) Notice(message!, error: failed),
                        ...switch (tab) {
                          _Tab.history => _history(),
                          _Tab.storage => _storage(),
                          _Tab.move => _move(),
                        },
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        ArcaneButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (tab == _Tab.storage && selected.isNotEmpty)
          _button('Review cleanup (${selected.length})', _clean, primary: true),
      ],
    );
  }
}
