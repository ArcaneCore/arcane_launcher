import 'dart:async';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/catalog/catalog_manager.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/environment_manager.dart';
import 'package:arcane_launcher/feature/modules/selection.dart';
import 'package:arcane_launcher/feature/service/service_manager.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:signals/signals.dart';

import 'builder.dart';
import 'candidate.dart';
import 'deployment.dart';
import 'files.dart';
import 'plan.dart';
import 'source.dart';

class VersionManager {
  VersionManager(this.environment, this.services, {this.catalog});
  final CatalogManager? catalog;
  final EnvironmentManager environment;
  final ServiceManager services;
  TaskQueue get queue => environment.queue;
  final _checked = signal(<String, SourceState>{});
  final _revision = signal(0);
  int get revision => _revision.value;
  void invalidate(String id) {
    _checked.value = {..._checked.peek()}..remove(id);
    _revision.value = _revision.peek() + 1;
  }

  SourceState? checked(String id) => _checked.value[id];
  Timer? _timer;
  final _due = <String, DateTime>{};

  String _file(String id, String key) =>
      'storage/versions/${taskDigest(id)}/$key.json';
  Json? metadata(String id, String key) =>
      readJson(queue.paths, _file(id, key));
  void _save(String id, String key, Json data) {
    saveJson(queue.paths, _file(id, key), data);
    _revision.value = _revision.peek() + 1;
  }

  ServerEntity _current(String id) {
    final s = environment.servers.servers.where((s) => s.id == id).firstOrNull;
    if (s == null || !supportsBuild(s)) {
      throw StateError('Choose a registered source instance.');
    }
    instanceRoot(s);
    return s.copyWith();
  }

  String _identity(ServerEntity s) => taskDigest([
    s.id,
    s.paths,
    s.root,
    s.sourcePolicy,
    if (s.catalog != null) s.catalog!.toJson(),
    for (final c in Component.values) environment.preference(s.id!, c),
  ]);
  String _approval(ServerEntity s, SourceState state) => taskDigest([
    _identity(s),
    state.trust,
    if (s.catalog != null) _authority(s),
  ]);

  String? _authority(ServerEntity s) =>
      s.catalog == null ? null : catalog?.authority(s.catalog!.key);

  bool catalogPaused(ServerEntity s, Json? policy) =>
      policy?['approved'] != null && policy?['catalog'] != _authority(s);

  void automate(
    String id,
    SourceState? state, {
    int minutes = 60,
    int jobs = 4,
    bool defer = true,
  }) {
    final s = _current(id);
    if (environment.busy(id)) throw StateError('Wait for active tasks.');
    if (state != null &&
        (s.sourcePolicy != 'managed' || !state.safe || state != checked(id))) {
      throw StateError('Check a clean managed instance first.');
    }
    _save(id, 'automatic', {
      'approved': state == null ? null : _approval(s, state),
      if (s.catalog != null) 'catalog': _authority(s),
      'anchor': state?.remote,
      'minutes': minutes.clamp(15, 1440),
      'jobs': jobs.clamp(1, 16),
      'defer': defer,
    });
    _due.remove(id);
    if (state != null) poll();
  }

  void start() {
    _timer ??= Timer.periodic(const Duration(minutes: 1), (_) => poll());
    poll();
  }

  void poll() {
    if (environment.store.readOnlyReason != null ||
        environment.warning != null) {
      return;
    }
    for (final server in environment.servers.servers.where(supportsBuild)) {
      final id = server.id!;
      if (server.sourcePolicy != 'managed' ||
          environment.busy(id) ||
          _due[id]?.isAfter(DateTime.now()) == true) {
        continue;
      }
      try {
        final policy = metadata(id, 'automatic');
        if (policy?['approved'] == null ||
            catalogPaused(server, policy) ||
            (policy!['defer'] == true && services.busy(id)) ||
            File(instanceRoot(server).inside(operationFile)).existsSync() ||
            File(instanceRoot(server).inside(restorePending)).existsSync()) {
          continue;
        }
        _due[id] = DateTime.now().add(Duration(minutes: policy['minutes']));
        check(id, automatic: true);
      } catch (e) {
        queue.warning = redact('Automatic preparation paused · $e');
      }
    }
  }

  TaskRecord _task(
    String id,
    String title,
    Object inputs,
    Future<void> Function(ServerEntity, TaskContext) work,
  ) {
    final s = _current(id);
    final identity = _identity(s);
    return queue.submit(
      instanceId: id,
      instanceName: s.name,
      operation: title,
      resources: {
        'environment:$id',
        'source:${taskDigest(PortablePaths.key(s.root))}',
      },
      digest: taskDigest([identity, inputs]),
      run: (ctx) async {
        requireMatch(
          _identity(_current(id)),
          identity,
          'Instance or environment',
        );
        try {
          if (File(instanceRoot(s).inside(restorePending)).existsSync()) {
            throw StateError(
              'Finish the interrupted restore in Backups & recovery first.',
            );
          }
          await work(s, ctx);
        } finally {
          _revision.value = _revision.peek() + 1;
        }
      },
    );
  }

