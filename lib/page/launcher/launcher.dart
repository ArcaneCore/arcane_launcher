import 'dart:math';

import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/shell/instance_picker.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/model/service_information.dart';
import 'package:arcane_launcher/page/launcher/component/console.dart';
import 'package:arcane_launcher/page/setting/component/application.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/service_tile.dart';
import 'package:arcane_launcher/widget/start_button.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals/signals_flutter.dart';

class LauncherPage extends StatelessWidget {
  const LauncherPage({super.key, required this.server, required this.navigate});
  final ServerEntity server;
  final ValueChanged<LauncherSection> navigate;

  @override
  Widget build(BuildContext context) {
    final local = server.id != null && server.local;
    final tools = PinnedTools(onManage: () => navigate(LauncherSection.tools));
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide =
            bounds.maxWidth >= MediaQuery.textScalerOf(context).scale(880);
        final compact = bounds.maxHeight < 700;
        final gap = compact ? 16.0 : 24.0;
        final console = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionTitle('Service logs'),
            const SizedBox(height: 12),
            Expanded(child: ServiceConsole(server: server)),
          ],
        );
        return CustomScrollView(
          key: PageStorageKey(('home', server.id)),
          slivers: [
            SliverToBoxAdapter(
              child: _Hero(server: server, compact: compact),
            ),
            SliverPadding(padding: EdgeInsets.only(top: gap)),
            if (server.id == null) const SliverToBoxAdapter(child: _Setup()),
            if (local) ...[
              SliverToBoxAdapter(child: _Services(server: server)),
              SliverPadding(padding: EdgeInsets.only(top: gap)),
              SliverLayoutBuilder(
                builder: (context, metrics) {
                  final height = max(
                    MediaQuery.textScalerOf(context).scale(228),
                    metrics.viewportMainAxisExtent -
                        metrics.precedingScrollExtent,
                  );
                  return SliverToBoxAdapter(
                    child: SizedBox(
                      height: height,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: console),
                          if (wide) ...[
                            SizedBox(width: gap),
                            SizedBox(
                              width: min(320.0, bounds.maxWidth * .28),
                              child: tools,
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
            if (!local || !wide)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(
                    top: server.id == null || local ? gap : 0,
                  ),
                  child: SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(264),
                    child: tools,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.server, required this.compact});
  final ServerEntity server;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final empty = server.id == null;
    final firstRun = empty && GetIt.instance<ServerViewModel>().servers.isEmpty;
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 760;
    final gap = narrow || compact ? 20.0 : 38.0;
    final mode = empty
        ? 'Arcane Launcher'
        : server.local
        ? 'Local instance'
        : 'Client only';
    return ClipRRect(
      borderRadius: Arcane.panelRadius,
      child: Stack(
        children: [
          Positioned.fill(
            child: Image.asset(
              'asset/citadel.png',
              fit: BoxFit.cover,
              alignment: const Alignment(.85, -.48),
              excludeFromSemantics: true,
            ),
          ),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: Arcane.heroGradient),
            ),
          ),
          if (narrow)
            const Positioned.fill(child: ColoredBox(color: Color(0x6210182c))),
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: compact ? 196 : 292),
            child: Padding(
              padding: EdgeInsets.all(gap),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: narrow ? 1 : .68,
                  alignment: Alignment.centerLeft,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            empty
                                ? LucideIcons.castle
                                : server.local
                                ? LucideIcons.server
                                : LucideIcons.monitor,
                            size: 15,
                            color: const Color(0xfff6d59c),
                          ),
                          const SizedBox(width: 9),
                          Flexible(
                            child: Text(
                              mode.toUpperCase(),
                              style: Arcane.eyebrow.copyWith(
                                color: const Color(0xfff6d59c),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Tooltip(
                        message: empty ? '' : server.name,
                        child: Text(
                          empty ? 'Welcome to Arcane' : server.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Georgia',
                            fontFamilyFallback: const ['Microsoft YaHei UI'],
                            fontSize: narrow
                                ? 29
                                : compact
                                ? 37
                                : 45,
                            fontWeight: FontWeight.w700,
                            height: 1.15,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        empty
                            ? firstRun
                                  ? 'Connect an existing server or a game client to get started.'
                                  : 'Select an instance to continue.'
                            : [
                                if (server.version.isNotEmpty) server.version,
                                if (server.realmList.isNotEmpty)
                                  server.realmList,
                                if (server.description.isNotEmpty)
                                  server.description,
                              ].join('   ·   '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xffd1dcef),
                          fontSize: 15,
                        ),
                      ),
                      SizedBox(height: compact ? 20 : 28),
                      if (!empty)
                        ArcaneStartButton(server: server)
                      else
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 16,
                            ),
                          ),
                          onPressed: () => firstRun
                              ? showServerEditor(context)
                              : pickInstance(context),
                          icon: Icon(
                            firstRun ? LucideIcons.plus : LucideIcons.layers,
                            size: 18,
                          ),
                          label: Text(
                            firstRun ? 'Add instance' : 'Choose instance',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Services extends StatelessWidget {
  const _Services({required this.server});
  final ServerEntity server;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final manager = GetIt.instance<ServiceManager>();
    final configured = ServiceKind.values.where(
      (kind) => kind.executable(server).isNotEmpty,
    );
    return Column(
      children: [
        SectionTitle(
          'Services',
          action: SignalBuilder(
            builder: (context) {
              final ready = configured
                  .where(
                    (kind) =>
                        manager.state(server.id, kind).status ==
                        ServiceStatus.running,
                  )
                  .length;
              return Text(
                '$ready of ${configured.length} ready',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, bounds) {
            const gap = 14.0;
            final horizontal =
                bounds.maxWidth >= MediaQuery.textScalerOf(context).scale(750);
            return Wrap(
              spacing: gap,
              runSpacing: 10,
              children: [
                for (final kind in ServiceKind.values)
                  SizedBox(
                    width: horizontal
                        ? (bounds.maxWidth - 2 * gap) / 3
                        : bounds.maxWidth,
                    child: ServiceControl(kind: kind, server: server),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Setup extends StatelessWidget {
  const _Setup();
  @override
  Widget build(BuildContext context) {
    final vm = GetIt.instance<ServerViewModel>();
    final options = [
      (
        LucideIcons.folderInput,
        'Import directory',
        'Register an existing server and its configuration.',
        () => showServerEditor(context),
      ),
      (
        LucideIcons.monitorPlay,
        'Add client only',
        'Connect a game client to a remote realm.',
        () => showServerEditor(context, clientOnly: true),
      ),
      if (!vm.repository.migrated)
        (
          LucideIcons.history,
          'Import legacy settings',
          'Preview your previous servers and shortcuts.',
          () => showMigration(context),
        ),
    ];
    return Column(
      children: [
        const SectionTitle('Get started'),
        const SizedBox(height: 12),
        ArcaneCard(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              for (final (icon, name, description, action) in options)
                ListTile(
                  leading: Icon(
                    icon,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: Text(name),
                  subtitle: Text(description),
                  trailing: const Icon(LucideIcons.chevronRight, size: 18),
                  onTap: action,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
