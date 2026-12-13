import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/service_view_model.dart';

abstract class ConfigViewModel extends ServiceViewModel {
  ConfigViewModel(super.servers, super.processes);

  /// A bounded snapshot for the stopped/unknown state. Never feed historical
  /// lines to a process's readiness listener.
  Future<List<String>> history(ServerEntity server) async {
    final path = log(server);
    if (path.isEmpty) return [];
    final file = File(path);
    try {
      if (!await file.exists()) return [];
      final end = await file.length();
      final lines = await file
          .openRead(end > 65536 ? end - 65536 : 0, end)
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .toList();
      return lines.length > 500 ? lines.sublist(lines.length - 500) : lines;
    } on FileSystemException {
      return ['Cannot read $path'];
    }
  }

  Future<ConfigDocument?> fetchConfig(ServerEntity server) async {
    final path = config(server);
    if (path.isEmpty) return null;
    return ConfigDocument.parseBytes(await File(path).readAsBytes());
  }

  Future<void> storeConfig(ServerEntity server, ConfigDocument document) async {
    final path = config(server);
    if (server.id != servers.activeServer.id ||
        path != config(servers.activeServer)) {
      throw StateError(
        'The selected instance or configuration changed. Reopen the editor.',
      );
    }
    if (path.toLowerCase().endsWith('.dist')) {
      throw StateError('Template only. Choose the live configuration first.');
    }
    servers.repository.paths.checkTarget(server.root, path);
    await File(path).writeAsString(document.source, flush: true);
  }
}
