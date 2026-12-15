import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/installation/wizard.dart';
import 'package:arcane_launcher/feature/shell/launcher_shell.dart';
import 'package:arcane_launcher/feature/shell/instance_picker.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/model/service_information.dart';
import 'package:arcane_launcher/page/setting/component/application.dart';
import 'package:arcane_launcher/page/setting/component/migration.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/service_tile.dart';
import 'package:arcane_launcher/widget/start_button.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

/// Keep the scene fixed as pages change. Shade the reading area below the title.
class LaunchArtwork extends StatelessWidget {
  const LaunchArtwork({super.key, this.reading = false});
  final bool reading;

  @override
  Widget build(BuildContext context) {
    final dark = Arcane.of(context).colorScheme.dark;
    final compact = MediaQuery.sizeOf(context).aspectRatio < 1.2;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          dark ? 'asset/frost.png' : 'asset/gateway.png',
          fit: BoxFit.cover,
          alignment: const Alignment(.65, -.80),
          excludeFromSemantics: true,
          gaplessPlayback: true,
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0, .18, .54, .86, 1],
              colors: [
                Arcane.dusk.withValues(alpha: .97),
                Arcane.dusk.withValues(alpha: .14),
                Arcane.dusk.withValues(alpha: .04),
                Arcane.dusk.withValues(alpha: .88),
                Arcane.dusk,
              ],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              stops: const [0, .44, .74],
              colors: [
                Arcane.dusk.withValues(alpha: dark ? .53 : .83),
                Arcane.dusk.withValues(
                  alpha: compact
                      ? .69
                      : dark
                      ? .27
                      : .51,
                ),
                Arcane.dusk.withValues(alpha: compact ? .63 : 0),
              ],
            ),
          ),
        ),
        if (reading)
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, .14, .56, 1],
                colors: [
                  Color(0x5007101e),
                  Color(0x2607101e),
                  Color(0x8007101e),
                  Color(0x3807101e),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class LauncherPage extends StatelessWidget {
  const LauncherPage({super.key, required this.server, required this.navigate});
  final ServerEntity server;
  final ValueChanged<LauncherSection> navigate;

  @override
  Widget build(BuildContext context) {
    final empty = server.id == null;
    final local = !empty && server.local;
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
        final compact = box.maxWidth < 800 * scale;
        final inset = Arcane.sceneInset(box.maxWidth);
        final short = box.maxHeight < 590 * scale;
        final large = (box.maxWidth * .061).clamp(56.0, 94.0);
        final size = compact
            ? (short ? 30.0 : 38.0)
            : short
            ? 54.0
            : large;
        final maxWidth = (box.maxWidth - 2 * inset) * (compact ? 1 : .62);
        // A long instance name should not push the controls out of the viewport.
        final title = TextPainter(
          text: TextSpan(text: server.name, style: Arcane.display(size)),
          textScaler: MediaQuery.textScalerOf(context),
          textDirection: Directionality.of(context),
        )..layout();
        final factor = (maxWidth * 1.7 / title.width).clamp(.60, 1.0);
        title.dispose();
        return CustomScrollView(
          key: PageStorageKey(('home', server.id)),
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: const Alignment(-1, .14),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: short
                                ? 12
                                : compact
                                ? 24
                                : 36,
                          ),
                          child: FractionallySizedBox(
                            widthFactor: compact ? 1 : .62,
                            alignment: Alignment.centerLeft,
                            child: empty
                                ? _Setup(compact: compact)
                                : _Identity(
                                    server: server,
                                    size: (size * factor).clamp(26.0, 94.0),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    if (!empty) ...[
                      PinnedTools(
                        onManage: () => navigate(LauncherSection.tools),
                      ),
                      SizedBox(height: short ? 8 : 18),
                      Container(
                        height: 1,
                        color: Arcane.imageInk.withValues(alpha: .21),
                      ),
                      if (local)
                        _ServiceDock(
                          server: server,
                          open: () => navigate(LauncherSection.console),
                          compact: compact,
                        )
                      else
                        _RemoteDock(
                          server: server,
                          onOpen: () => navigate(LauncherSection.instance),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Identity extends StatelessWidget {
  const _Identity({required this.server, required this.size});
  final ServerEntity server;
  final double size;
  @override
  Widget build(BuildContext context) {
    final info = [
      server.realmList,
      server.description,
    ].where((s) => s.isNotEmpty).join('   ·   ');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ArcaneHint(
          message: server.name,
          child: Text(
            server.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Arcane.display(size),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          server.details,
          style: const TextStyle(
            color: Arcane.imageInk,
            fontSize: 17,
            height: 1.4,
          ),
        ),
        if (info.isNotEmpty) ...[
          const SizedBox(height: 5),
          ArcaneHint(
            message: info,
            child: Text(
              info,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xffc3d0df), fontSize: 15),
            ),
          ),
        ],
        SizedBox(height: size < 48 ? 20 : 34),
        Wrap(
          spacing: 14,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ArcaneStartButton(server: server),
            _SceneAction(
              label: 'Switch instance',
              icon: LucideIcons.chevronsUpDown,
              tooltip: 'Switch instance  ·  Ctrl+I',
              action: () => pickInstance(context),
            ),
          ],
        ),
      ],
    );
  }
}

class _SceneAction extends StatelessWidget {
  const _SceneAction({
    required this.label,
    required this.icon,
    required this.action,
    this.tooltip,
  });
  final String label;
  final String? tooltip;
  final IconData icon;
  final VoidCallback action;

  @override
  Widget build(BuildContext context) => Pressable(
    onPressed: action,
    tooltip: tooltip,
    fill: Arcane.dusk.withValues(alpha: .56),
    border: Arcane.imageInk.withValues(alpha: .35),
    minHeight: 50,
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: Arcane.imageInk, size: 17),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            label,
            style: const TextStyle(
              color: Arcane.imageInk,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}

class _Setup extends StatelessWidget {
  const _Setup({required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final vm = GetIt.instance<ServerViewModel>();
    final first = vm.servers.isEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          first ? 'Welcome to Arcane' : 'Choose an instance',
          style: Arcane.display(compact ? 38 : 64),
        ),
        const SizedBox(height: 16),
        Text(
          first
              ? 'Add a local server or connect to a remote realm.'
              : 'Select a saved instance or add another.',
          style: const TextStyle(fontSize: 17, color: Arcane.imageInk),
        ),
        const SizedBox(height: 32),
        Wrap(
          spacing: 14,
          runSpacing: 12,
          children: [
            LaunchAction(
              label: first ? 'Import directory' : 'Choose instance',
              icon: first ? LucideIcons.folderOpen : LucideIcons.layers,
              onPressed: () => first
                  ? openWizard(context, SetupMode.existing)
                  : pickInstance(context),
            ),
            if (first) ...[
              _SceneAction(
                label: 'Local ZIP',
                icon: LucideIcons.archive,
                action: () => openWizard(context, SetupMode.zip),
              ),
              _SceneAction(
                label: 'Install from source',
                icon: LucideIcons.gitBranch,
                action: () => openWizard(context, SetupMode.source),
              ),
            ] else
              _SceneAction(
                label: 'Add instance',
                icon: LucideIcons.plus,
                action: () => openWizard(context),
              ),
          ],
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 22,
          runSpacing: 6,
          children: [
            if (first)
              Pressable(
                onPressed: () => showServerEditor(context, clientOnly: true),
                child: const Text(
                  'Add client only',
                  style: TextStyle(
                    color: Arcane.imageInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (!vm.repository.migrated)
              Pressable(
                onPressed: () => showMigration(context),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        'Import legacy settings',
                        style: TextStyle(
                          color: Arcane.imageInk,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    SizedBox(width: 7),
                    Icon(
                      LucideIcons.arrowRight,
                      color: Arcane.imageInk,
                      size: 15,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ServiceDock extends StatelessWidget {
  const _ServiceDock({
    required this.server,
    required this.open,
    required this.compact,
  });
  final ServerEntity server;
  final VoidCallback open;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final manager = GetIt.instance<ServiceManager>();
    final configured = ServiceKind.values.where(
      (kind) => kind.executable(server).isNotEmpty,
    );
    if (configured.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 22),
        child: Wrap(
          spacing: 24,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _SceneAction(
              label: 'Set up local services',
              icon: LucideIcons.slidersHorizontal,
              action: () => showServerEditor(
                context,
                server: server,
                focus: ServerField.directory,
              ),
            ),
            Pressable(
              onPressed: open,
              tooltip: 'Open console  ·  Alt+6',
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Service logs',
                    style: TextStyle(
                      color: Arcane.imageInk,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  SizedBox(width: 8),
                  Icon(
                    LucideIcons.arrowUpRight,
                    size: 16,
                    color: Arcane.imageInk,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final console = Pressable(
      onPressed: open,
      tooltip: 'Open console  ·  Alt+6',
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Service logs',
                  style: TextStyle(
                    color: Arcane.imageInk,
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 5),
                SignalBuilder(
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
                      style: const TextStyle(
                        color: Color(0xffbdccda),
                        fontSize: 13,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          const Icon(
            LucideIcons.arrowUpRight,
            size: 18,
            color: Arcane.imageInk,
          ),
        ],
      ),
    );
    final controls = [
      for (final kind in ServiceKind.values)
        ServiceControl(kind: kind, server: server, onArtwork: true),
    ];
    return Padding(
      padding: EdgeInsets.symmetric(
        vertical: compact || MediaQuery.sizeOf(context).height < 720 ? 6 : 18,
      ),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [console, ...controls],
            )
          : Row(
              children: [
                for (final control in controls) ...[
                  Expanded(child: control),
                  Container(
                    margin: EdgeInsets.symmetric(
                      horizontal: MediaQuery.sizeOf(context).width * .02,
                    ),
                    height: 36,
                    width: 1,
                    color: Arcane.imageInk.withValues(alpha: .2),
                  ),
                ],
                console,
              ],
            ),
    );
  }
}

class _RemoteDock extends StatelessWidget {
  const _RemoteDock({required this.server, required this.onOpen});
  final ServerEntity server;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Row(
      children: [
        Expanded(
          flex: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Game client',
                style: TextStyle(
                  color: Arcane.imageInk,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                server.clientPath.isEmpty
                    ? 'Not configured'
                    : server.clientPath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Arcane.code.copyWith(color: Arcane.imageInk),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: _SceneAction(
            label: 'View instance',
            icon: LucideIcons.arrowRight,
            action: onOpen,
          ),
        ),
      ],
    ),
  );
}
