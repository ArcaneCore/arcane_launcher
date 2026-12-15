import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_log.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/emulator/service_plan.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/model/service_activity.dart';
import 'package:arcane_launcher/model/service_information.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:signals/signals.dart';

class _Operation {
  final done = Completer<void>();
  final _interrupted = Completer<void>();
  final dependencies = <ServiceKey>{};
  final started = <String>[];
  final bool stopping;
  _Operation({this.stopping = false, this.clientOnly = false});
  final bool clientOnly;
  bool cancelled = false;
  late final ServiceActivity activity;
  String? failure;
  Completer<void>? _wait;

  void interrupt(String message) {
    failure ??= message;
    if (!_interrupted.isCompleted) _interrupted.complete();
    wake();
  }

  void check() {
    if (failure != null) throw StateError(failure!);
  }

  void wake() {
    if (_wait?.isCompleted == false) _wait!.complete();
  }

  Future<bool> probe(Future<bool> result, Duration timeout) async {
    final available = await Future.any([
      result.timeout(timeout, onTimeout: () => false),
      _interrupted.future.then((_) => false),
    ]);
    check();
    return available;
  }

  Future<void> pause(Duration interval) async {
    check();
    _wait = Completer<void>();
    final timer = Timer(interval, wake);
    try {
      await _wait!.future;
    } finally {
      timer.cancel();
      _wait = null;
    }
    check();
  }
}

class _Run {
  _Run(this.spec, this.process, this.tail)
    : signature = jsonEncode(spec.identity),
      marker = process.previouslyReady;
  final ServiceSpec spec;
  final ServiceProcess process;
  final LogTail? tail;
  final String signature;
  final subscriptions = <StreamSubscription<List<int>>>[];
  Timer? poll;
  bool marker;
  bool migrationError = false;
  bool stopRequested = false;

  void dispose() {
    poll?.cancel();
    for (final sub in subscriptions) {
      unawaited(sub.cancel());
    }
    process.dispose();
  }
}

/// One owner per (instance, service). The selected UI instance never enters
/// an asynchronous callback. A cancelled wait leaves live services manageable.
class ServiceManager {
  ServiceManager(
    this.paths,
    this.platform, {
    this.startTimeout = const Duration(minutes: 3),
    this.stopTimeout = const Duration(seconds: 30),
    this.interval = const Duration(milliseconds: 250),
  });
  final PortablePaths paths;
  final ServicePlatform platform;
  final Duration startTimeout, stopTimeout, interval;
  final _states = signal(<ServiceKey, ServiceInformation>{});
  final _operations = signal(<String, _Operation>{});
  final _runs = <ServiceKey, _Run>{};
  final _maintenance = <String, Object>{};

  void _checkPending(ServerEntity server) {
    if (server.root.isEmpty || !server.local) return;
    final root = PortablePaths(server.root);
    if (FileSystemEntity.typeSync(root.inside(restorePending)) !=
        FileSystemEntityType.notFound) {
      throw StateError(
        'Interrupted restore. Review Backups & recovery before continuing.',
      );
    }
    if (File(root.inside(configPending)).existsSync()) {
      throw StateError(
        'Interrupted configuration save. Review $configPending and its backup before continuing.',
      );
    }
    if (File(root.inside('.arcane/installation.json')).existsSync()) {
      throw StateError(
        'Unfinished installation. Resume from Install from source.',
      );
    }
    if (File(root.inside('.arcane/extraction.json')).existsSync()) {
      throw StateError(
        'Interrupted data replacement. Restore the previous data in Extract data.',
      );
    }
    final path = root.inside(operationFile);
    if (FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound) {
      throw StateError(
        'Unfinished deployment. Review recovery in Source & paths first.',
      );
    }
  }

  void Function() _lock(ServerEntity server) => platform.lock(
    server.root.isEmpty
        ? 'instance:${server.id}'
        : 'instance:${PortablePaths.key(server.root)}',
  );

  /// Hold the same cross-launcher lock through stop, file and database
  /// operations, validation starts and resuming the original services.
  Future<T> maintenance<T>(
    ServerEntity server,
    Future<T> Function() body, {
    bool recovery = false,
  }) async {
    final id = server.id!;
    if (loading(id) || _maintenance.containsKey(id)) {
      throw StateError('Instance busy.');
    }
    final release = _lock(server);
    try {
      if (!recovery) _checkPending(server);
      final owner = _maintenance[id] = Object();
      return await runZoned(body, zoneValues: {this: owner});
    } finally {
      _maintenance.remove(id);
      release();
    }
  }

