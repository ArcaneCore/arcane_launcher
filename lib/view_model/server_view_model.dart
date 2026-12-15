import 'package:arcane_launcher/feature/instance/instance_repository.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/yaml_store.dart';
import 'package:signals/signals.dart';

class ServerViewModel {
  ServerViewModel(this.repository);

  final InstanceRepository repository;
  final _servers = signal<List<ServerEntity>>([]);
  final _none = ServerEntity();
  bool Function(String id)? isBusy;
  Future<void> Function(ServerEntity server)? refreshServices;

  List<ServerEntity> get servers => _servers.value;
  ServerEntity get activeServer =>
      servers.where((s) => s.active).firstOrNull ?? _none;

  Future<void> fetch() async {
    _servers.value = await repository.load();
    for (final server in servers) {
      await refreshServices?.call(server.copyWith());
    }
  }

  void _requireIdle(ServerEntity server) {
    if (server.id != null && isBusy?.call(server.id!) == true) {
      throw StateError(
        'Stop services and finish active tasks before editing or unregistering this instance.',
      );
    }
  }

  Future<void> store(
    ServerEntity server, {
    bool register = false,
    bool activate = false,
  }) async {
    _requireIdle(server);
    final record = repository.normalize(server);
    final previous = servers.where((s) => s.id == record.id).firstOrNull;
    if (register && previous != null) {
      throw StateError('Instance ID already registered.');
    }
    // A retained, unregistered profile can contain different user overrides.
    // Re-importing an embedded ID must not overwrite that copy.
    if (register &&
        previous == null &&
        repository.store.exists(YamlStore.profile(record.id!))) {
      record.id = InstanceRepository.newId();
    }
    if (previous?.mode == InstanceMode.prebuilt &&
        record.mode == InstanceMode.source) {
      throw StateError('Prebuilt instances cannot be converted.');
    }
    if (record.mode == InstanceMode.source && record.sourcePath.isEmpty) {
      throw StateError(
        'Source management requires a detected source directory.',
      );
    }
    record.active = activate || (previous?.active ?? servers.isEmpty);
    final next = [
      for (final s in servers)
        if (s.id == record.id)
          record
        else if (activate)
          s.copyWith(active: false)
        else
          s,
      if (previous == null) record,
    ];
    if (repository.store.sessionOnly && previous != null) {
      repository.validate(next);
    } else {
      await repository.save(next, changed: [record]);
    }
    _servers.value = next;
    await refreshServices?.call(record.copyWith());
  }

  Future<void> destroy(ServerEntity server) async {
    _requireIdle(server);
    final next = servers.where((s) => s.id != server.id).toList();
    await repository.save(next);
    _servers.value = next;
  }

  Future<void> activate(ServerEntity server) async {
    if (!servers.any((s) => s.id == server.id)) {
      throw StateError('Unknown instance');
    }
    final next = [
      for (final s in servers) s.copyWith(active: s.id == server.id),
    ];
    if (!repository.store.sessionOnly) await repository.save(next);
    _servers.value = next;
  }
}
