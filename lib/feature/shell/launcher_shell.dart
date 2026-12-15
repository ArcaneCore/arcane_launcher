import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/instance/instance_info.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/shell/activity_panel.dart';
import 'package:arcane_launcher/feature/shell/instance_picker.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/page/config/config.dart';
import 'package:arcane_launcher/page/launcher/component/console.dart';
import 'package:arcane_launcher/page/launcher/launcher.dart';
import 'package:arcane_launcher/page/setting/component/application.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/feature/installation/wizard.dart';
import 'package:arcane_launcher/page/setting/setting.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

Future<void> openWizard(
  BuildContext context, [
  SetupMode? mode,
  bool playerbots = false,
]) async {
  final shell = context.findAncestorStateOfType<_LauncherShellState>();
  hideFeedback(context);
  final done = await Navigator.of(context).push<bool>(
    PageRouteBuilder(
      pageBuilder: (_, _, _) =>
          InstallationWizard(initial: mode, playerbots: playerbots),
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    ),
  );
  if (done == true && shell != null && shell.mounted) {
    shell._go(LauncherSection.home);
  }
}

/// A single window and a stable focus/scroll scope per visited destination.
/// Navigation can collapse without reparenting editors or the console.
class LauncherShell extends StatefulWidget {
  const LauncherShell({super.key});

  @override
  State<LauncherShell> createState() => _LauncherShellState();
}

class _LauncherShellState extends State<LauncherShell> {
  bool _activityOpen = false;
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
    hideFeedback(context);
    if (_activityOpen) Navigator.of(context).pop();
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

