import 'dart:io';

import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/model/service_activity.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/game_view_model.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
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
        final cs = Theme.of(context).colorScheme;
        final foreground = cs.brightness == Brightness.dark
            ? cs.onPrimary
            : Colors.white;
        final background = cs.primary;
        return Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 10,
          spacing: 16,
          children: [
            Material(
              color: background,
              borderRadius: Arcane.controlRadius,
              clipBehavior: Clip.antiAlias,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: foreground,
                        disabledForegroundColor: foreground,
                        minimumSize: const Size(152, 52),
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                      ),
                      onPressed: busy
                          ? pending.cancellable
                                ? () => game.manager.cancel(
                                    server.id,
                                    activityId: pending.id,
                                  )
                                : null
                          : playable
                          ? () =>
                                runForInstance(context, server, game.startGame)
                          : () => showServerEditor(context, server: server),
                      icon: Icon(
                        busy
                            ? pending.cancellable
                                  ? LucideIcons.x
                                  : LucideIcons.clock
                            : playable
                            ? Icons.play_arrow_rounded
                            : LucideIcons.folderOpen,
                        size: playable ? 26 : 18,
                      ),
                      label: Text(
                        busy
                            ? pending.cancellable
                                  ? 'Cancel'
                                  : 'Working…'
                            : playable
                            ? 'Play'
                            : 'Set up client',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
                        ),
                      ),
                    ),
                  ),
                  if (hasServices) ...[
                    SizedBox(
                      height: 26,
                      child: VerticalDivider(
                        width: 1,
                        color: foreground.withValues(alpha: .32),
                      ),
                    ),
                    PopupMenuButton<_Launch>(
                      tooltip: 'Launch options',
                      enabled: !busy || pending.cancellable,
                      icon: Icon(
                        LucideIcons.chevronDown,
                        color: foreground,
                        size: 20,
                      ),
                      position: PopupMenuPosition.under,
                      onSelected: (option) =>
                          runForInstance(context, server, switch (option) {
                            _Launch.start => game.startServices,
                            _Launch.stop => game.stopServices,
                            _Launch.client => game.startClient,
                          }),
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: _Launch.start,
                          enabled: !busy,
                          child: const Text('Start All Services'),
                        ),
                        const PopupMenuItem(
                          value: _Launch.stop,
                          child: Text('Stop All Services'),
                        ),
                        const PopupMenuDivider(),
                        PopupMenuItem(
                          value: _Launch.client,
                          enabled: playable,
                          child: const Text('Launch Client'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (busy)
              Text(
                pending.step,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        );
      },
    );
  }
}
