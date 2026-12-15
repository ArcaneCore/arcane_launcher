import 'dart:io';

import 'package:arcane_launcher/emulator/azeroth_core.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/environment/task_tile.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/feature/installation/data_panel.dart';
import 'package:arcane_launcher/feature/modules/module_panel.dart';
import 'package:arcane_launcher/feature/recovery/recovery_panel.dart';
import 'package:arcane_launcher/feature/shell/launcher_shell.dart';
import 'package:arcane_launcher/feature/installation/wizard.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/feature/version/version_card.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/tag.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

class InstanceInfoPage extends StatefulWidget {
  const InstanceInfoPage({super.key, required this.server});
  final ServerEntity server;

  @override
  State<InstanceInfoPage> createState() => _InstanceInfoPageState();
}

class _InstanceInfoPageState extends State<InstanceInfoPage> {
  late Future<SourceEvidence> _evidence = _inspect();
  final _versionKey = GlobalKey();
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
        Builder(
          builder: (context) {
            final size = MediaQuery.sizeOf(context);
            final headingGap = size.height < 640 || size.width < 800
                ? 12.0
                : 26.0;
            return Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 8,
              children: [
                PageHeading(LauncherSection.instance.title(server)),
                if (server.local && server.root.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(bottom: headingGap),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        ArcaneButton(
                          onPressed: () => showPanel<void>(
                            context: context,
                            builder: (_) =>
                                RecoveryPanel(server: server.copyWith()),
                          ),
                          child: const Text('Backups & recovery'),
                        ),
                        ArcaneButton(
                          onPressed: () async {
                            final create = await showPanel<bool>(
                              context: context,
                              builder: (_) => ModulePanel(
                                server: server.copyWith(),
                                discovery: _evidence,
                              ),
                            );
                            if (create == true && context.mounted) {
                              await openWizard(context, SetupMode.source, true);
                            }
                          },
                          child: const Text('Modules'),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        LayoutBuilder(
          builder: (context, box) {
            final name = Text(
              server.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Arcane.display(26)
                  .copyWith(color: Arcane.of(context).colorScheme.onSurface),
            );
            final edit = ArcaneButton(
              tone: supportsBuild(server)
                  ? ButtonTone.secondary
                  : ButtonTone.primary,
              onPressed: () => showServerEditor(context, server: server),
              child: const Text('Edit instance'),
            );
            final mode = Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  server.local ? server.displayAdapter : 'Game client',
                  style: Arcane.of(context).textTheme.titleMedium,
                ),
                ArcaneTag(
                  label: server.displayMode,
                  color: Arcane.of(context).colorScheme.primary,
                ),
                if (server.version.isNotEmpty)
                  Text(
                    server.version,
                    style: Arcane.of(context).textTheme.bodySmall,
                  ),
              ],
            );
            final identifiers = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (server.local && !server.hasSource)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      'User-supplied installation',
                      style: Arcane.of(context).textTheme.bodySmall,
                    ),
                  ),
                DetailRow('Instance ID', '${server.id}', mono: true),
                if (server.realmList.isNotEmpty)
                  DetailRow('Realm', server.realmList, mono: true),
                if (server.hasSource)
                  DetailRow(
                    'Source policy',
                    server.sourcePolicy.isEmpty
                        ? 'Developer'
                        : '${server.sourcePolicy[0].toUpperCase()}${server.sourcePolicy.substring(1)}',
                  ),
                if (server.hasSource && server.catalog != null) ...[
                  DetailRow('Installed from', server.catalog!.key, mono: true),
                  DetailRow(
                    'Original repository',
                    '${server.catalog!.repository} · ${server.catalog!.branch}',
                    mono: true,
                  ),
                ],
              ],
            );
            final summary = ArcaneCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LayoutBuilder(
                    builder: (context, area) {
                      final scale = MediaQuery.textScalerOf(context).scale(1);
                      if (area.maxWidth >= scale * 910) {
                        return Row(
                          children: [
                            Expanded(
                              flex: 4,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  name,
                                  const SizedBox(height: 10),
                                  mode,
                                ],
                              ),
                            ),
                            const SizedBox(width: 24),
                            Expanded(flex: 6, child: identifiers),
                            const SizedBox(width: 24),
                            edit,
                          ],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (area.maxWidth >= scale * 315)
                            Row(
                              children: [
                                Expanded(child: name),
                                const SizedBox(width: 12),
                                edit,
                              ],
                            )
                          else ...[
                            name,
                            const SizedBox(height: 10),
                            edit,
                          ],
                          const SizedBox(height: 10),
                          mode,
                          const Hairline(height: 28),
                          identifiers,
                        ],
                      );
                    },
                  ),
                  FutureBuilder<SourceEvidence>(
                    future: _evidence,
                    builder: (context, snapshot) {
                      final source = snapshot.data;
                      if (snapshot.hasError) {
                        return Notice('${snapshot.error}', error: true);
                      }
                      if (source == null) return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (server.hasSource && source.origin.isNotEmpty)
                            DetailRow('Origin', source.origin, mono: true),
                          if (server.hasSource && source.branch.isNotEmpty)
                            DetailRow('Branch', source.branch, mono: true),
                          if (source.modules.isNotEmpty) ...[
                            const Hairline(height: 24),
                            const SectionTitle('Detected modules'),
                            for (final module in source.modules.entries)
                              DetailRow(module.key, module.value, mono: true),
                          ],
                          for (final warning in _warnings) Notice(warning),
                        ],
                      );
                    },
                  ),
                ],
              ),
            );
            if (!supportsBuild(server)) return summary;
            final build = VersionCard(key: _versionKey, server: server);
            if (box.maxWidth >= MediaQuery.textScalerOf(context).scale(1020)) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 8, child: build),
                  const SizedBox(width: 20),
                  Expanded(flex: 5, child: summary),
                ],
              );
            }
            return Column(
              children: [build, const SizedBox(height: 16), summary],
            );
          },
        ),
        if (!supportsBuild(server) && server.id != null)
          SignalBuilder(
            builder: (context) {
              final env = GetIt.instance<EnvironmentManager>();
              final task = env.queue.tasks
                  .where((t) => t.instanceId == server.id)
                  .firstOrNull;
              if (task == null) return const SizedBox.shrink();
              return ArcaneCard(
                margin: const EdgeInsets.only(top: 18),
                child: TaskTile(
                  key: ValueKey(task.id),
                  manager: env,
                  task: task,
                ),
              );
            },
          ),
        const SizedBox(height: 18),
        ArcaneCard(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Column(
            children: [
              SectionTitle(
                'Paths',
                action: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (server.local && server.root.isNotEmpty)
                      ExtractButton(server: server),
                    ArcaneButton(
                      tone: ButtonTone.quiet,
                      onPressed: () => setState(() => _evidence = _inspect()),
                      child: const Text('Recheck paths'),
                    ),
                  ],
                ),
              ),
              const Hairline(height: 14),
              for (final (index, entry) in paths.entries.indexed) ...[
                if (index != 0) const Hairline(),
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
    final cs = Arcane.of(context).colorScheme;
    final status = empty
        ? 'Not configured'
        : present
        ? 'Found'
        : 'Missing';
    final color = present
        ? Arcane.positive(cs)
        : empty
        ? cs.onSurfaceVariant
        : cs.error;
    final tag = ArcaneTag(
      label: status,
      color: color,
      icon: present
          ? LucideIcons.circleCheck
          : empty
          ? LucideIcons.circleMinus
          : LucideIcons.circleAlert,
    );
    final label = Text(
      widget.label,
      style: Arcane.of(context).textTheme.titleSmall,
    );
    final file = expanded
        ? CopyText(path, style: Arcane.code)
        : Text(
            path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Arcane.code.copyWith(color: cs.onSurfaceVariant),
          );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!empty) ...[
          ArcaneIconButton(
            semanticLabel: expanded ? 'Collapse path' : 'Expand path',
            onPressed: () => setState(() => expanded = !expanded),
            icon: Icon(
              expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
              size: 16,
            ),
          ),
          ArcaneIconButton(
            semanticLabel: 'Copy ${widget.label}',
            icon: const Icon(LucideIcons.copy, size: 16),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: path));
              if (!context.mounted) return;
              showFeedback(context, 'Path copied');
            },
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final scale = MediaQuery.textScalerOf(context).scale(1);
          if (bounds.maxWidth < scale * 680) {
            return Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [label, tag],
                      ),
                      if (!empty) ...[const SizedBox(height: 6), file],
                    ],
                  ),
                ),
                actions,
              ],
            );
          }
          return Row(
            children: [
              SizedBox(width: 172 * scale, child: label),
              Expanded(
                child: empty
                    ? Text(
                        '—',
                        style: Arcane.code.copyWith(
                          color: cs.onSurfaceVariant.withValues(alpha: .45),
                        ),
                      )
                    : file,
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 145 * scale,
                child: Align(alignment: Alignment.centerLeft, child: tag),
              ),
              if (empty) const SizedBox(width: 72) else actions,
            ],
          );
        },
      ),
    );
  }
}
