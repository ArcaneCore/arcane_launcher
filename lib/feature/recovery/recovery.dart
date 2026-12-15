import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/config/review.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/installation/extraction.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/database.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/platform/windows/installer.dart';
import 'package:arcane_launcher/platform/windows/file_identity.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/view_model/server_view_model.dart';
import 'package:path/path.dart' as p;

part 'points.dart';
part 'restore.dart';
part 'cleanup.dart';

class RecoveryManager {
  RecoveryManager(
    this.servers,
    this.services,
    this.queue, {
    this.hasDrafts,
    this.onChange,
    this.checkpoint,
    this.available = freeBytes,
  });
  final ServerViewModel servers;
  final ServiceManager services;
  final TaskQueue queue;
  final bool Function(String)? hasDrafts;
  final void Function(String)? onChange;
  final void Function(String)? checkpoint;
  final int? Function(String) available;

  ServerEntity _instance(String id) {
    final s = servers.servers.where((s) => s.id == id).firstOrNull;
    if (s == null ||
        !s.local ||
        s.root.isEmpty ||
        !Directory(s.root).existsSync() ||
        FileSystemEntity.isLinkSync(s.root)) {
      throw StateError('Choose a local, registered instance directory.');
    }
    if (p.isWithin(queue.paths.root, s.root)) {
      queue.paths.inside(relative(s.root, queue.paths.root));
    }
    return s.copyWith();
  }

  String _binding(ServerEntity s) => taskDigest([
    s.id,
    PortablePaths.key(s.root),
    s.paths,
    s.adapter,
    s.mode.name,
    s.mysqlData,
    s.mysqlConfig,
    s.mysqlPort,
    s.authPort,
    s.worldPort,
  ]);

  void _writable(ServerEntity s) {
    if (servers.repository.store.readOnlyReason != null ||
        servers.repository.store.sessionOnly) {
      throw StateError('Portable storage is read-only.');
    }
    if (hasDrafts?.call(s.id!) == true) {
      throw StateError(
        'Save or discard configuration drafts before continuing.',
      );
    }
    if (servers.activeServer.id != s.id) {
      throw StateError('Switch back to the reviewed instance.');
    }
    requireMatch(_binding(_instance(s.id!)), _binding(s), 'Instance');
  }

  void _privateDatabase(ServerEntity s) {
    if (s.mysqlData.isEmpty ||
        !p.isWithin(s.root, s.mysqlData) ||
        !relative(s.mysqlData, s.root).startsWith('database/') ||
        p.basename(s.mysqlData).toLowerCase() != 'data' ||
        !p.isWithin(s.root, s.mysqlConfig)) {
      throw StateError('Select a dedicated local MySQL data directory.');
    }
    PortablePaths(s.root).inside(relative(s.mysqlData, s.root));
    for (final other in servers.servers) {
      if (other.id == s.id) continue;
      if (other.mysqlData.isNotEmpty &&
          PortablePaths.key(other.mysqlData) ==
              PortablePaths.key(s.mysqlData)) {
        throw StateError(
          'Shared MySQL storage cannot be restored independently.',
        );
      }
    }
  }

  Future<void> _stopped(
    ServerEntity s, {
    required bool database,
    bool interrupted = false,
  }) async {
    if (services.busy(s.id!)) {
      throw StateError('Stop this instance before recovery.');
    }
    if (database) {
      _privateDatabase(s);
      if (!interrupted && (await services.running(s)).isNotEmpty) {
        throw StateError('Stop World, Auth and MySQL before continuing.');
      }
    }
    // A partial restore can be missing the data directory or a live config.
    // Never launch a service or rerun a migration to determine its state.
    for (final kind in ServiceKind.values) {
      if (kind.executable(s).isEmpty) continue;
      final port = switch (kind) {
        ServiceKind.mysql => s.mysqlPort ?? 3306,
        ServiceKind.world => s.worldPort ?? 8085,
        ServiceKind.auth => s.authPort ?? 3724,
      };
      if (services.platform.listeners(port).isNotEmpty ||
          services.owns(s.id!, kind)) {
        throw StateError(
          'Verify that ${kind.label} is stopped and its port is free.',
        );
      }
    }
  }

