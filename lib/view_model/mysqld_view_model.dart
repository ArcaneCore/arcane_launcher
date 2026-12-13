import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/service_view_model.dart';

class MysqldViewModel extends ServiceViewModel {
  MysqldViewModel(super.servers, super.processes);

  @override
  String executable(ServerEntity s) => s.mysqldPath;
  @override
  String get ready => 'ready for connections';
  @override
  List<String> arguments(ServerEntity s) => [
    if (s.mysqlConfig.isNotEmpty) '--defaults-file=${s.mysqlConfig}',
    if (s.mysqlData.isNotEmpty) '--datadir=${s.mysqlData}',
    '--console',
  ];

  @override
  Future<void> start(ServerEntity server) async {
    for (final other in servers.servers) {
      if (other.id == server.id || !busy(other.id!)) continue;
      if (other.mysqlData.isEmpty ||
          server.mysqlData.isEmpty ||
          PortablePaths.key(other.mysqlData) ==
              PortablePaths.key(server.mysqlData)) {
        throw StateError('Cannot confirm separate MySQL data directories.');
      }
    }
    await super.start(server);
  }
}
