import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/instance/instance_info.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/shell/activity_panel.dart';
import 'package:arcane_launcher/feature/shell/instance_picker.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/page/config/config.dart';
import 'package:arcane_launcher/page/launcher/launcher.dart';
import 'package:arcane_launcher/page/setting/component/application.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/page/setting/setting.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals/signals_flutter.dart';

/// A single window and a stable focus/scroll scope per visited destination.
/// The rail changes width without reparenting editors or the log console.
class LauncherShell extends StatefulWidget {
  const LauncherShell({super.key});

  @override
  State<LauncherShell> createState() => _LauncherShellState();
}

class _LauncherShellState extends State<LauncherShell> {
  final _scaffold = GlobalKey<ScaffoldState>();
  final _visited = {LauncherSection.home};
  LauncherSection _current = LauncherSection.home;

  final _scopes = {
    for (final section in LauncherSection.values)
      section: FocusScopeNode(debugLabel: section.name),
  };

  @override
  void dispose() {
    for (final node in _scopes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _go(LauncherSection page) {
    if (_scaffold.currentState?.isEndDrawerOpen == true) {
      _scaffold.currentState?.closeEndDrawer();
    }

    setState(() {
      _current = page;
      _visited.add(page);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && page == _current && _scopes[page]!.context != null) {
        _scopes[page]!.requestFocus();
      }
    });
  }

  void _activity() {
    final state = _scaffold.currentState!;
    if (state.isEndDrawerOpen) {
      state.closeEndDrawer();
    } else {
      state.openEndDrawer();
    }
  }

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      final server = GetIt.instance<ServerViewModel>().activeServer;
      final current = _current.visible(server)
          ? _current
          : LauncherSection.home;
      final width = MediaQuery.sizeOf(context).width;
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final compact = width < 980 || width < scale * 860;
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
              showServerEditor(context),
          const SingleActivator(LogicalKeyboardKey.keyI, control: true): () =>
              pickInstance(context),
          const SingleActivator(LogicalKeyboardKey.keyJ, control: true):
              _activity,
          for (final section in LauncherSection.values)
            if (section.visible(server))
              SingleActivator(
                const [
                  LogicalKeyboardKey.digit1,
                  LogicalKeyboardKey.digit2,
                  LogicalKeyboardKey.digit3,
                  LogicalKeyboardKey.digit4,
                  LogicalKeyboardKey.digit5,
                ][section.index],
                alt: true,
              ): () =>
                  _go(section),
        },
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: Scaffold(
            key: _scaffold,
            endDrawer: ActivityPanel(onOpen: () => _go(LauncherSection.home)),
            body: Row(
              children: [
                _Rail(
                  server: server,
                  compact: compact,
                  current: current,
                  onSelect: _go,
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: Column(
                    children: [
                      _Header(server: server, openActivity: _activity),
                      const Divider(),
                      const PortableNotice(),
                      Expanded(child: _workspace(server, current)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _workspace(ServerEntity server, LauncherSection current) {
    return LayoutBuilder(
      builder: (context, bounds) {
        final gap = Arcane.gutter(bounds.maxWidth);
        final vertical = bounds.maxHeight < 720 ? 16.0 : gap;
        return Padding(
          padding: EdgeInsets.fromLTRB(gap, vertical, gap, vertical * .75),
          child: IndexedStack(
            index: current.index,
            sizing: StackFit.expand,
            children: [
              for (final page in LauncherSection.values)
                if (_visited.contains(page) && page.visible(server))
                  FocusScope(
                    key: ValueKey(page),
                    node: _scopes[page],
                    canRequestFocus: page == current,
                    skipTraversal: page != current,
                    descendantsAreFocusable: page == current,
                    child: TickerMode(
                      enabled: page == current,
                      child: _page(page, server),
                    ),
                  )
                else
                  const SizedBox.shrink(),
            ],
          ),
        );
      },
    );
  }

  Widget _page(LauncherSection page, ServerEntity server) => switch (page) {
    LauncherSection.home => LauncherPage(
      key: ValueKey(server.id),
      server: server,
      navigate: _go,
    ),
    LauncherSection.instance => InstanceInfoPage(
      key: ValueKey((server.id, server.root)),
      server: server,
    ),
    LauncherSection.config => ConfigPage(server: server),
    LauncherSection.tools => const ApplicationsPage(),
    LauncherSection.settings => const SettingPage(),
  };
}

class _Header extends StatelessWidget {
  const _Header({required this.server, required this.openActivity});
  final ServerEntity server;
  final VoidCallback openActivity;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      child: LayoutBuilder(
        builder: (context, box) {
          final wide =
              box.maxWidth >= MediaQuery.textScalerOf(context).scale(730);
          final gap = Arcane.gutter(box.maxWidth);
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: gap, vertical: 12),
            child: Row(
              children: [
                SizedBox(
                  width: (box.maxWidth - gap * 2 - 106).clamp(140.0, 300.0),
                  child: Tooltip(
                    message: 'Switch instance  ·  Ctrl+I',
                    child: OutlinedButton(
                      onPressed: () => pickInstance(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.onSurface,
                        side: BorderSide(color: cs.outlineVariant),
                        backgroundColor: cs.surface,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: Row(
                        children: [
                          Icon(LucideIcons.layers, color: cs.primary, size: 18),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              server.id == null
                                  ? 'Select an instance'
                                  : server.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(LucideIcons.chevronsUpDown, size: 16),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Add instance  ·  Ctrl+N',
                  icon: const Icon(LucideIcons.plus, size: 20),
                  onPressed: () => showServerEditor(context),
                ),
                if (wide && server.id != null) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      server.details,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ] else
                  const Spacer(),
                SignalBuilder(
                  builder: (context) {
                    final count =
                        GetIt.instance<ServiceManager>().activity
                            .where((e) => e.active)
                            .length +
                        GetIt.instance<TaskQueue>().tasks
                            .where((t) => t.active)
                            .length;
                    final icon = Badge(
                      isLabelVisible: count > 0,
                      label: Text('$count'),
                      backgroundColor: cs.primary,
                      textColor: cs.onPrimary,
                      child: const Icon(LucideIcons.activity, size: 20),
                    );
                    return Tooltip(
                      message: 'Activity  ·  Ctrl+J',
                      child: wide
                          ? TextButton.icon(
                              onPressed: openActivity,
                              icon: icon,
                              style: TextButton.styleFrom(
                                foregroundColor: cs.onSurface,
                              ),
                              label: const Text('Activity'),
                            )
                          : IconButton(onPressed: openActivity, icon: icon),
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({
    required this.server,
    required this.compact,
    required this.current,
    required this.onSelect,
  });
  final ServerEntity server;
  final bool compact;
  final LauncherSection current;
  final ValueChanged<LauncherSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final settings = GetIt.instance<SettingViewModel>();
    final dark = theme.brightness == Brightness.dark;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    Widget item(
      IconData icon,
      String label,
      VoidCallback action, {
      bool selected = false,
      String? hint,
    }) {
      final color = selected ? cs.primary : cs.onSurfaceVariant;
      return Padding(
        padding: const EdgeInsets.only(bottom: 5),
        child: Tooltip(
          message: hint ?? label,
          child: Semantics(
            selected: selected,
            child: TextButton(
              onPressed: action,
              style: TextButton.styleFrom(
                backgroundColor: selected
                    ? cs.primary.withValues(alpha: .13)
                    : null,
                foregroundColor: color,
                alignment: compact ? Alignment.center : Alignment.centerLeft,
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 0 : 14,
                  vertical: 13,
                ),
              ),
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  Icon(icon, size: 20, semanticLabel: compact ? label : null),
                  if (!compact) ...[
                    const SizedBox(width: 14),
                    Flexible(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget group(String text) => compact
        ? const Divider(height: 28)
        : Padding(
            padding: const EdgeInsets.fromLTRB(14, 24, 0, 12),
            child: Text(
              text,
              style: Arcane.eyebrow.copyWith(color: cs.onSurfaceVariant),
            ),
          );
    return Material(
      color: cs.surfaceContainerLow,
      child: SizedBox(
        width: compact
            ? Arcane.railWidth
            : Arcane.sidebarWidth * scale.clamp(1.0, 1.25),
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.symmetric(
                vertical: 16,
                horizontal: compact ? 0 : 22,
              ),
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  Image.asset(
                    'asset/icon.png',
                    width: 36,
                    height: 36,
                    excludeFromSemantics: true,
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 12),
                    const Flexible(
                      child: Text(
                        'Arcane',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 23,
                          letterSpacing: -.6,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14),
                children: [
                  for (final section in LauncherSection.values)
                    if (section.visible(server)) ...[
                      if (section == LauncherSection.home) group('WORKSPACE'),
                      if (section == LauncherSection.tools) group('LAUNCHER'),
                      item(
                        section.icon,
                        section.title(server),
                        () => onSelect(section),
                        selected: section == current,
                        hint:
                            '${section.title(server)}  ·  Alt+${section.index + 1}',
                      ),
                    ],
                ],
              ),
            ),
            const Divider(),
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 10 : 14,
                10,
                compact ? 10 : 14,
                8,
              ),
              child: item(
                dark ? LucideIcons.sun : LucideIcons.moon,
                dark ? 'Light mode' : 'Dark mode',
                () => runAction(context, settings.toggleBrightness),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