  void _space(ServerEntity s, int bytes) {
    final free = available(s.root);
    if ((free == null && Platform.isWindows) ||
        (free != null && free < bytes + 1024 * 1024)) {
      throw StateError(
        'Insufficient verified free space for the safety copy and restore.',
      );
    }
  }

  TaskRecord _task(
    String id,
    String name,
    String digest,
    Future<void> Function(ServerEntity, TaskContext) run, {
    bool recovery = false,
    Set<String> resources = const {},
  }) {
    final s = _instance(id);
    _writable(s);
    return queue.submit(
      instanceId: id,
      instanceName: s.name,
      operation: name,
      digest: digest,
      resources: {
        'environment:$id',
        'source:${taskDigest(PortablePaths.key(s.root))}',
        ...resources,
      },
      run: (ctx) => services.maintenance(s, () async {
        _writable(s);
        try {
          await run(s, ctx);
        } finally {
          onChange?.call(id);
        }
      }, recovery: recovery),
    );
  }

  Future<List<BackupEntry>> history(String id) => _history(_instance(id));

  Future<BackupPlan> previewBackup(String id, {bool full = false}) async {
    final s = _instance(id);
    _writable(s);
    final root = PortablePaths(s.root);
    _guardPending(root);
    await _stopped(s, database: full);
    final db = full ? await ColdDatabase.inspect(s, forBackup: true) : null;
    final files = await _captureLive(s, full);
    final bytes =
        files.bytes + (db == null ? 0 : await sizeOfTree(s.mysqlData));
    _space(s, bytes);
    final dbHash = db == null ? null : hashMap(await inspectTree(s.mysqlData));
    return BackupPlan._(s, _binding(s), files.hashes, bytes, db, dbHash);
  }

  TaskRecord create(BackupPlan approved) => _task(
    approved.server.id!,
    'Create backup',
    approved.digest,
    (s, ctx) async {
      ctx.step('Checking file scope, private database and available space');
      final plan = await previewBackup(s.id!, full: approved.database != null);
      requireMatch(plan.digest, approved.digest, 'Backup preview');
      _writable(s);
      ctx.commit('Copying and verifying the restore point');
      await _snapshot(
        s,
        ctx.task.id,
        plan.files,
        {
          if (plan.database != null && !plan.files.containsKey(deploymentFile))
            deploymentFile,
        },
        db: plan.database,
        expectedDatabase: plan.dbHash,
      );
      ctx.step('Backup verified · snapshot-${ctx.task.id}');
    },
  );

  Future<RestorePlan> previewRestore(String id, String folder) =>
      _Restore(this, _instance(id)).preview(folder);
  TaskRecord restore(RestorePlan approved) => _task(
    approved.server.id!,
    'Restore backup',
    approved.digest,
    (s, ctx) => _Restore(this, s).apply(approved, ctx),
    recovery: true,
  );

  Future<CleanupPlan> storage(String id) =>
      _cleanupPlan(_instance(id), queue.paths);
  TaskRecord clean(CleanupPlan plan, Set<String> selected) {
    final selection = Set<String>.unmodifiable(selected);
    final items = plan.select(selection);
    return _task(
      plan.server.id!,
      'Clean selected storage',
      taskDigest(items.map((e) => e.digest).toList()),
      (s, ctx) async {
        requireMatch(_binding(s), _binding(plan.server), 'Storage target');
        _guardPending(PortablePaths(s.root));
        final latest = (await storage(s.id!)).select(selection);
        requireMatch(
          taskDigest(latest.map((e) => e.digest).toList()),
          taskDigest(items.map((e) => e.digest).toList()),
          'Selected storage',
        );
        _writable(s);
        ctx.commit('Removing only reviewed, unreferenced files');
        for (final item in latest) {
          _guardPending(PortablePaths(s.root));
          ctx.step('Removing ${item.key}');
          await _remove(item);
        }
        ctx.step('Selected storage removed');
      },
      resources: {
        for (final item in items)
          if (item.package != null) 'package:${item.package}',
      },
    );
  }
}

void _guardPending(
  PortablePaths root, {
  bool config = false,
  bool resume = false,
}) {
  for (final name in [
    operationFile,
    extractionJournal,
    '.arcane/installation.json',
    if (!config) configPending,
    if (!resume) restorePending,
  ]) {
    if (FileSystemEntity.typeSync(root.inside(name), followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError('Review the pending operation first · $name');
    }
  }
}
