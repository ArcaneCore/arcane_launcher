import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/config/review.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/platform/windows/installer.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'candidate.dart';
import 'database.dart';
import 'files.dart';

const activeConfigs = [
  'core/configs/authserver.conf',
  'core/configs/worldserver.conf',
];

class DeploymentPlan {
  DeploymentPlan._(
    this.server,
    this.candidate,
    this.running,
    this.database,
    this.before,
    this.after,
    this.configs,
    this.legacy,
    this.bytes,
    this.previous,
    this.audit,
  );
  final ServerEntity server;
  final Candidate candidate;
  final Map<String, int> running;
  final ColdDatabase? database;
  final Hashes before, after;
  final Map<String, List<int>> configs;
  final bool legacy;
  final int bytes;
  final Json? previous;
  final List<String> audit;

  Iterable<String> get changes => {
    ...before.keys,
    ...after.keys,
  }.where((name) => before[name] != after[name]);
  String get digest => taskDigest([
    server.id,
    server.root,
    server.paths,
    candidate.hash,
    running,
    database?.schemas,
    hashMap(before),
    hashMap(after),
    audit,
    legacy,
  ]);
  Json get deployment {
    final tracked = Hashes.from(previous?['files'] ?? {})
      ..removeWhere(
        (k, _) =>
            !after.containsKey('core/$k') &&
            candidate.target.server &&
            sqlPath(k),
      );
    return candidate.deployment(server, previous: previous, retained: tracked);
  }

  static Future<DeploymentPlan> preview(
    ServerEntity s,
    Candidate candidate,
    ServiceManager services,
  ) async {
    final root = instanceRoot(s);
    if (File(root.inside(operationFile)).existsSync()) {
      throw StateError('Review the unfinished operation first.');
    }
    await candidate.verify(s);
    final previous = await verifiedDeployment(s);
    final target = candidate.target;
    final running = <String, int>{};
    ColdDatabase? db;
    final configs = <String, List<int>>{};
    var legacy = false;
    if (target.server) {
      final expected = [
        'core/authserver.exe',
        'core/worldserver.exe',
        ...activeConfigs,
      ];
      final actual = [
        s.authServerPath,
        s.worldServerPath,
        s.authServerConfig,
        s.worldServerConfig,
      ];
      for (final (i, name) in expected.indexed) {
        if (!p.equals(root.inside(name), actual[i])) {
          throw StateError('Expected $name for deployment.');
        }
      }
      running.addAll(await services.running(s));
      if (running.isNotEmpty && !running.containsKey('mysql')) {
        throw StateError(
          'Services are not attached to a dedicated managed MySQL.',
        );
      }
      db = await ColdDatabase.inspect(s);
      for (final path in activeConfigs) {
        final result = _bind(root, path);
        legacy |= result.legacy;
        if (result.bytes != null) configs[path] = result.bytes!;
      }
    }
    final (before, oldSize) = await inventory(
      s,
      candidate.files.keys.toList(),
      target.server,
      legacy,
    );
    if (legacy && !before.keys.any((k) => k.startsWith('code/data/sql/'))) {
      throw StateError(
        'Cannot identify prior SQL. Supply the matching SQL and set SourceDirectory first.',
      );
    }
    if (target.server &&
        !legacy &&
        !before.keys.any((k) => k.startsWith('core/sql-source/data/sql/'))) {
      throw StateError('No prior SQL baseline. Check SourceDirectory.');
    }
    final after = {...before};
    if (target.server) {
      if (previous?['targets']?['worldserver'] != null) {
        for (final path in before.keys.where(
          (k) => k.startsWith('core/sql-source/'),
        )) {
          if (!previous!['files'].containsKey(path.substring(5))) {
            throw StateError(
              'Untracked SQL · $path. Review the SQL tree before deploying.',
            );
          }
        }
      }
      after.removeWhere(
        (name, _) => name.startsWith('core/') && sqlPath(name.substring(5)),
      );
    }
    for (final e in candidate.files.entries) {
      after['core/${e.key}'] = e.value;
      if (target.hasWorld &&
          e.key.startsWith('configs/modules/') &&
          e.key.endsWith('.conf.dist')) {
        final live = 'core/${e.key.substring(0, e.key.length - 5)}';
        if (!before.containsKey(live)) {
          final bytes = await File(
            root.inside('${candidate.folder}/files/${e.key}'),
          ).readAsBytes();
          requireMatch(
            sha256.convert(bytes).toString(),
            e.value,
            'Module template',
          );
          configs[live] = bytes;
        }
      }
    }
    for (final e in configs.entries) {
      after[e.key] = sha256.convert(e.value).toString();
    }
    if (target.server && target != BuildTarget.all) {
      final coreHash = candidate.manifest['coreSnapshot'];
      final moduleOnly =
          target.hasWorld &&
          coreHash != null &&
          previous?['targets']?['authserver']?['coreSnapshot'] == coreHash;
      final shared = {...before.keys, ...after.keys}.where(
        (n) =>
            n.startsWith('core/sql-source/') &&
                !(moduleOnly && n.startsWith('core/sql-source/modules/')) ||
            libraries.contains(n.substring(n.lastIndexOf('/') + 1)),
      );
      final retained = target.hasWorld ? 'authserver' : 'worldserver';
      final commit = previous?['targets']?[retained]?['commit'];
      if (commit == null ||
          commit == '' ||
          commit != candidate.commit ||
          !moduleOnly &&
              previous?['targets']?[retained]?['snapshot'] !=
                  candidate.manifest['snapshot'] ||
          shared.any((name) => before[name] != after[name]) ||
          legacy ||
          !moduleOnly &&
              candidate.manifest['mode'] == 'local' &&
              candidate.manifest['source']['dirty'] == true) {
        throw StateError(
          'Cannot verify compatibility with $retained. Build all targets.',
        );
      }
    }
    final bytes =
        oldSize +
        (db == null ? 0 : await sizeOfTree(s.mysqlData)) +
        await sizeOfTree(root.inside('${candidate.folder}/files'));
    final free = freeBytes(root.root);
    if (free != null && free < bytes) {
      throw StateError('Not enough space for a verified backup.');
    }
    return DeploymentPlan._(
      s,
      candidate,
      running,
      db,
      before,
      after,
      configs,
      legacy,
      bytes,
      previous,
      await _templateAudit(root, candidate),
    );
  }

