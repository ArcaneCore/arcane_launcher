import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_log.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/feature/catalog/catalog_manager.dart';
import 'package:arcane_launcher/feature/config/audit.dart';
import 'package:arcane_launcher/feature/config/fields.dart';
import 'package:arcane_launcher/feature/config/review.dart';
import 'package:arcane_launcher/feature/config/transaction.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/service_view_model.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

typedef ConfigKey = (String?, ServiceKind, String?, String);

class ConfigSession {
  ConfigSession(
    this.key,
    this.file,
    this.fields,
    this.origin,
    this.templateFile,
    this.warning,
  );
  final ConfigKey key;
  ConfigSnapshot file;
  final ConfigFields fields;
  final ConfigOrigin? origin;
  final ConfigSnapshot? templateFile;
  final String? warning;
  late final template = templateFile?.parse();
  bool usedDefault = false;
}

class _Editors {
  final drafts = <ConfigKey, ConfigDocument>{};
  final refresh = ValueNotifier(0);
}

abstract class ConfigViewModel extends ServiceViewModel {
  ConfigViewModel(super.servers, super.manager, {this.catalog});
  final CatalogManager? catalog;
  static final _shared = Expando<_Editors>();
  late final _editors = _shared[manager] ??= _Editors();
  ValueListenable<int> get refresh => _editors.refresh;
  bool hasDrafts(String id) => _editors.drafts.keys.any((k) => k.$1 == id);
  void refreshEditors() => _editors.refresh.value++;
  final _sessions = Expando<ConfigSession>();
  ConfigSession session(ConfigDocument doc) =>
      _sessions[doc] ?? (throw StateError('Reopen the editor.'));

  List<String> moduleConfigs(ServerEntity server) {
    final dir = Directory(moduleFolder(server));
    if (!dir.existsSync()) return [];
    return [
      for (final file in dir.listSync(followLinks: false).whereType<File>())
        if (p.extension(file.path).toLowerCase() == '.conf')
          p.basename(file.path),
    ]..sort();
  }

  String documentPath(ServerEntity server, String? module) {
    if (module == null) return livePath(config(server));
    if (module != p.basename(module) ||
        p.extension(module).toLowerCase() != '.conf') {
      throw StateError('Select an existing module configuration.');
    }
    return PortablePaths(moduleFolder(server)).inside(module);
  }

  ConfigKey _key(ServerEntity s, String? module) =>
      (s.id, kind, module, documentPath(s, module));

  void remember(
    ServerEntity server,
    ConfigDocument document, {
    String? module,
  }) {
    final key = session(document).key;
    if (document.hasChanges) {
      _editors.drafts[key] = document;
    } else if (_editors.drafts[key] == document) {
      _editors.drafts.remove(key);
    }
  }

  void discard(ConfigDocument document) {
    final key = session(document).key;
    if (_editors.drafts[key] == document) _editors.drafts.remove(key);
  }

  Future<List<String>> history(ServerEntity server) => logHistory(log(server));

  Future<ConfigDocument?> fetchConfig(
    ServerEntity server, {
    String? module,
    bool reload = false,
  }) async {
    final key = _key(server, module);
    final path = key.$4;
    if (path.isEmpty) return null;
    final draft = _editors.drafts[key];
    if (!reload && draft != null && draft.hasChanges) return draft;
    servers.repository.paths.checkTarget(server.root, path);
    final file = await ConfigSnapshot.open(path);
    final document = file.parse();
    if (document == null) throw ConfigConflict(path);
    final name =
        module ?? (kind == ServiceKind.world ? 'worldserver' : 'authserver');
    ConfigOrigin? origin;
    ConfigSnapshot? template;
    String? owner, warning;
    try {
      origin = await ConfigOrigin.read(server);
      final ref = ConfigSnapshot.read('$path.dist');
      if (ref.exists) {
        servers.repository.paths.checkTarget(server.root, ref.path);
        owner = origin.check(ref, name);
        if (configProblems(ref.parse()!).isNotEmpty) {
          throw StateError('Check template.');
        }
        template = ref;
      }
    } catch (_) {
      warning = 'Unverified template · see Templates';
    }
    final fields = ConfigFields.forFile(
      server,
      name,
      catalog?.entries ?? [],
      module: owner,
    )..checkExisting(document);
    _sessions[document] = ConfigSession(
      key,
      file,
      fields,
      origin,
      template,
      warning,
    );
    if (reload) _editors.drafts.remove(key);
    return document;
  }

