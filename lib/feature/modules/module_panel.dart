import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/emulator/azeroth_core.dart';
import 'package:arcane_launcher/feature/catalog/catalog.dart';
import 'package:arcane_launcher/feature/catalog/catalog_panel.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/source.dart';
import 'package:arcane_launcher/page/config/component/server_config_page.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/menu.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/tag.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

import 'evidence.dart';
import 'module_dialogs.dart';
import 'module_manager.dart';
import 'requirements.dart';

enum _Tab {
  market('Market'),
  selection('My modules'),
  changes('Changes'),
  configs('Configs');

  const _Tab(this.label);
  final String label;
}

class ModulePanel extends StatefulWidget {
  const ModulePanel({super.key, required this.server, required this.discovery});
  final ServerEntity server;
  final Future<SourceEvidence> discovery;
  @override
  State<ModulePanel> createState() => _ModulePanelState();
}

class _ModulePanelState extends State<ModulePanel> {
  final manager = GetIt.instance<ModuleManager>();
  final editor = GetIt.instance<WorldServerViewModel>();
  final search = TextEditingController();
  final changes = <String, ModuleChange>{};
  final heads = <String, String>{};
  final compared = <String>{};
  String filter = 'All';
  _Tab tab = _Tab.market;
  ServerEntity get server => widget.server;
  String get id => server.id!;
  bool get source => supportsBuild(server);
  SourceState? scanned;
  SourceEvidence? detected;
  ModuleEvidence? evidence;
  bool working = false;
  String? message;
  bool failed = false;
  Json get core =>
      scanned?.core.record ??
      {
        'repository': detected?.origin.isNotEmpty == true
            ? detected!.origin
            : server.catalog?.repository ?? '',
        'branch': detected?.branch.isNotEmpty == true
            ? detected!.branch
            : server.catalog?.branch ?? '',
      };