  Future<ToolResult> _tool(
    ServerEntity s,
    TaskContext ctx,
    Component component,
  ) async {
    ctx.step('Checking ${component.title}');
    final tool = await environment.installer.tools.find(
      component,
      ctx,
      instance: s.root,
      mysql: s.mysqldPath,
      selected: environment.preference(s.id!, component),
    );
    if (!tool.ready) {
      throw StateError(
        'Review ${component.title} in Settings → Environment. ${tool.error}',
      );
    }
    return tool;
  }

  Future<SourceRepository> _repository(ServerEntity s, TaskContext ctx) async {
    final git = await _tool(s, ctx, Component.git);
    ctx.step('Checking working tree, index and modules');
    return SourceRepository(s, git.path, ctx);
  }

  TaskRecord inspectLocal(String id) =>
      _task(id, 'Inspect local source', [], (s, ctx) async {
        final repo = await _repository(s, ctx);
        final state = await repo.inspect();
        _checked.value = {..._checked.value, id: state};
        ctx.step(state.pause ?? 'Local snapshot checked · no network access');
      });

  /// Module work shares the same instance lock and build receipts as core
  /// updates. One approved batch always creates at most one candidate.
  TaskRecord moduleTask(
    String id,
    String title,
    Object inputs,
    Future<void> Function(SourceRepository) work,
  ) => _task(id, title, inputs, (s, ctx) async {
    if (File(instanceRoot(s).inside(operationFile)).existsSync()) {
      throw StateError('Complete deployment recovery first.');
    }
    await work(await _repository(s, ctx));
  });

  TaskRecord applyModules(
    String id,
    ModuleRows rows,
    String baseline,
    String approval, {
    BuildTarget? target,
  }) {
    if (target != null && !target.hasWorld) {
      throw StateError('Select World or all targets.');
    }
    return moduleTask(
      id,
      target == null ? 'Save module plan' : 'Build module plan',
      [approval, target?.name],
      (repo) async {
        // Comparing only the proposed overlay would miss new edits in the
        // checkout it replaces, especially after a long remote review.
        final previous = await repo.inspect(managing: true);
        requireMatch(previous.digest, baseline, 'Current modules');
        final state = await repo.inspect(desired: rows);
        requireMatch(
          taskDigest([baseline, rows, state.digest]),
          approval,
          'Reviewed module plan',
        );
        state.requireBuildable(local: true);
        final ctx = repo.context;
        ctx.step('Recording approved module selection');
        writeModules(repo.paths, rows, state.selection, ctx.task.id);
        _checked.value = {..._checked.value}..remove(id);
        final saved = await repo.inspect();
        requireMatch(
          taskDigest([
            saved.selected,
            saved.core.record,
            saved.content,
            saved.modules,
          ]),
          taskDigest([rows, state.core.record, state.content, state.modules]),
          'Saved module selection',
        );
        _checked.value = {..._checked.value, id: saved};
        final policy = metadata(id, 'automatic');
        if (policy?['approved'] != null &&
            policy!['approved'] != _approval(repo.server, saved)) {
          _save(id, 'automatic', {...policy, 'approved': null});
        }
        if (target == null) {
          ctx.step('Selection saved · rebuild and deploy to activate');
        } else {
          await _build(
            repo,
            saved,
            BuildRequest(local: true, target: target, regenerate: true),
          );
        }
      },
    );
  }

  TaskRecord check(String id, {bool automatic = false}) => _task(
    id,
    automatic ? 'Automatic preparation' : 'Check source updates',
    [automatic],
    (s, ctx) async {
      if (automatic && catalogPaused(s, metadata(id, 'automatic'))) {
        throw StateError(
          'Catalog source changed. Review automatic preparation.',
        );
      }
      final repo = await _repository(s, ctx);
      final state = await repo.inspect();
      _checked.value = {..._checked.value, id: state};
      final policy = metadata(id, 'automatic');
      final last = metadata(id, 'remote');
      final same = last?['origin'] == state.core.identity;
      if (last != null && !same) {
        state.pause ??= 'Origin or branch changed. Review the new source.';
      }
      if (automatic &&
          (policy?['approved'] != _approval(s, state) ||
              s.sourcePolicy != 'managed')) {
        throw StateError(
          'Source, selected modules or tools changed. Review automatic preparation.',
        );
      }
      ctx.step('Fetching origin into isolated workspace');
      try {
        final anchor = same ? last!['commit'] : null;
        await repo.checkRemote(
          state,
          previous: automatic ? policy!['anchor'] : anchor,
        );
      } catch (_) {
        state.pause = 'Offline or unable to verify history. Last successful check retained.';
        rethrow;
      }
      if (state.remote != null) {
        _save(id, 'remote', {
          'origin': state.core.identity,
          'commit': state.remote,
          'branch': state.core.branch,
          'time': DateTime.now().toUtc().toIso8601String(),
        });
      }
      ctx.step(state.pause ?? '${state.ahead} ahead · ${state.behind} behind');
      if (!automatic || !state.safe) return;
      requireMatch(
        policy?['approved'],
        _approval(s, state),
        'Automatic preparation authorization',
      );
      _save(id, 'automatic', {...policy!, 'anchor': state.remote});
      await _build(
        repo,
        state,
        BuildRequest(local: false, jobs: policy['jobs']),
        automatic: true,
      );
    },
  );

