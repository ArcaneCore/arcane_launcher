import 'package:arcane_launcher/view_model/auth_server_view_model.dart';
import 'package:arcane_launcher/widget/service_tile.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

class AuthServerTile extends StatelessWidget {
  const AuthServerTile({super.key});

  @override
  Widget build(BuildContext context) => ServiceControl(
    service: GetIt.instance<AuthServerViewModel>(),
    name: 'Auth Server',
    icon: LucideIcons.user,
  );
}
