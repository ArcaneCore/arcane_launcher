import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/config_view_model.dart';

class AuthServerViewModel extends ConfigViewModel {
  AuthServerViewModel(super.servers, super.processes);

  @override
  String executable(ServerEntity s) => s.authServerPath;
  @override
  String config(ServerEntity s) => s.authServerConfig;
  @override
  String log(ServerEntity s) => s.authServerLog;
  @override
  String get ready => 'Added realm';
}