  TaskRecord build(String id, SourceState approved, BuildRequest request) =>
      _task(
        id,
        request.local ? 'Build local code' : 'Prepare remote version',
        [
          approved.revision,
          request.options,
          request.target.name,
          request.clean,
          request.regenerate,
          request.jobs,
        ],
        (s, ctx) async {
          final repo = await _repository(s, ctx);
          requireMatch(
            (await repo.inspect()).digest,
            approved.digest,
            'Reviewed source',
          );
          await _build(repo, approved, request);
        },
      );

  Future<void> _build(
    SourceRepository repo,
    SourceState state,
    BuildRequest request, {
    bool automatic = false,
  }) async {
    state.requireBuildable(local: request.local);
    final chain = <Component, ToolResult>{};
    for (final component in Component.values) {
      chain[component] = await _tool(repo.server, repo.context, component);
    }
    final candidate = await CandidateBuilder(repo, chain, request).build(
      state,
      automatic: automatic,
      checkApproval: automatic
          ? () => requireMatch(
              metadata(repo.server.id!, 'automatic')?['approved'],
              _approval(repo.server, state),
              'Automatic preparation authorization',
            )
          : null,
      validReceipt: (c) =>
          metadata(repo.server.id!, 'candidate-${c.id}')?['hash'] == c.hash,
    );
    if (candidate != null && candidate.id == repo.context.task.id) {
      _save(repo.server.id!, 'candidate-${candidate.id}', {
        'hash': candidate.hash,
      });
    }
  }

  Future<void> _validateSource(
    ServerEntity s,
    Candidate candidate,
    TaskContext ctx,
  ) async {
    requireMatch(
      metadata(s.id!, 'candidate-${candidate.id}')?['hash'],
      candidate.hash,
      'Build receipt',
    );
    final repo = await _repository(s, ctx);
    final state = await repo.inspect();
    state.requireBuildable(local: true);
    if (candidate.manifest['mode'] == 'local') {
      requireMatch(
        state.digest,
        candidate.manifest['localDigest'],
        'Local source',
      );
    } else {
      requireMatch(
        state.core.branch,
        candidate.manifest['source']['branch'],
        'Branch',
      );
      requireMatch(
        taskDigest(state.modules),
        taskDigest(candidate.manifest['modules']),
        'Selected modules',
      );
      requireMatch(
        state.core.record['repository'],
        candidate.manifest['source']['repository'],
        'Origin',
      );
    }
  }

  Future<DeploymentPlan> preview(String id, Candidate candidate) async {
    late DeploymentPlan result;
    final task = _task(id, 'Review deployment', candidate.hash, (s, ctx) async {
      if (candidate.target.server) _checkDedicatedDatabase(s);
      await _validateSource(s, candidate, ctx);
      ctx.step('Verifying candidate, services and backup scope');
      result = await DeploymentPlan.preview(s, candidate, services);
    });
    await queue.wait(task);
    if (task.status != TaskStatus.succeeded) {
      throw StateError(task.error ?? 'Review cancelled.');
    }
    return result;
  }

  void _checkDedicatedDatabase(ServerEntity s) {
    if (s.mysqlData.isEmpty) return;
    final key = PortablePaths.key(s.mysqlData);
    if (environment.servers.servers.any(
      (other) =>
          other.id != s.id &&
          other.mysqlData.isNotEmpty &&
          PortablePaths.key(other.mysqlData) == key,
    )) {
      throw StateError(
        'Shared MySQL data cannot be deployed or restored independently.',
      );
    }
  }

  TaskRecord deploy(DeploymentPlan plan) => _task(
    plan.server.id!,
    'Deploy candidate',
    plan.digest,
    (s, ctx) => Deployment(s, services).publish(
      plan,
      ctx,
      checkSource: () {
        if (plan.candidate.target.server) _checkDedicatedDatabase(s);
        return _validateSource(s, plan.candidate, ctx);
      },
    ),
  );

  Future<RecoveryPlan> reviewRecovery(String id) async {
    final s = _current(id);
    final deployment = Deployment(s, services);
    if (deployment.pending?['server'] == true) _checkDedicatedDatabase(s);
    return deployment.recovery();
  }

  TaskRecord restore(String id, RecoveryPlan plan) =>
      _task(id, 'Restore deployment', plan.digest, (s, ctx) {
        if (plan.pending['server'] == true) _checkDedicatedDatabase(s);
        return Deployment(s, services).restore(plan, ctx);
      });

  void dispose() {
    _timer?.cancel();
  }
}
