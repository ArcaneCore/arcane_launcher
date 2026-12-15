import 'package:arcane_launcher/page/config/component/server_config_page.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/auth_server_view_model.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:get_it/get_it.dart';

class ConfigPage extends StatelessWidget {
  const ConfigPage({super.key, required this.server});
  final ServerEntity server;

  @override
  Widget build(BuildContext context) {
    final editors = [
      GetIt.instance<WorldServerViewModel>(),
      GetIt.instance<AuthServerViewModel>(),
    ];
    return ArcanePanes(
      title: Text(
        'Configuration',
        style: Arcane.pageTitle(MediaQuery.sizeOf(context)),
      ),
      inset: 0,
      key: ValueKey((
        server.id,
        server.worldServerConfig,
        server.authServerConfig,
      )),
      initial:
          server.worldServerConfig.isEmpty && server.authServerConfig.isNotEmpty
          ? 1
          : 0,
      labels: const ['World Server', 'Auth Server'],
      pages: [
        for (final vm in editors)
          Align(
            alignment: Alignment.topCenter,
            child: ArcaneCard(
              padding: EdgeInsets.all(
                MediaQuery.sizeOf(context).height < 590 ? 10 : 20,
              ),
              child: ServerConfigPage(viewModel: vm, server: server),
            ),
          ),
      ],
    );
  }
}
