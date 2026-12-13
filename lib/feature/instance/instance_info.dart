import 'dart:io';

import 'package:arcane_launcher/emulator/azeroth_core.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/version_card.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

class InstanceInfoPage extends StatefulWidget {
  const InstanceInfoPage({super.key, required this.server});
  final ServerEntity server;

  @override
  State<InstanceInfoPage> createState() => _InstanceInfoPageState();
}

class _InstanceInfoPageState extends State<InstanceInfoPage> {
  late Future<SourceEvidence> _evidence = _inspect();
  final _warnings = <String>[];

  Future<SourceEvidence> _inspect() {
    final server = widget.server;
    _warnings.clear();
    if (!server.local || server.root.isEmpty) {
      return Future.value(SourceEvidence());
    }
    // The discovery adapter may enrich the snapshot. Never change the
    // registered management mode in response to a read-only inspection.
    return AzerothCore().inspect(server.copyWith(), _warnings);
  }

  @override
  void didUpdateWidget(InstanceInfoPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.server != widget.server) _evidence = _inspect();
  }

  @override
  Widget build(BuildContext context) {
    final server = widget.server;
    final paths = {
      if (server.local) 'Instance directory': server.root,
      'Game client': server.clientPath,
      if (server.hasSource) ...{
        'Source directory': server.sourcePath,
        'Build directory': server.buildPath,
      },
      if (server.local) ...{
        'World Server': server.worldServerPath,
        'World configuration': server.worldServerConfig,
        'World log': server.worldServerLog,
        'Auth Server': server.authServerPath,
        'Auth configuration': server.authServerConfig,
        'Auth log': server.authServerLog,
        'MySQL': server.mysqldPath,
        'MySQL configuration': server.mysqlConfig,
        'MySQL data': server.mysqlData,
      },
    };
    return ListView(
      children: [
        PageHeading(
          LauncherSection.instance.title(server),
          subtitle: server.name,
          action: OutlinedButton.icon(
            onPressed: () => showServerEditor(context, server: server),
            icon: const Icon(LucideIcons.pencil, size: 16),
            label: const Text('Edit instance'),
          ),
        ),
        if (supportsBuild(server)) ...[
          VersionCard(key: ValueKey((server.id, server.root)), server: server),
          const SizedBox(height: 16),
        ],
        ArcaneCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                server.details,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              SelectableText('Instance ID  ·  ${server.id}'),
              if (server.realmList.isNotEmpty)
                SelectableText('Realm  ·  ${server.realmList}'),
              if (server.local && !server.hasSource)
                const Text('User-supplied installation'),
              if (server.hasSource)
                Text('Source policy  ·  ${server.sourcePolicy}'),
              FutureBuilder<SourceEvidence>(
                future: _evidence,
                builder: (context, snapshot) {
                  final source = snapshot.data;
                  if (source == null) return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (server.hasSource && source.origin.isNotEmpty)
                        SelectableText('Origin  ·  ${source.origin}'),
                      if (server.hasSource && source.branch.isNotEmpty)
                        SelectableText('Branch  ·  ${source.branch}'),
                      if (source.modules.isNotEmpty) ...[
                        const Divider(height: 24),
                        const SectionTitle('Detected modules'),
                        for (final module in source.modules.entries)
                          SelectableText('${module.key}  ·  ${module.value}'),
                      ],
                      for (final warning in _warnings) Text(warning),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SectionTitle(
          'Paths',
          action: TextButton.icon(
            icon: const Icon(LucideIcons.refreshCw, size: 16),
            onPressed: () => setState(() => _evidence = _inspect()),
            label: const Text('Recheck paths'),
          ),
        ),
        const SizedBox(height: 8),
        ArcaneCard(
          child: Column(
            children: [
              for (final (index, entry) in paths.entries.indexed) ...[
                if (index != 0) const Divider(height: 16),
                _PathRow(
                  key: ValueKey((entry.key, entry.value)),
                  label: entry.key,
                  path: entry.value,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _PathRow extends StatefulWidget {
  const _PathRow({super.key, required this.label, required this.path});
  final String label, path;
  @override
  State<_PathRow> createState() => _PathRowState();
}

class _PathRowState extends State<_PathRow> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final path = widget.path;
    final empty = path.isEmpty;
    final present =
        !empty &&
        FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;
    final cs = Theme.of(context).colorScheme;
    final status = empty
        ? 'Not configured'
        : present
        ? 'Found'
        : 'Missing';
    return Row(
      children: [
        Icon(
          present
              ? LucideIcons.circleCheck
              : empty
              ? LucideIcons.circleMinus
              : LucideIcons.circleAlert,
          color: present
              ? Arcane.positive(cs)
              : empty
              ? cs.onSurfaceVariant
              : cs.error,
          size: 18,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${widget.label}  ·  $status',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (!empty)
                expanded
                    ? SelectableText(path)
                    : Text(
                        path,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
            ],
          ),
        ),
        if (!empty) ...[
          IconButton(
            tooltip: expanded ? 'Collapse path' : 'Expand path',
            onPressed: () => setState(() => expanded = !expanded),
            icon: Icon(
              expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
              size: 16,
            ),
          ),
          IconButton(
            tooltip: 'Copy ${widget.label}',
            icon: const Icon(LucideIcons.copy, size: 16),
            onPressed: () => Clipboard.setData(ClipboardData(text: path)),
          ),
        ],
      ],
    );
  }
}