  /// Unlike refresh, this fails on unknown ownership, bad configs, an
  /// incomplete shutdown or a listener without a verified process.
  Future<Map<String, int>> running(
    ServerEntity server, {
    bool validating = false,
  }) async {
    final plan = await ServicePlan.prepare(paths, server, ServiceKind.values);
    final result = <String, int>{};
    for (final spec in plan.services) {
      final run = await _inspect(spec);
      if (run != null) {
        _listening(run, requireListener: true);
        if (validating && run.migrationError) {
          throw StateError(
            'Check ${spec.kind.label} SQL migration errors before recovery.',
          );
        }
        if (!run.marker || run.stopRequested) {
          throw StateError('Check ${spec.kind.label} readiness.');
        }
        result[spec.kind.name] = run.process.pid;
      }
    }
    return result;
  }

  Future<void> requireWorldStopped(ServerEntity server) async {
    final plan = await ServicePlan.prepare(paths, server, [ServiceKind.world]);
    if (await _inspect(plan.services.single) != null) {
      throw StateError('Stop World before extracting data.');
    }
  }

  int _serial = 0;
  final _activity = signal(<ServiceActivity>[]);

  List<ServiceActivity> get activity => _activity.value;
  ServiceActivity? pending(String? id) =>
      activity.where((a) => a.instanceId == id && a.active).firstOrNull;

  void _advance(_Operation op, String step) {
    op.activity.step = step;
    _activity.value = [...activity];
  }

  ServiceInformation state(String? id, ServiceKind kind) =>
      _states.value[(id, kind)] ?? const ServiceInformation();
  bool loading(String? id) => _operations.value.containsKey(id);
  bool stopping(String? id) => _operations.value[id]?.stopping ?? false;
  bool busy(String id) => loading(id) || _runs.keys.any((k) => k.$1 == id);
  bool owns(String id, ServiceKind kind) => _runs.containsKey((id, kind));

  void _set(ServiceKey key, ServiceInformation info) {
    _states.value = {..._states.value, key: info};
  }

  void _status(ServiceKey key, ServiceStatus status, [String reason = '']) {
    _set(key, state(key.$1, key.$2).copyWith(status: status, reason: reason));
  }

  void _append(ServiceKey key, List<String> lines) {
    final current = state(key.$1, key.$2);
    final logs = [...current.logs, ...lines];
    _set(
      key,
      current.copyWith(
        logs: logs.skip(max(0, logs.length - maxLogLines)).toList(),
      ),
    );
  }

  Future<LogTail?> _tail(ServiceSpec spec) async {
    if (spec.log.isEmpty) return null;
    late final LogTail tail;
    tail = LogTail(spec.log, platform.fileId, (lines, fresh) {
      final run = _runs[spec.key];
      if (run != null && identical(run.tail, tail)) _lines(run, lines, fresh);
    });
    await tail.poll();
    return tail;
  }

  void _lines(_Run run, List<String> lines, bool fresh) {
    final key = run.spec.key;
    if (_runs[key] != run) return;
    if (fresh && lines.any(_migrationFailure.hasMatch)) {
      run.migrationError = true;
    }
    if (fresh &&
        !run.marker &&
        lines.any((s) => s.contains(run.spec.kind.marker))) {
      run.marker = true;
      _operations.value[key.$1]?.wake();
    }
    _append(key, lines);
  }

  static final _migrationFailure = RegExp(
    r'(?:SQL|database|migration|DBUpdater).{0,80}(?:failed|fatal|error\b)|'
    r'(?:failed|fatal|error\b).{0,80}(?:SQL|database|migration|DBUpdater)',
    caseSensitive: false,
  );

  _Run _attach(ServiceSpec spec, ServiceProcess process, LogTail? tail) {
    final key = spec.key;
    final run = _runs[key] = _Run(spec, process, tail);
    _set(
      key,
      ServiceInformation(
        status: ServiceStatus.starting,
        processIds: [process.pid],
      ),
    );
    for (final stream in process.output) {
      final decoder = LogDecoder((lines) => _lines(run, lines, true));
      run.subscriptions.add(
        stream.listen(
          decoder.add,
          onDone: () => decoder.add([], end: true),
          onError: (Object _) =>
              _lines(run, ['Output stream unavailable.'], false),
        ),
      );
    }
    if (tail != null) {
      run.poll = Timer.periodic(interval, (_) => unawaited(tail.poll()));
    }
    unawaited(
      process.exitCode.then((code) {
        if (_runs[key] != run) return;
        _runs.remove(key);
        run.dispose();
        final message = '${spec.kind.label} exited ($code).';
        _append(key, [message]);
        final normal = run.stopRequested && code == 0;
        _set(
          key,
          state(spec.id, spec.kind).copyWith(
            status: normal ? ServiceStatus.stopped : ServiceStatus.failed,
            processIds: [],
            reason: normal ? '' : message,
          ),
        );
        final pending = _operations.value[spec.id];
        if (pending != null && pending.dependencies.contains(key)) {
          pending.interrupt(message);
        }
      }),
    );
    return run;
  }