  @override
  void initState() {
    super.initState();
    if (source) loadEvidence();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> loadEvidence() async {
    try {
      final found = await widget.discovery;
      final verified = await ModuleEvidence.read(server, manager.versions);
      if (mounted) {
        setState(() {
          detected = found;
          evidence = verified;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          failed = true;
          message = redact('$e');
        });
      }
    }
  }

  Future<void> perform(Future<void> Function() work) async {
    if (working) return;
    setState(() {
      working = true;
      failed = false;
      message = null;
    });
    try {
      await work();
    } catch (e) {
      failed = true;
      message = redact(e is StateError ? e.message : '$e');
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> scan() async {
    scanned = await manager.scan(id);
    heads.clear();
    await loadEvidence();
  }

  void queue(String name, ModuleChange change) {
    setState(() {
      changes[name] = change;
      message = null;
      failed = false;
    });
  }

  Future<void> add({
    CatalogEntry? entry,
    bool local = false,
    MapEntry<String, Json>? track,
  }) async {
    final choice = await showPanel<PendingChange>(
      context: context,
      builder: (_) =>
          ModuleSourceForm(entry: entry, local: local, track: track),
    );
    if (!mounted || choice == null) return;
    if (changes.keys.any((id) => id.toLowerCase() == choice.$1.toLowerCase())) {
      setState(() {
        failed = true;
        message =
            '${choice.$1} is already in the plan. Undo that change first.';
      });
      return;
    }
    queue(choice.$1, choice.$2);
  }

  Assessment assess(CatalogEntry e) {
    final local = scanned?.modules.values
        .where(
          (m) =>
              repositoryIdentity(m['repository'] ?? '') ==
              e.resource.repositoryKey,
        )
        .firstOrNull;
    return assessModule(
      e.resource.name,
      {...?local, 'repository': e.resource.repository, 'rules': moduleRules(e)},
      core,
      adapter: server.adapter,
    );
  }

  Future<void> details(CatalogEntry e) async {
    final result = await showPanel<String>(
      context: context,
      builder: (_) => ModuleDetails(
        entry: e,
        assessment: assess(e),
        canManage: source,
        matches: [
          for (final m
              in scanned?.modules.entries ?? <MapEntry<String, Json>>[])
            if (m.value['source'] == 'local' ||
                repositoryIdentity(m.value['repository'] ?? '') ==
                    e.resource.repositoryKey)
              m.key,
        ],
      ),
    );
    if (!mounted || result == null) return;
    if (result == '!') {
      Navigator.pop(context, true);
    } else if (result == '+') {
      await add(entry: e);
    } else {
      queue(result, ModuleChange(ModuleAction.describe, entry: e));
    }
  }

  Future<void> check([String? name]) async {
    if (scanned == null) await scan();
    final updates = await manager.updates(id, scanned!, only: name);
    heads.addAll(updates);
    final count = updates.entries
        .where((e) => scanned!.modules[e.key]?['commit'] != e.value)
        .length;
    message =
        '${updates.length} branches checked · $count updates available. Pinned and local modules stay unchanged.';
  }

  Future<void> review() async {
    if (scanned == null) await scan();
    final plan = await manager.preview(id, scanned!, changes);
    if (!mounted) return;
    final decision = await reviewModules(context, server.name, plan);
    if (!mounted || decision == null) return;
    final task = manager.apply(plan, target: decision.target);
    await manager.queue.wait(task);
    if (!mounted) return;
    scanned = null;
    heads.clear();
    if (task.status != TaskStatus.succeeded) {
      await loadEvidence();
      if (evidence?.desired != null &&
          taskDigest(evidence!.desired!) == taskDigest(plan.rows)) {
        changes.clear();
        tab = _Tab.changes;
        throw StateError(
          '${task.error ?? "Cancelled."} Selection saved. Review the saved selection to retry. Deployment unchanged.',
        );
      }
      throw StateError(
        '${task.error ?? "Cancelled."} Check the saved selection before retrying. Deployment unchanged.',
      );
    }
    changes.clear();
    scanned = manager.versions.checked(id);
    tab = _Tab.selection;
    message = decision.target == null
        ? 'Selection saved. Build and deploy to activate.'
        : 'Candidate verified. Review deployment in Source & paths.';
    await loadEvidence();
  }

  Future<void> cleanup() async {
    final paths = await manager.unused(id);
    if (!mounted) return;
    if (paths.isEmpty) {
      message = 'No unused, unmodified managed copies.';
      return;
    }
    final ok = await showPanel<bool>(
      context: context,
      builder: (ctx) => ReviewPanel(
        title: const Text('Remove unused copies?'),
        scrollable: true,
        content: CopyText(
          'Only these unmodified launcher checkouts will be deleted. To reuse them later, fetch again.\n\n${paths.keys.join("\n")}',
        ),
        actions: [
          ArcaneButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ArcaneButton(
            tone: ButtonTone.danger,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete copies'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final task = manager.clean(id, paths);
    await manager.queue.wait(task);
    if (task.status != TaskStatus.succeeded) {
      throw StateError(task.error ?? 'Cancelled.');
    }
    message = 'Removed ${paths.length} unused copies.';
  }

  Widget market() {
    final all = manager.versions.catalog!.entries
        .where((e) => e.resource.kind == ResourceKind.modules)
        .toList();
    final items = all
        .where(
          (e) =>
              e.matches(search.text) &&
              (filter == 'All' || assess(e).status.title == filter),
        )
        .toList();
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: ArcaneInput(
                controller: search,
                icon: LucideIcons.search,
                placeholder: 'Search modules, descriptions or repositories',
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            ArcaneMenu<String>(
              semanticLabel: 'Filter compatibility',
              alignEnd: true,
              width: 300,
              selected: filter,
              choices: [
                for (final name in [
                  'All',
                  ...Compatibility.values.map((e) => e.title),
                ])
                  MenuChoice(name, name),
              ],
              onSelected: (v) => setState(() => filter = v),
              child: Icon(
                LucideIcons.listFilter,
                color: filter == 'All'
                    ? null
                    : Arcane.of(context).colorScheme.brass,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListView.builder(
            key: ValueKey((search.text, filter)),
            itemCount: items.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 10,
                            runSpacing: 4,
                            children: [
                              Text(
                                '${items.length} ${items.length == 1 ? "module" : "modules"} · ${filter == "All" ? (source ? "Select a listing to review" : "Browse only · prebuilt instance") : filter}',
                                style: Arcane.of(context).textTheme.bodySmall,
                              ),
                              if (source && evidence == null && !failed)
                                Text(
                                  'Checking instance…',
                                  style: Arcane.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                        if (source)
                          ArcaneButton(
                            tone: ButtonTone.quiet,
                            flush: true,
                            onPressed: () => showCatalog(context),
                            child: const Text('Extension sources'),
                          ),
                      ],
                    ),
                    if (all.isEmpty)
                      const Notice(
                        'Open Settings → Extension sources to refresh the AzerothCore Catalogue or add a source.',
                      ),
                    if (all.isNotEmpty && items.isEmpty)
                      const Text('No matching modules.'),
                    if (compared.isNotEmpty) ...[
                      const Hairline(),
                      SectionTitle(
                        'Compare requirements',
                        action: ArcaneButton(
                          tone: ButtonTone.quiet,
                          onPressed: () => setState(compared.clear),
                          child: const Text('Clear'),
                        ),
                      ),
                      for (final e in all.where(
                        (e) => compared.contains(e.key),
                      ))
                        DetailRow(
                          e.resource.name,
                          '${e.key}\n${assess(e).reason}\nRequires · ${e.resource.data["dependencies"] ?? "Unknown"}\nConflicts · ${e.resource.data["conflicts"] ?? "Unknown"}\nSQL · ${e.resource.data["database"]?["contains_sql"] ?? "Unknown"}',
                        ),
                    ],
                  ],
                );
              }
              final entry = items[i - 1];
              final resource = entry.resource;
              final status = assess(entry);
              final selected = changes.values.any(
                (m) => m.entry?.key == entry.key,
              );
              final cs = Arcane.of(context).colorScheme;
              final incompatible = status.status == Compatibility.incompatible;
              final isCompared = compared.contains(entry.key);
              return Column(
                children: [
                  const Hairline(height: 8),
                  ActionRow(
                    title: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(resource.name),
                        ArcaneTag(
                          label: status.status.title,
                          color: incompatible ? cs.error : cs.brass,
                        ),
                        if (selected) ArcaneTag(label: 'In plan', color: cs.primary),
                      ],
                    ),
                    subtitle: Text(
                      [
                        '${entry.source.name} · ${entry.key}',
                        resource.repository!,
                        if (resource.description.isNotEmpty)
                          resource.description,
                      ].join('\n'),
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                    ),
                    leading: Icon(
                      selected ? LucideIcons.circleCheck : LucideIcons.blocks,
                      color: incompatible ? cs.error : cs.brass,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ArcaneIconButton(
                          semanticLabel: isCompared
                              ? 'Remove comparison'
                              : 'Compare requirements',
                          selected: isCompared,
                          ink: isCompared ? cs.primary : null,
                          fill: isCompared
                              ? cs.primary.withValues(alpha: .12)
                              : null,
                          icon: const Icon(LucideIcons.columns2),
                          onPressed: () => setState(() {
                            if (!compared.add(entry.key)) {
                              compared.remove(entry.key);
                            }
                          }),
                        ),
                        const SizedBox(width: 4),
                        const Icon(LucideIcons.chevronRight, size: 17),
                      ],
                    ),
                    onTap: () => details(entry),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget button(String label, VoidCallback action, {bool primary = false}) =>
      ArcaneButton(
        tone: primary ? ButtonTone.primary : ButtonTone.secondary,
        onPressed: working ? null : action,
        child: Text(label),
      );

  Widget modules() {
    final state = scanned;
    final ids = {
      if (state == null) ...?detected?.modules.keys else ...state.modules.keys,
      if (state == null) ...?evidence?.desired?.keys,
      ...?evidence?.candidate.keys,
      ...?evidence?.deployed.keys,
    };
    return ListView(
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            button(
              'Inspect modules',
              () => perform(scan),
              primary: state == null,
            ),
            button('Check updates', () => perform(() => check())),
            button('Add Git', () => add()),
            button('Register local', () => add(local: true)),
            button('Clean unused', () => perform(cleanup)),
          ],
        ),
        const SizedBox(height: 12),
        if (state == null)
          const Text(
            'Inspect local sources to verify Git identities and change the selection.',
          ),
        if (evidence?.deployedBuild != null)
          DetailRow('Active World build', evidence!.deployedBuild!, mono: true),
        if (evidence?.candidateBuild != null)
          DetailRow('Latest candidate', evidence!.candidateBuild!, mono: true),
        for (final warning in evidence?.warnings ?? <String>[])
          Notice(warning, error: true),
        if (ids.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 22),
            child: Text(
              'No modules detected. Add from Market, Git or a local folder.',
            ),
          ),
        for (final id in ids) moduleCard(id, state?.modules[id]),
      ],
    );
  }

  Widget moduleCard(String name, Json? row) {
    final spec = scanned?.selected?[name] ?? evidence?.desired?[name];
    final pin = spec?['commit'] != null;
    final git = row?['source'] == 'git';
    final enabled = row?['enabled'] == true;
    final action = changes[name];
    final head = heads[name];
    void select(ModuleAction a) => queue(
      name,
      ModuleChange(a, commit: a == ModuleAction.update ? head : null),
    );
    final registered = scanned?.selected == null || spec != null;
    return ArcaneCard(
      margin: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: Arcane.of(context).textTheme.titleMedium),
          if (row == null && spec != null) ...[
            Text(
              '${spec["source"] ?? "Discovered"} · ${spec["enabled"] == true ? "Selected" : "Disabled"}${pin ? " · Pinned" : ""}',
            ),
            CopyText(displayModulePath(spec), style: Arcane.code),
            if (spec["resolved"] != null)
              CopyText(spec["resolved"], style: Arcane.code),
            if (spec['catalog'] != null) CopyText(spec['catalog']),
          ] else if (row == null)
            Text(detected?.modules[name] ?? 'No selected source')
          else ...[
            Text(
              '${row["source"]} · ${registered ? (enabled ? "Selected" : "Disabled") : "Discovered"}${pin ? " · Pinned" : ""}',
            ),
            if (row['catalog'] != null) CopyText(row['catalog']),
            CopyText(
              git
                  ? '${row["repository"]} · ${row["branch"]}\n${row["commit"]}'
                  : displayModulePath(row),
              style: Arcane.code,
            ),
            Text(assessModule(name, row, core).status.title),
            if (row['dirty'] == true)
              const Notice('Local changes · independent update paused.'),
            if (row['problem'] != null) Notice(row['problem'], error: true),
            if (head != null)
              CopyText(
                head == row['commit'] ? 'Up to date' : 'Available · $head',
                style: Arcane.code,
              ),
          ],
          Text(evidence?.status(name, row ?? spec) ?? 'Verifying builds…'),
          if (row != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (action != null)
                  button(
                    'Undo ${action.action.name}',
                    () => setState(() => changes.remove(name)),
                  )
                else ...[
                  button(
                    enabled ? 'Disable' : 'Enable',
                    () => select(
                      enabled ? ModuleAction.disable : ModuleAction.enable,
                    ),
                  ),
                  if (registered)
                    button('Remove', () => select(ModuleAction.remove)),
                  if (git &&
                      row['repository'] != '' &&
                      row['problem'] == null &&
                      row['dirty'] != true) ...[
                    if (!pin && row['branch'] != '') ...[
                      button('Check update', () => perform(() => check(name))),
                      if (head != null && head != row['commit'])
                        button(
                          'Update',
                          () => select(ModuleAction.update),
                          primary: true,
                        ),
                      button('Pin commit', () => select(ModuleAction.pin)),
                    ] else
                      button(
                        'Track branch',
                        () => add(track: MapEntry(name, row)),
                      ),
                  ],
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget pending() => ListView(
    children: [
      Text(
        'Review the complete selection for ${server.name}. Git sources are fetched into separate folders. Removing a module preserves source files, configuration and data.',
      ),
      const SizedBox(height: 12),
      for (final e in changes.entries) ...[
        ActionRow(
          title: Text('${e.value.action.name} · ${e.key}'),
          subtitle: Text(
            [
              e.value.entry?.key,
              e.value.source?.url,
              e.value.source?.branch,
              e.value.commit,
              e.value.directory,
            ].whereType<String>().join('\n'),
          ),
          trailing: button('Undo', () => setState(() => changes.remove(e.key))),
        ),
        const Hairline(height: 10),
      ],
      Align(
        alignment: Alignment.centerRight,
        child: button(
          changes.isEmpty ? 'Review saved selection' : 'Review changes',
          () => perform(review),
          primary: true,
        ),
      ),
    ],
  );

  Widget configs() {
    try {
      final files = editor.moduleConfigs(server);
      return ListView(
        children: [
          const Text(
            'Edit existing live configuration files. A file alone cannot verify which modules are deployed.',
          ),
          if (files.isEmpty)
            const Notice('No module configuration files found.'),
          for (final name in files)
            ActionRow(
              title: Text(name),
              leading: const Icon(LucideIcons.fileCog),
              trailing: const Icon(LucideIcons.chevronRight),
              onTap: () => showPanel<void>(
                context: context,
                builder: (_) => ReviewPanel(
                  title: Text(name),
                  width: 980,
                  actions: const [],
                  content: ServerConfigPage(
                    viewModel: editor,
                    server: server,
                    module: name,
                  ),
                ),
              ),
            ),
        ],
      );
    } catch (e) {
      return SingleChildScrollView(child: Notice('$e', error: true));
    }
  }

  @override
  Widget build(BuildContext context) => DesktopPanel(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 940, maxHeight: 680),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PanelHeading(Text('Modules · ${server.name}')),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final t in _Tab.values)
                  if (source || t == _Tab.market || t == _Tab.configs)
                    ArcaneSegment(
                      t == _Tab.changes
                          ? 'Changes (${changes.length})'
                          : t.label,
                      selected: tab == t,
                      onSelect: () => setState(() {
                        tab = t;
                        message = null;
                      }),
                    ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SignalBuilder(
                builder: (context) {
                  final task = manager.queue.tasks
                      .where((t) => t.instanceId == id && t.active)
                      .firstOrNull;
                  if (working) {
                    return SingleChildScrollView(
                      child: Column(
                        children: [
                          Text(task?.step ?? 'Reviewing modules…'),
                          if (task?.cancellable == true)
                            ArcaneButton(
                              onPressed: () => manager.queue.cancel(task!),
                              child: const Text('Cancel'),
                            ),
                        ],
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (message != null)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 85),
                          child: SingleChildScrollView(
                            child: Notice(message!, error: failed),
                          ),
                        ),
                      Expanded(
                        child: KeyedSubtree(
                          key: ValueKey(tab),
                          child: switch (tab) {
                            _Tab.market => market(),
                            _Tab.selection => modules(),
                            _Tab.changes => pending(),
                            _Tab.configs => configs(),
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
