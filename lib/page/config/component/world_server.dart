import 'package:arcane_launcher/page/config/component/server_config_page.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

class WorldServerConfigPage extends StatelessWidget {
  const WorldServerConfigPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ServerConfigPage(
      viewModel: GetIt.instance.get<WorldServerViewModel>(),
    );
  }
}
