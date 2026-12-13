import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/config_view_model.dart';

class WorldServerViewModel extends ConfigViewModel {
  WorldServerViewModel(super.servers, super.processes);

  @override
  String executable(ServerEntity s) => s.worldServerPath;
  @override
  String config(ServerEntity s) => s.worldServerConfig;
  @override
  String log(ServerEntity s) => s.worldServerLog;
  @override
  String get ready => '(worldserver-daemon) ready...';
}
