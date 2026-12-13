import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/schema/server.dart';

import 'candidate.dart';
import 'database.dart';
import 'files.dart';
import 'plan.dart';

class RecoveryPlan {
  RecoveryPlan(this.pending, this.backup, this.current, this.data);
  final Json pending;
  final Json? backup;
  final Hashes current;
  final String? data;
  String get id => checkedId(pending['operation']);
  bool get sql => pending['sql'] == true;
  String get digest => taskDigest([pending, backup, hashMap(current), data]);
}

class Deployment {
  Deployment(this.server, this.services, {this.checkpoint})
    : root = instanceRoot(server);
  final ServerEntity server;
  final ServiceManager services;
  final PortablePaths root;
  final void Function(String step)? checkpoint;
  Json? get pending => readJson(root, operationFile);
  String get identity => taskDigest([
    server.id,
    server.root,
    server.paths,
    server.mysqlPort,
    server.worldPort,
    server.authPort,
  ]);

  void _journal(Json record, String phase) {
    record['phase'] = phase;
    saveJson(root, operationFile, record);
    checkpoint?.call(phase);
  }

  void _finish(Json record, String phase) {
    record['phase'] = phase;
    saveJson(
      root,
      '.arcane/operations/${checkedId(record['operation'])}.json',
      record,
    );
    File(root.inside(operationFile)).deleteSync();
  }

  Future<void> _resume(Map<String, int> wanted) async {
    for (final kind in ServiceKind.values.reversed) {
      if (!wanted.containsKey(kind.name) && services.owns(server.id!, kind)) {
        await services.stop(server, only: kind);
      }
    }
    for (final kind in ServiceKind.values) {
      if (wanted.containsKey(kind.name) && !services.owns(server.id!, kind)) {
        await services.start(server, only: kind);
      }
    }
    final actual = await services.running(server);
    if (actual.length != wanted.length ||
        !actual.keys.every(wanted.containsKey)) {
      throw StateError('Check service state before continuing.');
    }
  }

  Future<void> _stopped() async {
    if ((await services.running(server)).isNotEmpty) {
      throw StateError('Services must be stopped before changing files.');
    }
  }

  Future<void> publish(
    DeploymentPlan approved,
    TaskContext ctx, {
    required Future<void> Function() checkSource,
  }) => services.maintenance(server, () async {
    ctx.step('Rechecking candidate, source, processes and live files');
    final candidate = approved.candidate;
    requireMatch(approved.server.id, server.id, 'Instance');
    final plan = await DeploymentPlan.preview(server, candidate, services);
    requireMatch(plan.digest, approved.digest, 'Deployment preview');
    await checkSource();
    final id = ctx.task.id;
    final folder = 'backups/$id';
    final record = <String, dynamic>{
      'identity': identity,
      'operation': id,
      'instance': server.id,
      'build': candidate.id,
      'plan': plan.digest,
      'created': DateTime.now().toUtc().toIso8601String(),
      'running': plan.running,
      'sql': false,
      'server': candidate.target.server,
      'legacy': plan.legacy,
      'baseline': hashMap(plan.before),
      'names': candidate.files.keys.toList(),
    };
    ctx.commit('Recording confirmed deployment');
    _journal(record, 'stopping');
    var switched = false;
    try {
      if (plan.database != null) {
        ctx.step('Stopping World, Auth and private MySQL');
        await services.stop(server);
        await _stopped();
      }
      ctx.step('Backing up and verifying $folder');
      _journal(record, 'backup');
      await _checkInventory(plan, plan.before);
      await _copyFiles(root.root, folder, plan.before);
      final data = await plan.database?.backup(folder);
      final backup = {
        'instance': server.id,
        'operation': id,
        'before': plan.before,
        'after': plan.after,
        'data': plan.database?.data,
        'schemas': plan.database?.schemas,
        'database': data,
      };
      saveJson(root, '$folder/manifest.json', backup);
      record['backup'] = fileHash(root, '$folder/manifest.json');
      await _verifiedBackup(record);
      await candidate.verify(server);
      await _checkInventory(plan, plan.before);
      await checkSource();
      if (plan.database != null) await _stopped();
      ctx.step('Switching ${plan.changes.length} approved files');
      _journal(record, 'switching');
      switched = true;
      await _apply(
        plan.before,
        plan.after,
        '${candidate.folder}/files',
        plan.configs,
        candidate: true,
        operation: id,
      );
      await _checkInventory(plan, plan.after);
      _journal(record, 'switched');
      if (plan.database != null) {
        ctx.step('Validating database, Auth and World · SQL may run');
        record['sql'] = true;
        _journal(record, 'validating');
        await services.start(server);
        if ((await services.running(server, validating: true)).length !=
            ServiceKind.values.length) {
          throw StateError('Incomplete service validation.');
        }
        checkpoint?.call('ready');
        await _resume(plan.running);
        await _checkInventory(plan, plan.after);
      }
      ctx.step('Committing verified deployment');
      _journal(record, 'committing');
      saveJson(root, deploymentFile, {
        ...plan.deployment,
        'backup': id,
        'operation': id,
        'created': DateTime.now().toUtc().toIso8601String(),
      });
      _finish(record, 'deployed');
    } catch (error) {
      if (record['sql'] == true || record['phase'] == 'committing') {
        if (plan.database != null) {
          try {
            await services.stop(server);
          } catch (e) {
            ctx.log('Check shutdown · $e');
          }
        }
        throw StateError(
          'Deployment unverified. Review paired recovery in Source & paths. $error',
        );
      }
      try {
        if (switched) {
          final backup = await _verifiedBackup(record);
          await _rollback(backup, folder, id);
        }
        await _checkInventory(plan, plan.before);
        if (plan.database != null) await _resume(plan.running);
        _finish(record, 'aborted');
      } catch (recovery) {
        throw StateError(
          'Recovery required. $recovery · original failure · $error',
        );
      }
      throw StateError('Deployment aborted. Original files verified. $error');
    }
  });

