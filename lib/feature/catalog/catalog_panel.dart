import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/feature/environment/task_tile.dart';
import 'package:arcane_launcher/feature/installation/installation_manager.dart';
import 'package:arcane_launcher/feature/modules/selection.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

import 'catalog.dart';
import 'catalog_manager.dart';
import 'source_editor.dart';

Future<CatalogEntry?> showCatalog(
  BuildContext context, {
  bool selectEmulator = false,
}) => showPanel<CatalogEntry>(
  context: context,
  builder: (_) => DesktopPanel(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820, maxHeight: 660),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PanelHeading(
            Text(selectEmulator ? 'Choose emulator' : 'Extension sources'),
          ),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
              child: CatalogView(selectEmulator: selectEmulator),
            ),
          ),
        ],
      ),
    ),
  ),
);

class CatalogView extends StatefulWidget {
  const CatalogView({super.key, this.selectEmulator = false});
  final bool selectEmulator;
  @override
  State<CatalogView> createState() => _CatalogViewState();
}

class _CatalogViewState extends State<CatalogView> {
  final manager = GetIt.instance<CatalogManager>();
  late bool browse = widget.selectEmulator;
  final search = TextEditingController();
  final sourcesScroll = ScrollController();
  ResourceKind? kind;
  String? sourceFilter;
  @override
  void dispose() {
    search.dispose();
    sourcesScroll.dispose();
    super.dispose();
  }

  void edit([CatalogSource? source]) {
    showPanel<void>(
      context: context,
      builder: (_) => SourceEditor(manager, source: source),
    );
  }

  Iterable<String> _moduleReferences(
    ServerEntity server,
    CatalogSource source,
  ) sync* {
    try {
      final selected = readModules(instanceRoot(server));
      for (final m in selected?.values ?? <Json>[]) {
        if (m['catalog']?.startsWith('${source.id}/') == true) {
          yield '${server.name} · ${m["id"]} · ${m["catalog"]}';
        }
      }
    } catch (_) {
      yield '${server.name} · module references unavailable';
    }
  }