  void _checkInstance(ServerEntity server) {
    final s = servers.activeServer;
    if (s.id == null ||
        s.id != server.id ||
        !server.local ||
        s.root != server.root ||
        s.worldServerConfig != server.worldServerConfig ||
        s.authServerConfig != server.authServerConfig ||
        s.version != server.version ||
        s.adapter != server.adapter ||
        s.worldServerPath != server.worldServerPath ||
        s.authServerPath != server.authServerPath ||
        s.mysqlData != server.mysqlData ||
        s.mysqlPort != server.mysqlPort) {
      throw StateError(
        'The selected instance or configuration changed. Reopen the editor.',
      );
    }
    if (manager.loading(server.id)) {
      throw StateError('Wait for startup or shutdown to finish.');
    }
    if (servers.repository.store.readOnlyReason != null) {
      throw StateError('Storage is read-only.');
    }
  }

  void preflight(ServerEntity server, ConfigDocument doc, {String? module}) {
    _checkInstance(server);
    final binding = session(doc);
    if (binding.key != _key(server, module) ||
        binding.file.text != doc.baseline) {
      throw StateError('Draft belongs to another configuration.');
    }
    if (server.root.isEmpty ||
        !binding.file.path.toLowerCase().endsWith('.conf')) {
      throw StateError('Select a live .conf file and an instance root.');
    }
    binding.file.verify();
    servers.repository.paths.checkTarget(server.root, binding.file.path);
    validateEdits(doc, binding.fields);
    if (binding.usedDefault) {
      binding.origin?.verify();
      binding.templateFile!.verify();
    }
  }

  Future<String> storeConfig(
    ServerEntity server,
    ConfigDocument document, {
    String? module,
  }) async {
    preflight(server, document, module: module);
    final binding = session(document);
    return manager.maintenance(server, () async {
      preflight(server, document, module: module);
      final path = ConfigTransaction(servers.repository.paths, server).commit(
        {binding.file: document.source},
        [if (binding.usedDefault) binding.templateFile!],
      );
      final saved = ConfigSnapshot.read(binding.file.path);
      if (saved.text != document.source) {
        throw ConfigConflict(binding.file.path);
      }
      binding.file = saved;
      binding.usedDefault = false;
      document.acceptChanges();
      discard(document);
      return path;
    });
  }

  Future<ConfigAudit> inspect(ServerEntity server) async {
    _checkInstance(server);
    return ConfigAudit.inspect(server.copyWith(), catalog?.entries ?? []);
  }

  Future<String> synchronize(
    ConfigAudit plan, {
    bool transferAuth = false,
  }) async {
    final server = plan.server;
    _checkInstance(server);
    if (plan.issues.isNotEmpty || plan.offerAuth && !transferAuth) {
      throw StateError(
        'Resolve template conflicts and confirm the update owner first.',
      );
    }
    return manager.maintenance(server, () async {
      _checkInstance(server);
      plan.origin!.verify();
      final current = await inspect(server);
      _checkInstance(server);
      final changes = plan.changes(transferAuth: transferAuth);
      if (current.issues.isNotEmpty ||
          plan.offerAuth != current.offerAuth ||
          !listEquals(
            current.guards.map((f) => f.path).toList(),
            plan.guards.map((f) => f.path).toList(),
          ) ||
          !mapEquals(
            {for (final c in changes.entries) c.key.path: c.value},
            {
              for (final c
                  in current.changes(transferAuth: transferAuth).entries)
                c.key.path: c.value,
            },
          )) {
        throw StateError(
          'Configuration or template inventory changed. Review again.',
        );
      }
      for (final key in _editors.drafts.keys) {
        if (key.$1 == server.id &&
            changes.keys.any((f) => p.equals(key.$4, f.path))) {
          throw StateError(
            'Save or discard the draft for ${p.basename(key.$4)} first.',
          );
        }
      }
      final path = ConfigTransaction(
        servers.repository.paths,
        server,
      ).commit(changes, plan.guards);
      _editors.refresh.value++;
      return path;
    });
  }
}
