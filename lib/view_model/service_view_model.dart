import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/model/service_information.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/util/process_util.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:signals/signals.dart';

/// Each callback closes over a specific run. Changing the selection only
/// changes which signal the UI reads. Unrelated running processes are untouched.
abstract class ServiceViewModel {
  ServiceViewModel(this.servers, this.processes);
  final ServerViewModel servers;
  final ProcessUtil processes;
  final _states = signal(<String, ServiceInformation>{});
  final _owned = <String, Process>{};
  final _stopRequested = <String>{};

  String executable(ServerEntity s);
  String log(ServerEntity s) => '';
  String config(ServerEntity s) => '';
  List<String> arguments(ServerEntity s) => [
    if (config(s).isNotEmpty) ...['-c', config(s)],
  ];
  String get ready;

  ServiceInformation get info => state(servers.activeServer.id);
  ServiceInformation state(String? id) =>
      _states.value[id] ?? ServiceInformation();
  bool busy(String id) => state(id).status != ServiceStatus.stopped;

  void _set(String id, ServiceInformation next) {
    _states.value = {..._states.value, id: next};
  }

  Future<void> start(ServerEntity server) async {
    final id = server.id;
    if (id == null || executable(server).isEmpty) {
      throw StateError('Choose an instance and configure the service.');
    }
    if (busy(id)) return;
    if (config(server).toLowerCase().endsWith('.dist')) {
      throw StateError('Choose a live .conf file instead of a template.');
    }
    _set(id, ServiceInformation()..status = ServiceStatus.starting);
    _stopRequested.remove(id);
    try {
      final file = log(server).isEmpty ? null : File(log(server));
      var offset = file != null && await file.exists()
          ? await file.length()
          : 0;
      final process = await processes.start(
        executable(server),
        arguments: arguments(server),
      );
      _owned[id] = process;
      _set(id, state(id).copyWith(processIds: [process.pid]));
      void append(String chunk) {
        if (_owned[id] != process) return;
        final current = state(id);
        final lines = [...current.logs, ...const LineSplitter().convert(chunk)];
        _set(
          id,
          current.copyWith(
            logs: lines.length > 500
                ? lines.sublist(lines.length - 500)
                : lines,
            status: chunk.contains(ready)
                ? ServiceStatus.running
                : current.status,
          ),
        );
      }

      for (final stream in [process.stdout, process.stderr]) {
        stream
            .transform(const Utf8Decoder(allowMalformed: true))
            .listen(
              append,
              onError: (Object error) => append(error.toString()),
            );
      }
      Timer? timer;
      if (file != null) {
        var reading = false;
        timer = Timer.periodic(const Duration(seconds: 1), (_) async {
          if (reading) return;
          reading = true;
          try {
            if (!await file.exists()) return;
            final end = await file.length();
            if (end < offset) offset = 0;
            if (end == offset) return;
            final chunk = await file
                .openRead(offset, end)
                .transform(const Utf8Decoder(allowMalformed: true))
                .join();
            offset = end;
            append(chunk);
          } on FileSystemException {
            // File may be rotating or temporarily locked.
          } finally {
            reading = false;
          }
        });
      }
      unawaited(
        process.exitCode.then((code) {
          timer?.cancel();
          if (_owned[id] != process) return;
          append('Exited ($code)');
          _owned.remove(id);
          _set(
            id,
            state(id).copyWith(status: ServiceStatus.stopped, processIds: []),
          );
        }),
      );
      if (_stopRequested.remove(id)) process.kill();
    } catch (error) {
      _set(id, ServiceInformation()..logs = [error.toString()]);
      rethrow;
    }
  }

  void stop(String? id) {
    if (id == null || !busy(id)) return;
    final process = _owned[id];
    if (process == null) {
      _stopRequested.add(id);
    } else {
      process.kill();
    }
  }

  Future<void> toggle(ServerEntity server) async {
    if (server.id != null && busy(server.id!)) {
      stop(server.id);
    } else {
      await start(server);
    }
  }
}
