import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_log.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/service_view_model.dart';
import 'package:path/path.dart' as p;

abstract class ConfigViewModel extends ServiceViewModel {
  ConfigViewModel(super.servers, super.manager);

  final _drafts = <(String?, String), ConfigDocument>{};

  String _moduleFolder(ServerEntity server) {
    final world = server.worldServerConfig;
    if (!server.local || server.root.isEmpty) {
      throw StateError('Choose a local instance.');
    }
    final root = PortablePaths(server.root);
    if (world.isEmpty) return root.inside('core/configs/modules');
    final parent = p.dirname(world);
    final folder = p.join(parent, 'modules');
    if (!p.isWithin(root.root, folder)) {
      throw StateError('Module configuration must be inside the instance.');
    }
    return root.inside(p.relative(folder, from: root.root));
  }

  List<String> moduleConfigs(ServerEntity server) {
    final dir = Directory(_moduleFolder(server));
    if (!dir.existsSync()) return [];
    return [
      for (final file in dir.listSync(followLinks: false).whereType<File>())
        if (p.extension(file.path).toLowerCase() == '.conf')
          p.basename(file.path),
    ]..sort();
  }

  String documentPath(ServerEntity server, String? module) {
    if (module == null) return config(server);
    if (module != p.basename(module) ||
        !moduleConfigs(server).contains(module)) {
      throw StateError('Select an existing module configuration.');
    }
    return PortablePaths(_moduleFolder(server)).inside(module);
  }

  void remember(
    ServerEntity server,
    ConfigDocument document, {
    String? module,
  }) {
    final key = (
      server.id,
      module == null ? config(server) : p.join(_moduleFolder(server), module),
    );
    if (document.hasChanges) {
      _drafts[key] = document;
    } else {
      _drafts.remove(key);
    }
  }

  Future<List<String>> history(ServerEntity server) => logHistory(log(server));

  Future<ConfigDocument?> fetchConfig(
    ServerEntity server, {
    String? module,
  }) async {
    final path = documentPath(server, module);
    if (path.isEmpty) return null;
    final draft = _drafts[(server.id, path)];
    if (draft != null && draft.hasChanges) return draft;
    return ConfigDocument.parseBytes(await File(path).readAsBytes());
  }

  Future<void> storeConfig(
    ServerEntity server,
    ConfigDocument document, {
    String? module,
  }) async {
    final path = documentPath(server, module);
    if (manager.loading(server.id)) {
      throw StateError('Wait for startup or shutdown to finish before saving.');
    }
    if (server.id != servers.activeServer.id ||
        path != documentPath(servers.activeServer, module)) {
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
        if (server.id != servers.activeServer.id ||
            path != documentPath(servers.activeServer, module)) {
          throw StateError('Instance changed during save.');
        }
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
