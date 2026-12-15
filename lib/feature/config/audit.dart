import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/emulator/azeroth_core.dart';
import 'package:arcane_launcher/feature/catalog/catalog.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

import 'fields.dart';
import 'review.dart';
import 'transaction.dart';

String moduleFolder(ServerEntity s) {
  if (!s.local || s.root.isEmpty) throw StateError('Choose a local instance.');
  final root = PortablePaths(s.root);
  if (s.worldServerConfig.isEmpty) return root.inside('core/configs/modules');
  final folder = p.join(p.dirname(s.worldServerConfig), 'modules');
  return root.inside(p.relative(folder, from: root.root));
}

String livePath(String path) => path.toLowerCase().endsWith('.conf.dist')
    ? path.substring(0, path.length - 5)
    : path;

/// A managed deployment must still match the receipt. For a user-supplied
/// installation only adjacent, explicitly reviewed local templates are used.
class ConfigOrigin {
  ConfigOrigin._(this.server, this.receipt, this.digest);
  final ServerEntity server;
  final Json? receipt;
  final String? digest;

  static Future<ConfigOrigin> read(ServerEntity server) async {
    if (!supportsBuild(server)) return ConfigOrigin._(server, null, null);
    final root = PortablePaths(server.root);
    final digest = fileHash(root, deploymentFile);
    if (digest == null) return ConfigOrigin._(server, null, null);
    final receipt = await verifiedDeployment(server);
    final world = receipt?['targets']?['worldserver'];
    if (world != null) {
      final proof = Candidate.read(server, checkedId(world['build']));
      requireMatch(
        proof.hash,
        world['manifest'] ?? receipt!['manifest'],
        'World build',
      );
      requireMatch(
        proof.files['worldserver.exe'],
        receipt!['files']['worldserver.exe'],
        'World binary',
      );
      receipt['modules'] = proof.manifest['modules'];
      receipt['compiledModules'] = proof.manifest['compiledModules'];
    } else {
      receipt?.remove('modules');
    }
    final result = ConfigOrigin._(server, receipt, digest);
    result.verify();
    return result;
  }

  void verify() {
    if (supportsBuild(server) &&
        digest != fileHash(PortablePaths(server.root), deploymentFile)) {
      throw StateError('Deployment changed. Reopen the configuration.');
    }
  }

  String? check(ConfigSnapshot template, String document) {
    if (!template.exists || receipt == null) return null;
    final world = document != 'authserver';
    final runtime = p.join(server.root, 'core');
    final exe = p.join(runtime, world ? 'worldserver.exe' : 'authserver.exe');
    final name = relative(template.path, runtime);
    final module = document.toLowerCase().endsWith('.conf');
    final expected = module
        ? 'configs/modules/$document.dist'
        : 'configs/$document.conf.dist';
    if (name != expected ||
        !p.equals(
          exe,
          world ? server.worldServerPath : server.authServerPath,
        ) ||
        receipt!['files'][p.basename(exe)] == null ||
        receipt!['files'][name] != template.digest) {
      throw StateError('Template does not match this deployment.');
    }
    if (!name.startsWith('configs/modules/')) return null;
    final owners = <String>[];
    for (final m in (receipt!['modules'] as Map? ?? {}).entries) {
      if (m.value['enabled'] == true &&
          (m.value['templates'] as List? ?? []).contains(document)) {
        owners.add(m.key);
      }
    }
    if (owners.length != 1 ||
        (receipt!['compiledModules'] as List? ?? [])
                .where((m) => m == owners.single)
                .length !=
            1) {
      throw StateError('Unknown or conflicting module template owners.');
    }
    return owners.single;
  }
}

class ConfigPair {
  ConfigPair(this.document, this.live, this.template, this.fields)
    : diff = TemplateDiff(live.parse(), template.parse());
  final String document;
  final ConfigSnapshot live, template;
  final ConfigFields fields;
  final TemplateDiff diff;
  String get name => p.basename(live.path);
}

class ConfigAudit {
  ConfigAudit._(this.server, this.origin);
  final ServerEntity server;
  final ConfigOrigin? origin;
  final files = <ConfigPair>[];
  final issues = <String>[], notes = <String>[];
  final _changes = <ConfigSnapshot, String>{};
  ConfigSnapshot? _auth;
  String? _authProposed;
  bool get offerAuth => _authProposed != null;
  Map<ConfigSnapshot, String> changes({bool transferAuth = false}) =>
      Map.unmodifiable({
        ..._changes,
        if (transferAuth && offerAuth) _auth!: _authProposed!,
      });
  Iterable<ConfigSnapshot> get guards =>
      files.expand((pair) => [pair.live, pair.template]);

