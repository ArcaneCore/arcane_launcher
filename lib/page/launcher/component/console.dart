import 'package:arcane_launcher/core/service_log.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/shell/navigation.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/log_view.dart';
import 'package:arcane_launcher/widget/service_tile.dart';
import 'package:get_it/get_it.dart';
import 'package:signals/signals_flutter.dart';

class ServiceConsole extends StatefulWidget {
  const ServiceConsole({super.key, required this.server});
  final ServerEntity server;
  @override
  State<ServiceConsole> createState() => _ServiceConsoleState();
}

class _ServiceConsoleState extends State<ServiceConsole> {
  static const services = [
    ServiceKind.world,
    ServiceKind.auth,
    ServiceKind.mysql,
  ];
  late ServiceKind selected = services.firstWhere(
    (kind) =>
        kind.executable(widget.server).isNotEmpty ||
        kind.log(widget.server).isNotEmpty,
    orElse: () => services.first,
  );
  late final visited = {selected};

  void _select(ServiceKind kind) => setState(() {
    visited.add(kind);
    selected = kind;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final server = widget.server;
    final path = selected.log(server);
    return LayoutBuilder(
      builder: (context, box) {
        final wide =
            box.maxWidth >= MediaQuery.textScalerOf(context).scale(895);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide || box.maxHeight > 460) const PageHeading('Console'),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide)
                    SizedBox(
                      width: MediaQuery.textScalerOf(context).scale(306),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.only(right: 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    server.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Arcane.display(25),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    server.details,
                                    style: theme.textTheme.bodySmall.copyWith(
                                      color: const Color(0xffc6d5e7),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              height: 1,
                              color: const Color(0x38ffffff),
                              margin: const EdgeInsets.only(top: 7, bottom: 15),
                            ),
                            for (final kind in ServiceKind.values)
                              SceneOption(
                                selected: selected == kind,
                                tooltip: 'Show ${kind.title} logs',
                                onTap: () => _select(kind),
                                child: ServiceControl(
                                  kind: kind,
                                  server: server,
                                  onArtwork: true,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  Expanded(
                    key: const ValueKey('logs'),
                    child: ArcaneCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (wide)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 16,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    '${selected.title} logs',
                                    style: theme.textTheme.titleLarge,
                                  ),
                                  if (path.isNotEmpty) ...[
                                    const SizedBox(width: 20),
                                    Expanded(
                                      child: ArcaneHint(
                                        message: path,
                                        child: Text(
                                          path,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.end,
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            )
                          else ...[
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                              child: Row(
                                children: [
                                  for (final kind in services)
                                    ArcaneSegment(
                                      kind.title,
                                      selected: selected == kind,
                                      onSelect: () => _select(kind),
                                    ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: ServiceControl(
                                kind: selected,
                                server: server,
                              ),
                            ),
                          ],
                          const Hairline(),
                          // The same log state survives changing the window layout.
                          Expanded(
                            key: const ValueKey('streams'),
                            child: IndexedStack(
                              index: services.indexOf(selected),
                              sizing: StackFit.expand,
                              children: [
                                for (final kind in services)
                                  if (visited.contains(kind))
                                    ExcludeFocus(
                                      excluding: kind != selected,
                                      child: TickerMode(
                                        enabled: kind == selected,
                                        child: _ServiceLog(
                                          key: ValueKey((
                                            server.id,
                                            kind,
                                            kind.log(server),
                                          )),
                                          server: server,
                                          kind: kind,
                                        ),
                                      ),
                                    )
                                  else
                                    const SizedBox.shrink(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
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