  void _observe(ServiceSpec spec, Set<int> owners) {
    final message =
        'TCP ${spec.port}: ownership unconfirmed (${owners.join(', ')}). Check the service and port. No shutdown sent.';
    _set(
      spec.key,
      state(spec.id, spec.kind).copyWith(
        status: ServiceStatus.observing,
        processIds: owners.toList(),
        reason: message,
      ),
    );
    throw StateError(message);
  }

  bool _listening(_Run run, {bool requireListener = false}) {
    final spec = run.spec;
    final owners = platform.listeners(spec.port);
    if (!run.process.verified ||
        run.signature != jsonEncode(spec.identity) ||
        owners.any((pid) => pid != run.process.pid) ||
        (requireListener && owners.isEmpty)) {
      _observe(spec, owners.isEmpty ? {run.process.pid} : owners);
    }
    return owners.isNotEmpty;
  }

  Future<_Run?> _inspect(ServiceSpec spec) async {
    final owned = _runs[spec.key];
    if (owned != null) {
      if (owned.signature != jsonEncode(spec.identity)) {
        throw StateError(
          '${spec.kind.label} configuration changed. Stop the original service first.',
        );
      }
      _listening(owned);
      return owned;
    }
    final recovered = platform.reconnect(spec);
    if (recovered != null) {
      try {
        final tail = await _tail(spec);
        if (_runs[spec.key] case final existing?) {
          recovered.dispose();
          return existing;
        }
        final owners = platform.listeners(spec.port);
        if (!recovered.verified ||
            owners.length != 1 ||
            owners.single != recovered.pid) {
          _observe(spec, {...owners, recovered.pid});
        }
        final run = _attach(spec, recovered, tail);
        _status(
          spec.key,
          run.marker ? ServiceStatus.running : ServiceStatus.failed,
          run.marker ? '' : 'Reconnected. Readiness has not been confirmed.',
        );
        return run;
      } catch (_) {
        recovered.dispose();
        rethrow;
      }
    }
    final owners = platform.listeners(spec.port);
    if (owners.isNotEmpty) _observe(spec, owners);
    if (state(spec.id, spec.kind).status == ServiceStatus.observing) {
      _set(spec.key, const ServiceInformation());
    }
    return null;
  }

  /// Startup and registration probes never spawn or adopt an external process.
  Future<void> refresh(ServerEntity server) async {
    final id = server.id;
    if (id == null || !server.local || loading(id)) return;
    for (final kind in ServiceKind.values) {
      if (owns(id, kind) && state(id, kind).status != ServiceStatus.observing) {
        continue;
      }
      if (!owns(id, kind)) _set((id, kind), const ServiceInformation());
      if (kind.executable(server).isEmpty) continue;
      try {
        final plan = await ServicePlan.prepare(paths, server, [kind]);
        if (loading(id)) return;
        final run = await _inspect(plan.services.single);
        if (run != null &&
            state(id, kind).status == ServiceStatus.observing &&
            _listening(run, requireListener: true)) {
          _set(
            (id, kind),
            state(id, kind).copyWith(
              status: run.marker ? ServiceStatus.running : ServiceStatus.failed,
              processIds: [run.process.pid],
              reason: '',
            ),
          );
        }
      } catch (error) {
        if (state(id, kind).status != ServiceStatus.observing) {
          _status((id, kind), ServiceStatus.failed, error.toString());
        }
      }
    }
  }

  void cancel(String? id, {int? activityId}) {
    final op = _operations.value[id];
    if (op != null &&
        op.activity.cancellable &&
        op.failure == null &&
        (activityId == null || op.activity.id == activityId)) {
      op.cancelled = true;
      op.activity.cancellable = false;
      _advance(op, 'Cancelling');
      op.interrupt('Startup cancelled. Live services were left running.');
    }
  }

