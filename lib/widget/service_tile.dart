import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/model/service_information.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/start_button.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

extension ServiceDisplay on ServiceKind {
  String get title => switch (this) {
    ServiceKind.auth => 'Auth Server',
    ServiceKind.world => 'World Server',
    ServiceKind.mysql => 'MySQL',
  };
  IconData get icon => switch (this) {
    ServiceKind.auth => LucideIcons.shieldCheck,
    ServiceKind.world => LucideIcons.globe,
    ServiceKind.mysql => LucideIcons.database,
  };
}

class ServiceControl extends StatelessWidget {
  const ServiceControl({
    super.key,
    required this.kind,
    required this.server,
    this.onArtwork = false,
  });
  final bool onArtwork;
  final ServiceKind kind;
  final ServerEntity server;

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      final manager = GetIt.instance<ServiceManager>();
      final id = server.id!;
      final info = manager.state(id, kind);
      final status = info.status;
      final cs = onArtwork
          ? ArcanePalette(Arcane.gold, true)
          : Arcane.of(context).colorScheme;
      final running = manager.owns(id, kind);
      final observed = status == ServiceStatus.observing;
      final missing = kind.executable(server).isEmpty;
      final waiting =
          status == ServiceStatus.starting || status == ServiceStatus.stopping;
      final pending = manager.pending(id);
      final cancel = pending != null && pending.cancellable && waiting;
      final (indicator, color) = switch (status) {
        ServiceStatus.running => (LucideIcons.circleCheck, Arcane.positive(cs)),
        ServiceStatus.stopped => (LucideIcons.circleMinus, cs.onSurfaceVariant),
        ServiceStatus.observing => (LucideIcons.eye, Arcane.caution(cs)),
        ServiceStatus.unconfirmed => (LucideIcons.clock, Arcane.caution(cs)),
        ServiceStatus.failed => (LucideIcons.circleAlert, cs.error),
        _ => (LucideIcons.clock, cs.primary),
      };
      final action = cancel
          ? 'Cancel startup'
          : missing
          ? 'Configure'
          : observed
          ? 'Refresh'
          : running
          ? 'Stop'
          : 'Start';
      void act() {
        if (missing) {
          showServerEditor(
            context,
            server: server,
            focus: ServerField.service(kind),
          );
        } else if (cancel) {
          manager.cancel(id, activityId: pending.id);
        } else {
          final snapshot = server.copyWith();
          runForInstance(
            context,
            server,
            () => observed
                ? manager.refresh(snapshot)
                : running
                ? manager.stop(snapshot, only: kind)
                : manager.start(snapshot, only: kind),
          );
        }
      }

      final label = missing
          ? 'Not configured'
          : [
              status.label,
              if (info.processIds.isNotEmpty)
                'PID ${info.processIds.join(', ')}',
            ].join(' · ');
      return ArcaneHint(
        message: info.reason.isEmpty ? '${kind.title} · $label' : info.reason,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(
            children: [
              if (!onArtwork) ...[
                Icon(kind.icon, size: 20, color: cs.onSurfaceVariant),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kind.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Arcane.of(context).textTheme.titleMedium
                          .copyWith(color: cs.onSurface),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Icon(indicator, size: 14, color: color),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: color,
                              fontSize: 13,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              ArcaneIconButton(
                onPressed: pending != null && !cancel ? null : act,
                tooltip: '$action ${kind.title}',
                fill: onArtwork ? Arcane.imageInk.withValues(alpha: .09) : null,
                ink: running ? color : cs.onSurfaceVariant,
                icon: Icon(
                  cancel
                      ? LucideIcons.x
                      : missing
                      ? LucideIcons.slidersHorizontal
                      : observed
                      ? LucideIcons.refreshCw
                      : LucideIcons.power,
                  size: 18,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
