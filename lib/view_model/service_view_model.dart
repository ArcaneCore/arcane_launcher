import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/model/service_information.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';

abstract class ServiceViewModel {
  ServiceViewModel(this.servers, this.manager);
  final ServerViewModel servers;
  final ServiceManager manager;
  ServiceKind get kind;

  String log(ServerEntity s) => kind.log(s);
  String config(ServerEntity s) => kind.config(s);
  ServiceInformation get info => state(servers.activeServer.id);
  ServiceInformation state(String? id) => manager.state(id, kind);
  bool busy(String id) => manager.owns(id, kind);

  Future<void> start(ServerEntity server) =>
      manager.start(server.copyWith(), only: kind);

  Future<void> toggle(ServerEntity server) async {
    if (server.id != null && busy(server.id!)) {
      await manager.stop(server.copyWith(), only: kind);
    } else {
      await start(server);
    }
  }
}