  Future<void> _exclusive(
    ServerEntity server,
    _Operation op,
    String action,
    Future<void> Function() body,
  ) async {
    final id = server.id!;
    if (loading(id)) throw StateError('An operation is already in progress.');
    final owner = _maintenance[id];
    if (owner != null && Zone.current[this] != owner) {
      throw StateError('Instance under maintenance.');
    }
    final release = owner == null ? _lock(server) : () {};
    try {
      if (!op.stopping && owner == null) _checkPending(server);
    } catch (_) {
      release();
      rethrow;
    }
    final record = op.activity = ServiceActivity(
      ++_serial,
      id,
      server.name,
      action,
      cancellable: !op.stopping && !op.clientOnly,
    );
    if (op.clientOnly) record.step = 'Launching client';
    _operations.value = {..._operations.value, id: op};
    _activity.value = [record, ...activity];
    try {
      await body();
      record.status = ActivityStatus.succeeded;
    } catch (_) {
      record.status = op.cancelled
          ? ActivityStatus.cancelled
          : ActivityStatus.failed;
      if (op.cancelled) record.step = 'Live services were left running.';
      rethrow;
    } finally {
      record.cancellable = false;
      record.finished = DateTime.now();
      _activity.value = [
        ...activity.where((a) => a.active),
        ...activity.where((a) => !a.active).take(24),
      ];
      _operations.value = {..._operations.value}..remove(id);
      release();
      op.done.complete();
    }
  }

  Future<void> launchClient(
    ServerEntity server,
    Future<void> Function() launch,
  ) {
    if (server.id == null) throw StateError('Choose an instance.');
    return _exclusive(
      server,
      _Operation(clientOnly: true),
      'Launch client',
      launch,
    );
  }

  Future<void> start(
    ServerEntity server, {
    ServiceKind? only,
    Duration? readinessTimeout,
    Future<void> Function(void Function() check)? play,
  }) async {
    final id = server.id;
    if (id == null) throw StateError('Choose an instance.');
    final op = _Operation();
    final action = play != null
        ? 'Play'
        : only == null
        ? 'Start all services'
        : 'Start ${only.label}';
    await _exclusive(server, op, action, () async {
      ServiceSpec? step;
      var stage = 'preflight';
      try {
        final kinds = only == null
            ? ServiceKind.values.where((k) => k.executable(server).isNotEmpty)
            : [only];
        if (kinds.isEmpty) throw StateError('No services configured.');
        final plan = await ServicePlan.prepare(paths, server, kinds);
        // Complete preflight for every target before launching the first.
        for (final spec in plan.services) {
          op.check();
          stage = '${spec.kind.label} preflight';
          final run = await _inspect(spec);
          if (run?.stopRequested == true) {
            throw StateError(
              'Shutdown is still pending. Check the log or retry Stop.',
            );
          }
          if (run != null) op.dependencies.add(spec.key);
          for (final other in _runs.values) {
            if (other.spec.key == spec.key) continue;
            if (other.spec.port == spec.port ||
                (spec.resource.isNotEmpty &&
                    other.spec.resource.isNotEmpty &&
                    PortablePaths.key(spec.resource) ==
                        PortablePaths.key(other.spec.resource))) {
              throw StateError(
                'Port, data directory or log already in use by ${other.spec.id}.',
              );
            }
          }
        }
        stage = 'external database';
        for (final target in plan.external) {
          op.check();
          _advance(op, 'Checking external database');
          if (!await op.probe(
            platform.databaseAvailable(target),
            startTimeout,
          )) {
            throw StateError(
              'Cannot connect to the configured MySQL port ${target.port}.',
            );
          }
        }
        for (final spec in plan.services) {
          op.check();
          stage = spec.kind.label;
          _advance(op, 'Waiting for $stage');
          step = spec;
          op.dependencies.add(spec.key);
          var run = _runs[spec.key];
          if (run == null) {
            _set(
              spec.key,
              const ServiceInformation(status: ServiceStatus.starting),
            );
            final tail = await _tail(spec);
            op.check();
            final owners = platform.listeners(spec.port);
            if (owners.isNotEmpty) _observe(spec, owners);
            final process = await platform.launch(spec);
            run = _attach(spec, process, tail);
            op.started.add(stage);
          }
          await _waitReady(run, op, readinessTimeout ?? startTimeout);
          step = null;
        }
        void check() {
          op.check();
          for (final spec in plan.services) {
            final run = _runs[spec.key];
            if (run == null ||
                !run.marker ||
                !_listening(run, requireListener: true)) {
              throw StateError('${spec.kind.label} is no longer ready.');
            }
          }
        }

        check();
        stage = 'client';
        if (play != null) {
          op.activity.cancellable = false;
          _advance(op, 'Launching client');
          await play(check);
        }
      } catch (error) {
        final started = op.started.isEmpty ? 'none' : op.started.join(', ');
        final message =
            '${server.name} · $stage\n$error\nStarted: $started. Check logs before retrying.';
        if (step != null &&
            state(id, step.kind).status != ServiceStatus.observing) {
          if (!op.cancelled) {
            _status(step.key, ServiceStatus.failed, message);
          } else if (owns(id, step.kind)) {
            _status(step.key, ServiceStatus.unconfirmed, op.failure!);
          } else if (state(id, step.kind).status == ServiceStatus.starting) {
            _status(step.key, ServiceStatus.stopped);
          }
        }
        throw StateError(message);
      }
    });
  }

