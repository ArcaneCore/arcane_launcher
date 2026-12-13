import 'dart:async';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/model/service_information.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/process_util.dart';
import 'package:arcane_launcher/view_model/auth_server_view_model.dart';
import 'package:arcane_launcher/view_model/mysqld_view_model.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:arcane_launcher/view_model/service_view_model.dart';
import 'package:arcane_launcher/view_model/world_server_view_model.dart';
import 'package:signals/signals.dart';

class GameViewModel {
  GameViewModel(
    this.servers,
    this.processes,
    this.mysql,
    this.auth,
    this.world,
  );

  final ServerViewModel servers;
  final ProcessUtil processes;
  final MysqldViewModel mysql;
  final AuthServerViewModel auth;
  final WorldServerViewModel world;
  final _starting = signal(<String>{});
  final _cancelled = <String>{};
  final _clientLocks = <String>{};

  bool get loading => _starting.value.contains(servers.activeServer.id);
  bool isBusy(String id) =>
      _starting.value.contains(id) ||
      [mysql, auth, world].any((service) => service.busy(id));

  Future<void> startGame() => _start(play: true);
  Future<void> startServices() => _start(play: false);
  Future<void> startClient() => _startClient(servers.activeServer.copyWith());

  Future<void> _start({required bool play}) async {
    final server = servers.activeServer.copyWith();
    final id = server.id;
    if (id == null) throw StateError('Choose an instance.');
    if (loading) return;
    if (play && (!server.local || server.worldServerPath.isEmpty)) {
      return _startClient(server);
    }
    final services = [
      mysql,
      auth,
      world,
    ].where((vm) => vm.executable(server).isNotEmpty).toList();
    if (services.isEmpty) throw StateError('No services configured.');
    _starting.value = {..._starting.value, id};
    try {
      final started = <ServiceViewModel>[];
      for (final service in services) {
        if (_cancelled.contains(id)) return;
        await service.start(server);
        started.add(service);
        if (service != mysql && !play) continue;
        final deadline = DateTime.now().add(const Duration(minutes: 3));
        while (service.state(id).status != ServiceStatus.running) {
          if (_cancelled.contains(id)) return;
          if (started.any((vm) => !vm.busy(id)) ||
              DateTime.now().isAfter(deadline)) {
            throw StateError(
              '${server.name} startup failed or timed out. Check service logs.',
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      if (play &&
          !_cancelled.contains(id) &&
          started.every((vm) => vm.busy(id))) {
        await _startClient(server);
      }
    } finally {
      _starting.value = {..._starting.value}..remove(id);
      _cancelled.remove(id);
    }
  }

  void stopServices() {
    final id = servers.activeServer.id;
    if (id == null) return;
    if (loading) _cancelled.add(id);
    world.stop(id);
    auth.stop(id);
    mysql.stop(id);
  }

  Future<void> _startClient(ServerEntity server) async {
    final client = File(server.clientPath);
    if (server.clientPath.isEmpty || !await client.exists()) {
      throw StateError('Locate the client in Settings → Servers.');
    }
    if (server.realmList.contains(RegExp(r'["\r\n]'))) {
      throw const FormatException('Invalid realm address');
    }
    servers.repository.paths.checkTarget(server.root, client.path);
    final root = PortablePaths(client.parent.path);
    final key = PortablePaths.key(root.root);
    if (!_clientLocks.add(key)) throw StateError('Client is already starting.');
    try {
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
      await file.writeAsString(updated, flush: true);
      if (server.clearCache) {
        final cache = Directory(root.inside('Cache'));
        if (await cache.exists()) await cache.delete(recursive: true);
      }
      await processes.startHidden(client.path);
    } finally {
      _clientLocks.remove(key);
    }
  }
}
