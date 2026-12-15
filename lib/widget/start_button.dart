import 'dart:io';

import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/model/service_activity.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/game_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/menu.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

/// Don't show instance A's error over a different instance, or treat an
/// explicit cancellation as a launch error. The activity still records it.
Future<void> runForInstance(
  BuildContext context,
  ServerEntity server,
  Future<void> Function() action,
) async {
  final game = GetIt.instance<GameViewModel>();
  if (game.servers.activeServer.id != server.id) return;
  ServiceActivity? latest() =>
      game.manager.activity.where((a) => a.instanceId == server.id).firstOrNull;
  final last = latest()?.id;
  await runAction(
    context,
    action,
    reportError: () {
      final entry = latest();
      return server.id == game.servers.activeServer.id &&
          (entry?.id == last || entry?.status != ActivityStatus.cancelled);
    },
  );
}

enum _Launch { start, stop, client }

class ArcaneStartButton extends StatelessWidget {
  const ArcaneStartButton({super.key, required this.server});
  final ServerEntity server;

  @override
  Widget build(BuildContext context) {
    final game = GetIt.instance<GameViewModel>();
    final hasServices =
        server.local &&
        ServiceKind.values.any((s) => s.executable(server).isNotEmpty);
    final client =
        server.clientPath.isNotEmpty && File(server.clientPath).existsSync();
    return SignalBuilder(
      builder: (context) {
        final pending = game.manager.pending(server.id);
        final busy = pending != null;
        final playable = !busy && client;
        final label = busy
            ? pending.cancellable
                  ? 'Cancel'
                  : 'Working…'
            : playable
            ? 'Play'
            : 'Set up client';
        final icon = busy
            ? pending.cancellable
                  ? LucideIcons.x
                  : LucideIcons.clock
            : playable
            ? LucideIcons.play
            : LucideIcons.folderOpen;
        final options = hasServices
            ? ArcaneMenu<_Launch>(
                enabled: !busy || pending.cancellable,
                semanticLabel: 'Launch options',
                fill: Arcane.gold,
                alignEnd: true,
                width: 212,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 15,
                ),
                onSelected: (option) =>
                    runForInstance(context, server, switch (option) {
                      _Launch.start => game.startServices,
                      _Launch.stop => game.stopServices,
                      _Launch.client => game.startClient,
                    }),
                choices: [
                  MenuChoice(
                    _Launch.start,
                    'Start All Services',
                    enabled: !busy,
                    icon: LucideIcons.play,
                  ),
                  const MenuChoice(
                    _Launch.stop,
                    'Stop All Services',
                    icon: LucideIcons.square,
                  ),
                  MenuChoice(
                    _Launch.client,
                    'Launch Client',
                    enabled: playable,
                    icon: LucideIcons.monitor,
                  ),
                ],
                child: const Icon(
                  LucideIcons.chevronDown,
                  color: Arcane.onGold,
                  size: 18,
                ),
              )
            : null;
        return Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            LaunchAction(
              label: label,
              icon: icon,
              options: options,
              onPressed: busy
                  ? pending.cancellable
                        ? () => game.manager.cancel(
                            server.id,
                            activityId: pending.id,
                          )
                        : null
                  : playable
                  ? () => runForInstance(context, server, game.startGame)
                  : () => showServerEditor(
                      context,
                      server: server,
                      focus: ServerField.client,
                    ),
            ),
            if (busy)
              Text(
                pending.step,
                style: const TextStyle(color: ArcanePalette.white),
              ),
          ],
        );
      },
    );
  }
}

class LaunchAction extends StatelessWidget {
  const LaunchAction({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.options,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final Widget? options;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Arcane.gold,
      borderRadius: Arcane.controlRadius,
      border: Border.all(color: ArcanePalette.white.withValues(alpha: .25)),
      boxShadow: [
        BoxShadow(
          color: ArcanePalette.black.withValues(alpha: .18),
          blurRadius: 18,
          offset: const Offset(0, 5),
        ),
      ],
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Pressable(
            onPressed: onPressed,
            fill: Arcane.gold,
            minHeight: 50,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 112),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: Arcane.onGold, size: 18),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      label,
                      style: const TextStyle(
                        fontSize: 17,
                        color: Arcane.onGold,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (options != null) ...[
          Container(
            width: 1,
            height: 22,
            color: Arcane.onGold.withValues(alpha: .24),
          ),
          options!,
        ],
      ],
    ),
  );
}