  Future<void> _waitReady(_Run run, _Operation op, Duration limit) async {
    final spec = run.spec;
    _status(spec.key, ServiceStatus.starting);
    final clock = Stopwatch()..start();
    while (true) {
      op.check();
      if (_runs[spec.key] != run) throw StateError('Process exited.');
      if (clock.elapsed >= limit) {
        throw StateError(
          'Timed out waiting for fresh output and TCP ${spec.port}.',
        );
      }
      if (_listening(run) && (run.marker || run.process.previouslyReady)) {
        run.marker = true;
        if (spec.kind != ServiceKind.mysql ||
            await op.probe(
              platform.databaseAvailable((host: '127.0.0.1', port: spec.port)),
              limit - clock.elapsed,
            )) {
          op.check();
          _listening(run, requireListener: true);
          run.process.markReady();
          _status(spec.key, ServiceStatus.running);
          return;
        }
      }
      final remaining = limit - clock.elapsed;
      await op.pause(remaining < interval ? remaining : interval);
    }
  }

  Future<void> stop(ServerEntity server, {ServiceKind? only}) async {
    final id = server.id;
    if (id == null) throw StateError('Choose an instance.');
    if (_maintenance.containsKey(id) &&
        Zone.current[this] != _maintenance[id]) {
      throw StateError('Instance under maintenance.');
    }
    final pending = _operations.value[id];
    if (pending != null) {
      cancel(id);
      await pending.done.future;
      if (pending.stopping) return;
    }
    final op = _Operation(stopping: true);
    await _exclusive(
      server,
      op,
      only == null ? 'Stop all services' : 'Stop ${only.label}',
      () async {
        // Another launcher can have started dependencies since our last probe.
        // Recheck before stopping MySQL, including for an individual stop.
        if (server.local) {
          for (final kind in ServiceKind.values.reversed) {
            if (owns(id, kind) ||
                kind.executable(server).isEmpty ||
                (only != null && only != ServiceKind.mysql && kind != only)) {
              continue;
            }
            try {
              final plan = await ServicePlan.prepare(paths, server, [kind]);
              await _inspect(plan.services.single);
            } catch (error) {
              throw StateError(
                '${server.name} · Cannot verify ${kind.label} for shutdown. $error',
              );
            }
          }
        }
        for (final kind in ServiceKind.values.reversed) {
          if (only != null && kind != only) continue;
          final key = (id, kind);
          final run = _runs[key];
          if (run == null) {
            if (state(id, kind).status == ServiceStatus.observing) {
              throw StateError('${server.name} · ${state(id, kind).reason}');
            }
            continue;
          }
          if (kind == ServiceKind.mysql) {
            final dependent = _runs.values
                .where(
                  (other) =>
                      other != run &&
                      (other.spec.id == id ||
                          other.spec.databasePorts.contains(run.spec.port)),
                )
                .firstOrNull;
            if (dependent != null) {
              throw StateError(
                '${server.name} · Stop ${dependent.spec.kind.label} (${dependent.spec.id}) before MySQL.',
              );
            }
          }
          try {
            _listening(
              run,
              requireListener: run.marker || kind == ServiceKind.auth,
            );
            _status(key, ServiceStatus.stopping);
            _advance(op, 'Stopping ${kind.label}');
            run.stopRequested = true;
            await run.process.requestStop();
            final code = await run.process.exitCode.timeout(stopTimeout);
            if (code != 0) throw StateError('Unexpected exit ($code).');
          } catch (error) {
            final label = '${server.name} · ${kind.label}';
            final message = error is TimeoutException
                ? '$label did not exit within ${stopTimeout.inSeconds}s. No forced stop.\n'
                      'Check the service log for shutdown progress or a rejected command before retrying.'
                : '$label shutdown blocked. $error\nNo forced stop. Check logs before retrying.';
            if (state(id, kind).status != ServiceStatus.observing) {
              _status(key, ServiceStatus.failed, message);
            }
            throw StateError(message);
          }
        }
      },
    );
  }

  void dispose() {
    for (final op in _operations.value.values) {
      op.interrupt('Service manager disposed.');
    }
    for (final run in _runs.values) {
      run.dispose();
    }
    _runs.clear();
  }
}