  Future<void> _checkInventory(DeploymentPlan plan, Hashes expected) async {
    final (actual, _) = await inventory(
      server,
      plan.candidate.files.keys.toList(),
      plan.database != null,
      plan.legacy,
    );
    requireMatch(
      hashMap(actual),
      hashMap(expected),
      'Live files or configuration',
    );
  }

  Future<Json> _verifiedBackup(Json op) async {
    final id = checkedId(op['operation']);
    final folder = 'backups/$id';
    final digest = op['backup'] as String?;
    if (digest == null) throw StateError('Missing completed backup.');
    requireMatch(
      fileHash(root, '$folder/manifest.json'),
      digest,
      'Backup manifest',
    );
    final b = readJson(root, '$folder/manifest.json')!;
    if (b['operation'] != id ||
        b['instance'] != server.id ||
        hashMap(Hashes.from(b['before'])) != op['baseline']) {
      throw StateError('Backup belongs to a different deployment.');
    }
    requireMatch(
      hashMap(await inspectTree(root.inside('$folder/files'))),
      hashMap(Hashes.from(b['before'])),
      'Backup files',
    );
    if (b['data'] != null) {
      requireMatch(
        b['data'],
        relative(server.mysqlData, root.root),
        'Database path',
      );
      requireMatch(
        hashMap(await inspectTree(root.inside('$folder/database'))),
        hashMap(Hashes.from(b['database'])),
        'Database backup',
      );
    } else if (op['server'] == true) {
      throw StateError('Missing database backup.');
    }
    return b;
  }

  /// Preview and confirm again after restart. No retry of a possible migration.
  Future<RecoveryPlan> recovery() async {
    final record = pending;
    if (record == null || record['identity'] != identity) {
      throw StateError('Check recovery instance identity.');
    }
    final id = checkedId(record['operation']);
    final isServer = record['server'] == true;
    final sql = record['sql'] == true;
    final early = ['stopping', 'backup'].contains(record['phase']);
    final backup = early ? null : await _verifiedBackup(record);
    final (current, _) = await inventory(
      server,
      List<String>.from(record['names']),
      isServer,
      record['legacy'],
    );
    if (early) {
      requireMatch(
        hashMap(current),
        record['baseline'],
        'Original installation',
      );
    }
    String? data;
    if (isServer) {
      if (Directory(server.mysqlData).existsSync()) {
        await _stopped();
        if (sql) data = hashMap(await inspectTree(server.mysqlData));
      } else if (!sql ||
          record['phase'] != 'restoring' ||
          !Directory(root.inside('backups/$id/rescue/database')).existsSync()) {
        throw StateError('Missing database. Verify recovery paths.');
      }
    }
    return RecoveryPlan(record, backup, current, data);
  }