  /// Preserve BOM, whitespace, comments and mixed line endings. Never
  /// silently pick one of several values or guess another installation.
  static ({bool legacy, List<int>? bytes}) _bind(
    PortablePaths root,
    String path,
  ) {
    final bytes = File(root.inside(path)).readAsBytesSync();
    final source = utf8.decode(bytes);
    final lines = RegExp(
      r'^([ \t]*SourceDirectory[ \t]*=[ \t]*)("[^"\r\n]*"|[^#\s]*)([ \t]*(?:#[^\r\n]*)?)$',
      multiLine: true,
      caseSensitive: false,
    ).allMatches(source);
    if (lines.length != 1 ||
        RegExp(
              r'^[ \t]*SourceDirectory[ \t]*=',
              caseSensitive: false,
              multiLine: true,
            ).allMatches(source).length !=
            1) {
      throw StateError('Review missing or ambiguous SourceDirectory in $path.');
    }
    final m = lines.single;
    final old = m[2]!.replaceAll('"', '');
    final resolved = p.normalize(p.join(root.inside('core'), old));
    final legacy = old.isEmpty || p.equals(resolved, root.inside('code'));
    if (!legacy && !p.equals(resolved, root.inside('core/sql-source'))) {
      throw StateError(
        'External SQL source in $path. Verify the prior SQL first.',
      );
    }
    if (old == './sql-source') return (legacy: false, bytes: null);
    final next = source.replaceRange(
      m.start,
      m.end,
      '${m[1]}"./sql-source"${m[3]}',
    );
    return (
      legacy: legacy,
      bytes: [
        if (bytes.length >= 3 &&
            bytes[0] == 239 &&
            bytes[1] == 187 &&
            bytes[2] == 191) ...[
          239,
          187,
          191,
        ],
        ...utf8.encode(next),
      ],
    );
  }
}

/// Only show key names. Never include database credentials or default
/// passwords in an operation log or approval dialog.
Future<List<String>> _templateAudit(
  PortablePaths root,
  Candidate candidate,
) => Isolate.run(() {
  final summary = <String>[];
  final names = <String>{};
  ConfigDocument read(String path) {
    final doc = ConfigDocument.parseBytes(
      File(root.inside(path)).readAsBytesSync(),
    );
    final problems = configProblems(doc);
    if (problems.isNotEmpty) {
      throw StateError('$path · ${problems.join(" · ")}');
    }
    return doc;
  }

  for (final name in candidate.files.keys.where(
    (n) => n.endsWith('.conf.dist'),
  )) {
    if (!names.add(p.basename(name).toLowerCase())) {
      throw StateError('Duplicate template name · $name');
    }
    final path = 'core/${name.substring(0, name.length - 5)}';
    final template = read('${candidate.folder}/files/$name');
    if (!File(root.inside(path)).existsSync()) {
      summary.add(
        path.startsWith('core/configs/modules/')
            ? '$path · create missing configuration from template'
            : '$path · template only, no live configuration',
      );
      continue;
    }
    final diff = TemplateDiff(read(path), template);
    if (diff.missing.isNotEmpty) {
      summary.add(
        '$path · missing keys · ${diff.missing.map((e) => e.key).join(", ")}',
      );
    }
    if (diff.extra.isNotEmpty) {
      summary.add(
        '$path · preserved custom keys · ${diff.extra.map((e) => e.key).join(", ")}',
      );
    }
    for (final hint in diff.renames) {
      summary.add('$path · possible rename · $hint · compare manually');
    }
  }
  return summary;
});

/// Include live module configs and the old deployment record even when
/// the candidate does not change them. Ignore logs, maps and client data.
Future<(Hashes, int)> inventory(
  ServerEntity s,
  List<String> names,
  bool server,
  bool legacy,
) => Isolate.run(() {
  final root = instanceRoot(s);
  final hashes = <String, String>{};
  final paths = <String>{deploymentFile, for (final n in names) 'core/$n'};
  if (server) {
    paths.addAll([
      moduleFile,
      relative(s.mysqlConfig, s.root),
      ...activeConfigs,
      'core/worldserver.exe',
      'core/authserver.exe',
    ]);
    for (final dir in [
      'core/configs',
      'core/sql-source',
      if (legacy) 'code/data/sql',
      if (legacy) 'code/modules',
    ]) {
      final folder = Directory(root.inside(dir));
      if (!folder.existsSync()) continue;
      for (final f in folder.listSync(recursive: true, followLinks: false)) {
        if (f is Link) {
          throw StateError('Linked SQL or config paths are unsupported.');
        }
        if (f is! File) continue;
        final name = relative(f.path, s.root);
        if (dir == 'core/configs'
            ? name.endsWith('.conf') || name.endsWith('.dist')
            : name.toLowerCase().endsWith('.sql') &&
                  name.contains('/data/sql/')) {
          paths.add(name);
        }
      }
    }
  }
  var size = 0;
  for (final name in paths.toList()..sort()) {
    final file = File(root.inside(name));
    if (file.existsSync()) {
      hashes[name] = hashFile(file);
      size += file.lengthSync();
    }
  }
  return (hashes, size);
});
