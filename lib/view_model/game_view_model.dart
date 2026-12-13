import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/process_util.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';

class GameViewModel {
  GameViewModel(this.servers, this.processes, this.manager);

  final ServerViewModel servers;
  final ProcessUtil processes;
  final ServiceManager manager;
  final _clientLocks = <String>{};

  bool get loading => manager.loading(servers.activeServer.id);
  bool get stopping => manager.stopping(servers.activeServer.id);
  bool isBusy(String id) => manager.busy(id);
  void cancel() => manager.cancel(servers.activeServer.id);
  Future<void> startServices() =>
      manager.start(servers.activeServer.copyWith());
  Future<void> stopServices() => manager.stop(servers.activeServer.copyWith());
  Future<void> startClient() async {
    final server = servers.activeServer.copyWith();
    await manager.launchClient(server, () => _startClient(server));
  }

  Future<void> startGame() async {
    final server = servers.activeServer.copyWith();
    _validateClient(server);
    if (!server.local ||
        ServiceKind.values.every((k) => k.executable(server).isEmpty)) {
      return manager.launchClient(server, () => _startClient(server));
    }
    await manager.start(server, play: (check) => _startClient(server, check));
  }

  File _validateClient(ServerEntity server) {
    final client = File(server.clientPath);
    if (server.id == null ||
        server.clientPath.isEmpty ||
        !client.existsSync()) {
      throw StateError('Locate the client in Settings → Instances.');
    }
    if (server.realmList.contains(RegExp(r'["\r\n]'))) {
      throw const FormatException('Invalid realm address');
    }
    servers.repository.paths.checkTarget(server.root, client.path);
    return client;
  }

  Future<void> _startClient(
    ServerEntity server, [
    void Function()? check,
  ]) async {
    final client = _validateClient(server);
    final root = PortablePaths(client.parent.path);
    final key = PortablePaths.key(root.root);
    if (!_clientLocks.add(key)) throw StateError('Client is already starting.');
    void Function()? unlock;
    try {
      unlock = manager.platform.lock(key);
      final file = File(root.inside('realmlist.wtf'));
      final content = await file.exists() ? await file.readAsString() : '';
      final realm = RegExp(
        r'^[ \t]*SET[ \t]+realmlist[ \t]+[^\r\n]*',
        multiLine: true,
        caseSensitive: false,
      );
      final line = 'SET realmlist "${server.realmList}"';
      final updated = realm.hasMatch(content)
          ? content.replaceFirst(realm, line)
          : [if (content.isNotEmpty) content, line].join('\r\n');
      check?.call();
      await file.writeAsString(updated, flush: true);
      check?.call();
      if (server.clearCache) {
        final cache = Directory(root.inside('Cache'));
        if (await cache.exists()) await cache.delete(recursive: true);
      }
      check?.call();
      await processes.startHidden(client.path);
    } finally {
      unlock?.call();
      _clientLocks.remove(key);
    }
  }
}