  static Future<ConfigAudit> inspect(
    ServerEntity s,
    Iterable<CatalogEntry> sources,
  ) async {
    if (!s.local || s.root.isEmpty) {
      throw StateError('Choose a local instance.');
    }
    ConfigOrigin? origin;
    try {
      origin = await ConfigOrigin.read(s);
    } catch (_) {
      // Keep listing all files even if automatic changes are unsafe.
    }
    final audit = ConfigAudit._(s, origin);
    if (origin == null) {
      audit.issues.add(
        'Cannot verify the deployment. Review installed files first.',
      );
    }
    final root = PortablePaths(s.root);
    final targets = <String, String>{};
    final names = <String>{};
    void add(String document, String path) {
      final name = p.basename(path).toLowerCase();
      if (!names.add(name)) {
        audit.issues.add('Conflicting template name · $path.dist');
      }
      targets[document] = path;
    }

    for (final (document, configured) in [
      ('worldserver', s.worldServerConfig),
      ('authserver', s.authServerConfig),
    ]) {
      final path = configured.isEmpty
          ? root.inside('core/configs/$document.conf')
          : livePath(configured);
      add(document, path);
      if (configured != path) {
        audit.notes.add(
          'Select $path in Edit instance after creating the live file.',
        );
      }
    }
    final dir = Directory(moduleFolder(s));
    if (dir.existsSync()) {
      final modules = <String>{};
      for (final f in dir.listSync(followLinks: false)) {
        final name = p.basename(f.path);
        if (!RegExp(r'\.conf(\.dist)?$', caseSensitive: false).hasMatch(name)) {
          continue;
        }
        if (f is! File) {
          audit.issues.add('$name · check linked or non-file path.');
          continue;
        }
        modules.add(livePath(name));
      }
      for (final module in modules.toList()..sort()) {
        add(module, p.join(dir.path, module));
      }
    }
    for (final target in targets.entries) {
      final path = target.value;
      final name = p.basename(path);
      try {
        if (!p.isWithin(s.root, path) ||
            !path.toLowerCase().endsWith('.conf')) {
          audit.issues.add(
            '$name · automatic synchronization requires a .conf inside the instance.',
          );
          continue;
        }
        final live = ConfigSnapshot.read(root.inside(relative(path, s.root)));
        final template = ConfigSnapshot.read(
          root.inside(relative('$path.dist', s.root)),
        );
        String? owner;
        try {
          owner = origin?.check(template, target.key);
        } catch (_) {
          audit.issues.add(
            '$name.dist · verify the template version and unique module owner.',
          );
        }
        final fields = ConfigFields.forFile(
          s,
          target.key,
          sources,
          module: owner,
        );
        final pair = ConfigPair(target.key, live, template, fields);
        audit.files.add(pair);
        for (final (label, doc) in [
          (name, pair.diff.live),
          ('$name.dist', pair.diff.template),
        ]) {
          if (doc == null) continue;
          for (final issue in configProblems(doc)) {
            audit.issues.add('$label · $issue');
          }
        }
        final proposed = pair.diff.proposed;
        if (proposed != null) {
          for (final e in pair.diff.missing) {
            final issue = fields[e.key].validate(e.displayValue);
            if (issue != null) {
              audit.issues.add('$name.dist · L${e.number} · ${e.key} · $issue');
            }
          }
          audit._changes[live] = proposed;
        }
      } catch (_) {
        audit.issues.add(
          '$name · cannot verify path, access or UTF-8 encoding.',
        );
      }
    }
    if (s.adapter == 'azerothcore') audit._checkCore();
    return audit;
  }

  void _checkCore() {
    ConfigPair? find(String document) =>
        files.where((f) => f.document == document).firstOrNull;
    final world = find('worldserver'), auth = find('authserver');
    ConfigDocument? result(ConfigPair? pair) => pair == null
        ? null
        : ConfigDocument.parse(_changes[pair.live] ?? pair.live.text ?? '');
    final w = result(world), a = result(auth);
    for (final (pair, doc, exe, log, appender) in [
      (world, w, server.worldServerPath, server.worldServerLog, 'Server'),
      (auth, a, server.authServerPath, server.authServerLog, 'Auth'),
    ]) {
      if (doc == null || pair == null) continue;
      final values = {for (final e in doc.entries) e.key: e.displayValue};
      if (pair == world && {'.', './', r'.\'}.contains(values['DataDir'])) {
        notes.add(
          '${pair.name} · DataDir uses the runtime root. Consider "./data" in Full.',
        );
      }
      final detected = AzerothCore().logPath(values, p.dirname(exe), appender);
      if (detected.isNotEmpty || log.isNotEmpty) {
        notes.add(
          '${pair.name} · log ${log.isEmpty ? detected : log}${log.isNotEmpty && detected.isNotEmpty && !p.equals(log, detected) ? " · configured override differs from $detected" : ""}',
        );
      }
      for (final key in ['SourceDirectory', 'MySQLExecutable']) {
        final e = doc.unique(key);
        if (e != null) {
          notes.add(
            '${pair.name} · $key = ${safeValue(e)} · verify after moving. Existing paths are preserved.',
          );
        }
      }
    }
    const mask = 'Updates.EnableDatabases';
    int? flags(ConfigDocument? doc) =>
        int.tryParse(doc?.unique(mask)?.displayValue ?? '');
    final af = flags(a), wf = flags(w);
    if (af?.isOdd != true || wf?.isOdd != true) return;
    String? endpoint(ConfigDocument? doc) {
      final v = doc?.unique('LoginDatabaseInfo')?.displayValue.split(';');
      if (v == null ||
          v.length != 5 ||
          v.first != '127.0.0.1' ||
          server.mysqlPort == null ||
          v[1] != '${server.mysqlPort}' ||
          !RegExp(r'^[\w]+$').hasMatch(v.last) ||
          server.mysqlData.isEmpty ||
          !p.isWithin(server.root, server.mysqlData)) {
        return null;
      }
      final root = PortablePaths(server.root);
      final folder = root.inside(
        relative(p.join(server.mysqlData, v.last), server.root),
      );
      return Directory(folder).existsSync() ? folder : null;
    }

    final db = endpoint(w);
    if (db == null ||
        db != endpoint(a) ||
        af != 1 ||
        wf! < 1 ||
        wf > 7 ||
        flags(world?.diff.live)?.isOdd != true ||
        flags(auth?.diff.live) != 1 ||
        endpoint(world?.diff.live) != db ||
        endpoint(auth?.diff.live) != db) {
      issues.add(
        'Both services request login updates. Verify the same local host, port and schema and choose a single updater manually.',
      );
      return;
    }
    _auth = auth!.live;
    a!.unique(mask)!.updateDisplayValue('0');
    _authProposed = a.source;
  }
}
