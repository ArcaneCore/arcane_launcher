import 'package:arcane_launcher/core/service_log.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/log_view.dart';
import 'package:arcane_launcher/widget/service_tile.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals/signals_flutter.dart';

class ServiceConsole extends StatelessWidget {
  const ServiceConsole({super.key, required this.server});
  final ServerEntity server;

  @override
  Widget build(BuildContext context) {
    const services = [ServiceKind.world, ServiceKind.auth, ServiceKind.mysql];
    final initial = services.indexWhere(
      (kind) =>
          kind.executable(server).isNotEmpty || kind.log(server).isNotEmpty,
    );
    return ArcaneCard(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: Arcane.panelRadius,
        child: DefaultTabController(
          length: services.length,
          initialIndex: initial < 0 ? 0 : initial,
          child: Column(
            children: [
              TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [for (final kind in services) Tab(text: kind.title)],
              ),
              Expanded(
                child: TabBarView(
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    for (final kind in services)
                      _ServiceLog(
                        key: ValueKey((server.id, kind, kind.log(server))),
                        server: server,
                        kind: kind,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServiceLog extends StatefulWidget {
  const _ServiceLog({super.key, required this.server, required this.kind});
  final ServerEntity server;
  final ServiceKind kind;
  @override
  State<_ServiceLog> createState() => _ServiceLogState();
}

class _ServiceLogState extends State<_ServiceLog> {
  late final path = widget.kind.log(widget.server);
  late final history = logHistory(path);

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      final manager = GetIt.instance<ServiceManager>();
      final id = widget.server.id!;
      final info = manager.state(id, widget.kind);
      final live = manager.owns(id, widget.kind);
      final useFile = !live && info.logs.isEmpty && path.isNotEmpty;
      return FutureBuilder<List<String>>(
        future: useFile ? history : null,
        builder: (context, snapshot) => ArcaneLogView(
          watermark: widget.kind.title,
          logs: useFile ? snapshot.data ?? const [] : info.logs,
          live: live,
          history: useFile,
          path: path,
          reason: info.reason,
        ),
      );
    },
  );
}
