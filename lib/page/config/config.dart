import 'package:arcane_launcher/page/config/component/server_config_page.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/auth_server_view_model.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

class ConfigPage extends StatelessWidget {
  const ConfigPage({super.key, required this.server});
  final ServerEntity server;

  @override
  Widget build(BuildContext context) {
    final editors = [
      GetIt.instance<WorldServerViewModel>(),
      GetIt.instance<AuthServerViewModel>(),
    ];
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (constraints.maxHeight >= 420)
            PageHeading('Configuration', subtitle: server.name),
          Expanded(
            child: ArcaneCard(
              padding: EdgeInsets.zero,
              child: DefaultTabController(
                key: ValueKey((
                  server.id,
                  server.worldServerConfig,
                  server.authServerConfig,
                )),
                length: editors.length,
                initialIndex:
                    server.worldServerConfig.isEmpty &&
                        server.authServerConfig.isNotEmpty
                    ? 1
                    : 0,
                child: Column(
                  children: [
                    const TabBar(
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      tabs: [
                        Tab(text: 'World Server'),
                        Tab(text: 'Auth Server'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        physics: const NeverScrollableScrollPhysics(),
                        children: [
                          for (final vm in editors)
                            Padding(
                              padding: const EdgeInsets.all(Arcane.space16),
                              child: ServerConfigPage(
                                viewModel: vm,
                                server: server,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