  Future<void> remove(CatalogSource source) async {
    final refs = [
      for (final s in manager.environment.servers.servers)
        if (s.catalog?.key.startsWith('${source.id}/') == true)
          '${s.name} · ${s.catalog!.key}',
      for (final s in manager.environment.servers.servers.where(supportsBuild))
        ..._moduleReferences(s, source),
      for (final record in GetIt.instance<InstallationManager>().pending)
        if (record['catalog']?['key']?.startsWith('${source.id}/') == true)
          '${record["name"]} · installation pending',
    ];
    final approved = await showPanel<bool>(
      context: context,
      builder: (ctx) => ReviewPanel(
        title: const Text('Remove source?'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DetailRow(source.id, source.address),
            DetailRow('References', refs.isEmpty ? 'None' : refs.join('\n')),
            const Text(
              'Only the listing is removed. Instances, repositories, configuration and deployed files stay in place. Automatic builds for these instances will pause.',
            ),
          ],
        ),
        actions: [
          ArcaneButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ArcaneButton(
            tone: ButtonTone.danger,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove source'),
          ),
        ],
      ),
    );
    if (approved == true) await manager.remove(source);
  }

  Widget sourceCard(CatalogSource s) {
    final theme = Arcane.of(context);
    final builtIn = s.type == SourceType.bundled;
    return ArcaneCard(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.name, style: theme.textTheme.titleMedium),
          Text(
            '${s.id}  ·  ${s.type == SourceType.official ? "Official index" : s.type.label}  ·  ${s.enabled ? "Enabled" : "Disabled"}  ·  ${s.resources.length} ${s.resources.length == 1 ? "resource" : "resources"}',
            style: theme.textTheme.bodySmall,
          ),
          if (!builtIn) ...[
            const SizedBox(height: 8),
            CopyText(s.address, style: Arcane.code),
            if (s.revision != null)
              CopyText('${s.ref} · ${s.revision}', style: Arcane.code),
            if (s.updated != null)
              Text(
                'Last successful check · ${s.updated!.toLocal().toString().split(".").first}',
              ),
            if (s.warning != null)
              Notice(s.warning!, error: true)
            else if (s.data == null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'No cached listings. Connect and refresh to browse offline.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (s.enabled && s.resources.isNotEmpty)
                ArcaneButton(
                  onPressed: () => setState(() {
                    browse = true;
                    sourceFilter = s.id;
                    search.clear();
                    kind = null;
                  }),
                  child: const Text('Browse'),
                ),
              if (!builtIn) ...[
                ArcaneButton(
                  onPressed: () => edit(s),
                  child: const Text('Refresh'),
                ),
                ArcaneButton(
                  tone: ButtonTone.quiet,
                  onPressed: () =>
                      runAction(context, () => manager.enable(s, !s.enabled)),
                  child: Text(s.enabled ? 'Disable' : 'Enable'),
                ),
                if (s.type.external)
                  ArcaneButton(
                    tone: ButtonTone.quiet,
                    onPressed: () => runAction(context, () => remove(s)),
                    child: const Text('Remove'),
                  ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> details(CatalogEntry entry) async {
    final r = entry.resource;
    final s = entry.source;
    final dep = r.dependency;
    final related = [
      if (r.repository != null)
        for (final other in manager.entries)
          if (other.key != entry.key &&
              other.resource.repositoryKey == r.repositoryKey)
            other,
    ];
    final use = await showPanel<bool>(
      context: context,
      builder: (ctx) => ReviewPanel(
        width: 700,
        scrollable: true,
        title: Text(r.name),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DetailRow('Definition', entry.key, mono: true),
            DetailRow('Source', '${s.name} · ${s.address}'),
            if (s.digest != null)
              DetailRow('Snapshot', s.revision ?? s.digest!, mono: true),
            if (r.description.isNotEmpty) Text(r.description),
            if (r.repository != null)
              DetailRow('Repository', r.repository!, mono: true),
            if (r.branch != null) DetailRow('Branch', r.branch!, mono: true),
            if (r.data['author'] != null)
              DetailRow('Author', '${r.data["author"]} · ★ ${r.data["stars"]}'),
            if (r.data['topics'] != null)
              DetailRow('Topics', r.data['topics'].join(', ')),
            if (dep != null) ...[
              DetailRow(
                'Package',
                '${dep.version} · ${sizeLabel(dep.package.bytes)} · ${dep.type.name}',
              ),
              DetailRow('Download', dep.package.url),
              DetailRow('SHA-256', dep.package.sha256, mono: true),
            ],
            if (s.type != SourceType.bundled)
              const Notice(
                'Unverified listing. Check the repository and publisher before using code or downloads.',
              ),
            if (dep?.system == true)
              const Text(
                'System installers use the pinned version in Environment.',
              ),
            if (related.isNotEmpty) ...[
              const Hairline(),
              Text(
                'Same repository',
                style: Arcane.of(context).textTheme.titleMedium,
              ),
              for (final other in related)
                DetailRow(
                  other.key,
                  '${other.resource.name} · ${other.resource.description}',
                ),
            ],
            if (s.type != SourceType.official)
              Disclosure(
                title: const Text('Definition fields'),
                children: [
                  CopyText(
                    const JsonEncoder.withIndent('  ').convert(r.data),
                    style: Arcane.code,
                  ),
                ],
              ),
          ],
        ),
        actions: [
          ArcaneButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
          if (widget.selectEmulator ||
              dep != null && !dep.system && Platform.isWindows)
            ArcaneButton(
              tone: ButtonTone.primary,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                widget.selectEmulator ? 'Use definition' : 'Review install',
              ),
            ),
        ],
      ),
    );
    if (!mounted || use != true) return;
    if (widget.selectEmulator) {
      Navigator.pop(context, entry);
    } else {
      await runAction(context, () async {
        final task = manager.install(entry);
        await reviewInstall(
          context,
          manager.environment,
          task,
          catalogPackage: dep,
        );
      });
    }
  }

  Widget listings({required bool bounded}) {
    final query = search.text.trim();
    final filter = widget.selectEmulator ? ResourceKind.emulators : kind;
    final items = [
      for (final entry in manager.entries)
        if ((sourceFilter == null || sourceFilter == entry.source.id) &&
            (filter == null || entry.resource.kind == filter) &&
            (query.isEmpty || entry.matches(query)))
          entry,
    ];
    return CustomScrollView(
      key: ValueKey((query, filter)),
      shrinkWrap: !bounded || widget.selectEmulator,
      physics: bounded ? null : const NeverScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (sourceFilter != null)
                ArcaneButton(
                  tone: ButtonTone.quiet,
                  onPressed: () => setState(() => sourceFilter = null),
                  child: Text('Clear filter · $sourceFilter'),
                ),
              if (!widget.selectEmulator)
                Wrap(
                  spacing: 2,
                  runSpacing: 4,
                  children: [
                    for (final k in [null, ...ResourceKind.values])
                      ArcaneSegment(
                        k == null
                            ? 'All'
                            : '${k.name[0].toUpperCase()}${k.name.substring(1)}',
                        selected: kind == k,
                        onSelect: () => setState(() => kind = k),
                      ),
                  ],
                ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  '${items.length} resources · Select a listing to review its source.',
                  style: Arcane.of(context).textTheme.bodySmall,
                ),
              ),
              if (items.isEmpty)
                const Text('No matches. Check filters or refresh a source.'),
            ],
          ),
        ),
        SliverList.builder(
          itemCount: items.length,
          itemBuilder: (context, i) {
            final entry = items[i];
            final r = entry.resource;
            final subtitle = [
              entry.key,
              if (r.repository != null) '${r.repository} ${r.branch ?? ""}',
              if (r.dependency != null)
                '${r.dependency!.version} · Windows x64',
              if (r.data['stars'] != null)
                '★ ${r.data["stars"]} · ${r.data["author"]}',
              if (r.description.isNotEmpty) r.description,
            ];
            return Column(
              children: [
                const Hairline(height: 6),
                ActionRow(
                  title: Text(r.name),
                  subtitle: Text(
                    subtitle.join('\n'),
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                  ),
                  leading: Icon(switch (r.kind) {
                    ResourceKind.emulators => LucideIcons.server,
                    ResourceKind.dependencies => LucideIcons.package,
                    ResourceKind.modules => LucideIcons.blocks,
                    ResourceKind.tools => LucideIcons.wrench,
                    ResourceKind.configs => LucideIcons.settings,
                    ResourceKind.locales => LucideIcons.languages,
                  }),
                  trailing: const Icon(LucideIcons.chevronRight, size: 17),
                  onTap: () => details(entry),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final bounded = constraints.hasBoundedHeight;
      final shrinkModal = widget.selectEmulator;
      final content = SignalBuilder(
        builder: (context) => browse
            ? listings(bounded: bounded)
            : bounded
            ? CupertinoScrollbar(
                controller: sourcesScroll,
                child: ListView(
                  controller: sourcesScroll,
                  padding: const EdgeInsets.only(bottom: 12),
                  children: [
                    if (manager.warning != null)
                      Notice(manager.warning!, error: true),
                    for (final s in manager.sources) sourceCard(s),
                  ],
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (manager.warning != null)
                    Notice(manager.warning!, error: true),
                  for (final s in manager.sources) sourceCard(s),
                ],
              ),
      );
      return Column(
        mainAxisSize: bounded && !shrinkModal
            ? MainAxisSize.max
            : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.selectEmulator) ...[
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    ArcaneSegment(
                      'Sources',
                      selected: !browse,
                      onSelect: () => setState(() => browse = false),
                    ),
                    ArcaneSegment(
                      'Resources',
                      selected: browse,
                      onSelect: () => setState(() {
                        browse = true;
                        search.clear();
                        sourceFilter = null;
                        kind = null;
                      }),
                    ),
                  ],
                ),
                if (!browse)
                  ArcaneButton(
                    tone: ButtonTone.primary,
                    onPressed: edit,
                    child: const Text('Add source'),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          if (browse) ...[
            ArcaneInput(
              icon: LucideIcons.search,
              controller: search,
              placeholder: 'Search names, topics or sources',
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
          ],
          if (bounded && !shrinkModal)
            Expanded(child: content)
          else if (bounded)
            Flexible(child: content)
          else
            content,
        ],
      );
    },
  );
}