  Future<void> restore(RecoveryPlan approved, TaskContext ctx) =>
      services.maintenance(server, () async {
        ctx.step('Checking backup and failed installation');
        final plan = await recovery();
        requireMatch(plan.digest, approved.digest, 'Recovery preview');
        final b = plan.backup;
        final op = plan.pending;
        ctx.commit('Preserving current installation before recovery');
        if (b != null) {
          final folder = 'backups/${plan.id}';
          final rescue = '$folder/rescue';
          await _copyFiles(root.root, '$rescue/${ctx.task.id}', plan.current);
          _journal(op, 'restoring');
          if (plan.sql) {
            ctx.step('Restoring the matching private database');
            final db = ColdDatabase(
              root,
              b['data'],
              List<String>.from(b['schemas']),
            );
            await db.restore(folder, Hashes.from(b['database']), rescue);
          }
          ctx.step('Restoring original files and configuration');
          await _rollback(b, folder, ctx.task.id, reviewed: plan.current);
          final (restored, _) = await inventory(
            server,
            List<String>.from(op['names']),
            op['server'],
            op['legacy'],
          );
          requireMatch(
            hashMap(restored),
            op['baseline'],
            'Restored installation',
          );
        }
        op['recovery'] = ctx.task.id;
        _finish(op, 'recovered');
        ctx.step('Recovery verified · services left stopped');
      }, recovery: true);

  Future<void> _rollback(
    Json b,
    String folder,
    String id, {
    Hashes? reviewed,
  }) async {
    final before = Hashes.from(b['before']);
    final after = Hashes.from(b['after']);
    if (reviewed != null) {
      for (final name in {...after.keys, ...before.keys}) {
        if (reviewed[name] == null) {
          after.remove(name);
        } else {
          after[name] = reviewed[name]!;
        }
      }
      if (reviewed.containsKey(deploymentFile)) {
        after[deploymentFile] = reviewed[deploymentFile]!;
      }
    }
    await _apply(
      after,
      before,
      '$folder/files',
      {},
      candidate: false,
      operation: id,
    );
  }

  Future<void> _apply(
    Hashes from,
    Hashes to,
    String source,
    Map<String, List<int>> configs, {
    required bool candidate,
    required String operation,
  }) async {
    final base = root.root;
    final hook = checkpoint;
    final keys = {
      ...from.keys,
      ...to.keys,
    }.where((n) => from[n] != to[n]).toList();
    for (var i = 0; i < keys.length; i += 128) {
      final batch = keys.skip(i).take(128).toList();
      await _switchBatch(
        base,
        source,
        operation,
        candidate,
        batch,
        {for (final k in batch) k: from[k]},
        {for (final k in batch) k: to[k]},
        configs,
      );
      if (candidate) hook?.call('batch');
    }
  }
}

Future<void> _copyFiles(String base, String folder, Hashes files) =>
    Isolate.run(() {
      final root = PortablePaths(base);
      final dest = Directory(root.inside('$folder/files'));
      if (dest.existsSync()) throw StateError('Backup exists.');
      dest.createSync(recursive: true);
      for (final e in files.entries) {
        final target = File(root.inside('$folder/files/${e.key}'));
        target.parent.createSync(recursive: true);
        target.createSync(exclusive: true);
        File(root.inside(e.key)).copySync(target.path);
        requireMatch(hashFile(target), e.value, 'Backup ${e.key}');
      }
    });

Future<void> _switchBatch(
  String base,
  String source,
  String operation,
  bool candidate,
  List<String> names,
  Json from,
  Json to,
  Map<String, List<int>> configs,
) => Isolate.run(() {
  final root = PortablePaths(base);
  for (final name in names) {
    if (!activeConfigs.contains(name) &&
        name != deploymentFile &&
        !(name.startsWith('core/') &&
            BuildTarget.all.allows(name.substring(5))) &&
        !(name.startsWith('core/configs/modules/') && name.endsWith('.conf'))) {
      throw StateError('Unapproved file · $name');
    }
    final actual = fileHash(root, name);
    if (!candidate && actual == to[name]) continue;
    requireMatch(actual, from[name], name);
    final target = File(root.inside(name));
    if (to[name] == null) {
      target.deleteSync();
      continue;
    }
    target.parent.createSync(recursive: true);
    final next = File(root.inside('$name.$operation.tmp'));
    next.createSync(exclusive: true);
    try {
      if (configs.containsKey(name)) {
        next.writeAsBytesSync(configs[name]!, flush: true);
      } else {
        final path = candidate ? name.substring(5) : name;
        File(root.inside('$source/$path')).copySync(next.path);
      }
      requireMatch(hashFile(next), to[name], name);
      requireMatch(fileHash(root, name), from[name], name);
      next.renameSync(root.inside(name));
    } finally {
      if (next.existsSync()) next.deleteSync();
    }
  }
});
