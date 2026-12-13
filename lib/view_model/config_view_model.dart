import 'dart:io';

import 'package:arcane_launcher/core/service_log.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/service_view_model.dart';

abstract class ConfigViewModel extends ServiceViewModel {
  ConfigViewModel(super.servers, super.manager);

  final _drafts = <(String?, String), ConfigDocument>{};

  void remember(ServerEntity server, ConfigDocument document) {
    final key = (server.id, config(server));
    if (document.hasChanges) {
      _drafts[key] = document;
    } else {
      _drafts.remove(key);
    }
  }

  Future<List<String>> history(ServerEntity server) => logHistory(log(server));

  Future<ConfigDocument?> fetchConfig(ServerEntity server) async {
    final path = config(server);
    if (path.isEmpty) return null;
    final draft = _drafts[(server.id, path)];
    if (draft != null && draft.hasChanges) return draft;
    return ConfigDocument.parseBytes(await File(path).readAsBytes());
  }

  Future<void> storeConfig(ServerEntity server, ConfigDocument document) async {
    final path = config(server);
    if (manager.loading(server.id)) {
      throw StateError('Wait for startup or shutdown to finish before saving.');
    }
    if (server.id != servers.activeServer.id ||
        path != config(servers.activeServer)) {
      throw StateError(
        'The selected instance or configuration changed. Reopen the editor.',
      );
    }
    if (path.toLowerCase().endsWith('.dist')) {
      throw StateError('Template only. Choose the live configuration first.');
    }
    await manager.maintenance(server, () async {
      final paths = servers.repository.paths;
      paths.checkTarget(server.root, path);
      final file = File(path);
      final temp = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp');
      temp.createSync(exclusive: true);
      try {
        await temp.writeAsString(document.source, flush: true);
        paths.checkTarget(server.root, path);
        if (ConfigDocument.parseBytes(file.readAsBytesSync()).source !=
            document.baseline) {
          throw StateError(
            'Configuration changed on disk. Draft retained. Review the file before saving.',
          );
        }
        temp.renameSync(path);
      } finally {
        if (temp.existsSync()) temp.deleteSync();
      }
    });
  }
}