  Future<void> _activity() async {
    if (_activityOpen) return;
    _activityOpen = true;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close activity',
      barrierColor: const Color(0x77040b16),
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyJ, control: true): () =>
              Navigator.pop(context),
        },
        child: Focus(
          autofocus: true,
          child: PanelBackdrop(
            child: Align(
              alignment: Alignment.centerRight,
              child: ActivityPanel(
                onOpen: () {
                  _activityOpen = false;
                  _go(LauncherSection.home);
                },
              ),
            ),
          ),
        ),
      ),
      transitionBuilder: (context, animation, _, child) => SlideTransition(
        position: Tween(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
        child: child,
      ),
    );
    _activityOpen = false;
  }

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      final server = GetIt.instance<ServerViewModel>().activeServer;
      final current = _current.visible(server)
          ? _current
          : LauncherSection.home;
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
              openWizard(context),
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
                  LogicalKeyboardKey.digit6,
                ][section.index],
                alt: true,
              ): () =>
                  _go(section),
        },
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: LaunchArtwork(reading: current != LauncherSection.home),
              ),
              Column(
                children: [
                  _Navigation(
                    server: server,
                    current: current,
                    onSelect: _go,
                    openActivity: _activity,
                  ),
                  const PortableNotice(),
                  Expanded(child: _workspace(server, current)),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _workspace(ServerEntity server, LauncherSection current) {
    return LayoutBuilder(
      builder: (context, bounds) {
        final gap = bounds.maxWidth < 1050
            ? Arcane.gutter(bounds.maxWidth)
            : Arcane.sceneInset(bounds.maxWidth);
        final vertical = (bounds.maxHeight * .065 - 18).clamp(10.0, 60.0);
        return IndexedStack(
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
                    child: Padding(
                      padding: page == LauncherSection.home
                          ? EdgeInsets.zero
                          : EdgeInsets.fromLTRB(
                              gap,
                              vertical,
                              gap,
                              vertical * .75,
                            ),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: page == LauncherSection.home
                                ? double.infinity
                                : 1440,
                          ),
                          child: _page(page, server),
                        ),
                      ),
                    ),
                  ),
                )
              else
                const SizedBox.shrink(),
          ],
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
    LauncherSection.console => ServiceConsole(
      key: ValueKey(server.id),
      server: server,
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

class _Navigation extends StatelessWidget {
  const _Navigation({
    required this.server,
    required this.current,
    required this.onSelect,
    required this.openActivity,
  });
  final ServerEntity server;
  final LauncherSection current;
  final ValueChanged<LauncherSection> onSelect;
  final VoidCallback openActivity;

  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final dark = theme.brightness == Brightness.dark;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    final width = MediaQuery.sizeOf(context).width;
    final home = current == LauncherSection.home;
    final full = width >= scale * 1000;
    final compact = width < 720 || width < scale * 540;
    const ink = ArcanePalette.white;
    const muted = Color(0xffd8e1ec);
    const active = Arcane.gold;
    Widget tab(LauncherSection section) {
      final selected = section == current;
      final title = section.title(server);
      final label = full && section != LauncherSection.settings;
      final color = selected ? active : muted;
      return Pressable(
        selected: selected,
        tooltip: '$title  ·  Alt+${section.index + 1}',
        onPressed: () => onSelect(section),
        padding: EdgeInsets.symmetric(
          horizontal: label
              ? 14
              : compact
              ? 7
              : 10,
        ),
        child: Container(
          alignment: Alignment.center,
          height: label ? 44 : 36,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 2,
                color: selected ? color : ArcanePalette.transparent,
              ),
            ),
          ),
          child: label
              ? Text(
                  title,
                  style: theme.textTheme.titleMedium.copyWith(
                    fontSize: 15,
                    color: color,
                  ),
                )
              : Icon(
                  section.icon,
                  size: 18,
                  color: color,
                  semanticLabel: title,
                ),
        ),
      );
    }

    return ColoredBox(
      color: ArcanePalette.transparent,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 28,
          vertical: compact ? 8 : 12,
        ),
        child: Row(
          children: [
            if (!compact) ...[
              CustomPaint(
                size: const Size.square(28),
                painter: const ArcaneMark(Arcane.gold),
              ),
              const SizedBox(width: 10),
              Text(
                'Arcane',
                style: theme.textTheme.headlineSmall.copyWith(
                  fontSize: 22,
                  color: ink,
                  letterSpacing: -.8,
                ),
              ),
              SizedBox(width: full ? 38 : 14),
            ],
            for (final section in const [
              LauncherSection.home,
              LauncherSection.console,
              LauncherSection.instance,
              LauncherSection.config,
              LauncherSection.tools,
            ])
              if (section.visible(server)) tab(section),
            const SizedBox(width: 8),
            Expanded(
              child: home
                  ? const SizedBox.shrink()
                  : Align(
                      alignment: Alignment.centerRight,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 182),
                        child: Pressable(
                          tooltip: 'Switch instance  ·  Ctrl+I',
                          onPressed: () => pickInstance(context),
                          border: const Color(0x50ffffff),
                          fill: const Color(0x99071020),
                          minHeight: 36,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          child: Row(
                            children: [
                              if (!compact) ...[
                                Icon(
                                  LucideIcons.layers,
                                  size: 15,
                                  color: muted,
                                ),
                                const SizedBox(width: 9),
                              ],
                              Expanded(
                                child: Text(
                                  server.id == null
                                      ? 'Select an instance'
                                      : server.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge.copyWith(
                                    color: ink,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 5),
                              const Icon(
                                LucideIcons.chevronsUpDown,
                                size: 14,
                                color: muted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
            if (!home)
              ArcaneIconButton(
                tooltip: 'Add instance  ·  Ctrl+N',
                ink: muted,
                icon: const Icon(LucideIcons.plus),
                onPressed: () => openWizard(context),
              ),
            if (!home && !compact)
              Container(
                height: 22,
                width: 1,
                margin: const EdgeInsets.symmetric(horizontal: 7),
                color: const Color(0x44ffffff),
              ),
            SignalBuilder(
              builder: (context) {
                final count =
                    GetIt.instance<ServiceManager>().activity
                        .where((e) => e.active)
                        .length +
                    GetIt.instance<TaskQueue>().tasks
                        .where((t) => t.active)
                        .length;
                return Pressable(
                  tooltip: 'Activity  ·  Ctrl+J',
                  onPressed: openActivity,
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 7 : 10,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.activity,
                        size: 19,
                        color: count > 0 ? active : muted,
                      ),
                      if (full && home) ...[
                        const SizedBox(width: 8),
                        Text(
                          'Activity',
                          style: theme.textTheme.titleSmall.copyWith(
                            color: ink,
                          ),
                        ),
                      ],
                      if (count > 0) ...[
                        const SizedBox(width: 5),
                        Text(
                          '$count',
                          style: theme.textTheme.labelMedium.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: active,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
            tab(LauncherSection.settings),
            ArcaneIconButton(
              tooltip: dark ? 'Light mode' : 'Dark mode',
              ink: muted,
              icon: Icon(dark ? LucideIcons.sun : LucideIcons.moon),
              onPressed: () => runAction(
                context,
                GetIt.instance<SettingViewModel>().toggleBrightness,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
