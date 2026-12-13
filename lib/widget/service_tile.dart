import 'package:arcane_launcher/model/service_information.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/service_view_model.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:arcane_launcher/widget/switch.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals/signals_flutter.dart';

class ServiceControl extends StatelessWidget {
  const ServiceControl({
    super.key,
    required this.service,
    required this.name,
    required this.icon,
  });
  final ServiceViewModel service;
  final String name;
  final IconData icon;

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      final server = service.servers.activeServer;
      final info = service.info;
      final status = info.status;
      final busy = service.manager.loading(server.id);
      final canCancel = busy && status == ServiceStatus.starting;
      final disabled = busy && !canCancel;
      final observed = status == ServiceStatus.observing;
      final warning = observed || status == ServiceStatus.failed;
      final tile = ServiceTile(
        active: !observed && info.processIds.isNotEmpty,
        leading: Icon(
          warning ? Icons.warning_amber : icon,
          color: warning ? Theme.of(context).colorScheme.error : null,
        ),
        loading: disabled,
        name: name,
        detail: [
          status.label,
          if (info.processIds.isNotEmpty) 'PID ${info.processIds.join(', ')}',
        ].join(' · '),
        trailing: disabled && status != ServiceStatus.stopping
            ? const Icon(Icons.lock_outline)
            : observed
            ? const Icon(Icons.refresh)
            : canCancel
            ? const Icon(Icons.cancel_outlined)
            : null,
        onChanged: () {
          if (canCancel) {
            service.manager.cancel(server.id);
          } else {
            runAction(
              context,
              () => observed
                  ? service.manager.refresh(server)
                  : service.toggle(server),
            );
          }
        },
      );
      return Tooltip(
        message: canCancel
            ? 'Cancel Startup'
            : info.reason.isEmpty
            ? status.label
            : info.reason,
        child: tile,
      );
    },
  );
}

class ServiceTile extends StatelessWidget {
  const ServiceTile({
    super.key,
    this.active = false,
    this.leading,
    this.loading = false,
    required this.name,
    this.detail,
    this.trailing,
    this.onChanged,
  });

  final bool active;
  final Widget? leading;
  final bool loading;
  final String name;
  final String? detail;
  final Widget? trailing;
  final void Function()? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface.withValues(alpha: 0.5);
    final defaultTrailing = ArcaneSwitch(
      loading: loading,
      value: active,
      onChanged: handleChange,
    );
    var cursor = SystemMouseCursors.click;
    if (loading) {
      cursor = SystemMouseCursors.forbidden;
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: handleTap,
      child: MouseRegion(
        cursor: cursor,
        child: Container(
          alignment: Alignment.center,
          height: Arcane.controlHeight,
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: Arcane.space8),
              ],
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (detail != null)
                      Text(
                        detail!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: onSurface,
                          fontSize: 11,
                          height: 1.1,
                        ),
                      ),
                  ],
                ),
              ),
              trailing ?? defaultTrailing,
            ],
          ),
        ),
      ),
    );
  }

  void handleChange(bool value) {
    onChanged?.call();
  }

  void handleTap() {
    if (loading) return;
    onChanged?.call();
  }
}

class ServiceTileDivider extends StatelessWidget {
  const ServiceTileDivider({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final onSurface = colorScheme.onSurface.withValues(alpha: 0.5);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Arcane.space32,
        vertical: Arcane.space8,
      ),
      child: Text(label, style: TextStyle(color: onSurface)),
    );
  }
}
