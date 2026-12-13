import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:signals/signals.dart';

String taskDigest(Object input) =>
    sha256.convert(utf8.encode(jsonEncode(input))).toString();

String redact(String text) => text
    .replaceAll(RegExp(r'://[^/\s]+@'), '://***@')
    .replaceAll(RegExp(r'\?[^\s#]+'), '?***')
    .replaceAll(
      RegExp(
        r'\b(?:password|passwd|pwd|token|secret|authorization|api[_-]?key)(?:\s*[:=]\s*|\s+).+',
        caseSensitive: false,
      ),
      '[redacted]',
    )
    .replaceAll(RegExp(r'\S+;\d+;[^;\s]+;[^;]*;\S+'), '[database]');

enum TaskStatus {
  queued,
  waitingForUser,
  running,
  cancelling,
  succeeded,
  failed,
  cancelled,
  interrupted;

  bool get finished => index >= succeeded.index;
}

class TaskCancelled implements Exception {}

typedef TaskWork = Future<void> Function(TaskContext context);

/// The journal contains identities and digests only. Never deserialize work,
/// executable paths, command lines or approvals from a portable history file.
class TaskRecord {
  TaskRecord._(
    this.id,
    this.instanceId,
    this.instanceName,
    this.operation,
    this.digest,
    this.resources,
    this.dependencies,
    this.retryOf,
    this.created,
    this.status,
  );

  final String id, instanceId, instanceName, operation, digest;
  final List<String> resources, dependencies;
  final String? retryOf;
  final DateTime created;
  DateTime? ended;
  TaskStatus status;
  String step = 'Queued';
  String? lastCompleted, error;
  double? progress;
  bool _sealed = false;

  String get logPath => 'logs/tasks/$id.log';
  bool get active => !status.finished;
  bool get cancellable => active && !_sealed && status != TaskStatus.cancelling;
  Duration get elapsed => (ended ?? DateTime.now()).difference(created);

  Map<String, Object?> toJson() => {
    'schema_version': 1,
    'id': id,
    'instance': instanceId,
    'name': instanceName,
    'operation': operation,
    'digest': digest,
    'resources': resources,
    'dependencies': dependencies,
    'retryOf': retryOf,
    'log': logPath,
    'created': created.millisecondsSinceEpoch,
    'ended': ended?.millisecondsSinceEpoch,
    'status': status.name,
    'step': step,
    'lastCompleted': lastCompleted,
    'error': error,
  };

  factory TaskRecord._read(String id, Map data) {
    if (data['schema_version'] != 1 || data['id'] != id) {
      throw const FormatException('Unknown task history format');
    }
    return TaskRecord._(
        id,
        data['instance'],
        redact(data['name']),
        redact(data['operation']),
        data['digest'],
        List.unmodifiable(data['resources']),
        List.unmodifiable(data['dependencies']),
        data['retryOf'],
        DateTime.fromMillisecondsSinceEpoch(data['created']),
        TaskStatus.values.byName(data['status']),
      )
      ..step = redact(data['step'])
      ..lastCompleted = data['lastCompleted'] == null
          ? null
          : redact(data['lastCompleted'])
      ..error = data['error'] == null ? null : redact(data['error'])
      ..ended = data['ended'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(data['ended']);
  }
}

class TaskContext {
  TaskContext._(this._queue, this.task);
  final TaskQueue _queue;
  final TaskRecord task;
  void Function()? abort;
  bool get cancelled => task.status == TaskStatus.cancelling;
  void check() {
    if (cancelled) throw TaskCancelled();
  }

  void step(String label) {
    check();
    if (task.step != 'Queued' && task.step != 'Awaiting confirmation') {
      task.lastCompleted = task.step;
    }
    task.step = redact(label);
    task.progress = null;
    _queue._save(task);
    log(label);
  }

  void log(String line) => _queue._append(task, line);

  void progress(int done, int? total) {
    if (total == null || total <= 0) return;
    final value = (done / total).clamp(0.0, 1.0);
    if (task.progress != null && value - task.progress! < .005 && value < 1) {
      return;
    }
    task.progress = value;
    _queue._notify();
  }

  /// Do not offer cancellation once entering an indivisible publish or
  /// handing control to a system installer.
  void commit(String label) {
    check();
    task._sealed = true;
    step(label);
  }
}

class _Job {
  _Job(this.context, this.work, this.owner);
  final TaskContext context;
  final TaskWork work;
  final RandomAccessFile owner;
  final locks = <RandomAccessFile>[];
  final done = Completer<void>();
}

class TaskQueue {
  TaskQueue(this.paths, {this.parallelism = 2}) : assert(parallelism > 0);
  final PortablePaths paths;
  final int parallelism;
  final _records = <TaskRecord>[];
  final _jobs = <String, _Job>{};
  final _changed = signal(0);
  String? warning;
  bool _closed = false;
  int _running = 0;

  List<TaskRecord> get tasks {
    _changed.value;
    return List.unmodifiable(_records);
  }

  void _notify() => _changed.value = _changed.peek() + 1;
  File _file(String name) => File(paths.inside(name));
  static const _history = 'storage/tasks';
  static const _maxLog = 64 * 1024;
  static final _id = RegExp(r'^[a-f0-9]{24}$');

  RandomAccessFile _lock(String key) {
    final file = _file('storage/locks/${taskDigest(key)}.lock');
    file.parent.createSync(recursive: true);
    final handle = file.openSync(mode: FileMode.append);
    try {
      handle.lockSync();
      return handle;
    } catch (_) {
      handle.closeSync();
      rethrow;
    }
  }

  Future<void> restore() async {
    try {
      final dir = Directory(paths.inside(_history));
      if (!await dir.exists()) return;
      await for (final file in dir.list(followLinks: false)) {
        final id = p.basenameWithoutExtension(file.path);
        if (file is! File ||
            !file.path.endsWith('.json') ||
            !_id.hasMatch(id) ||
            _records.any((r) => r.id == id)) {
          continue;
        }
        try {
          if (await file.length() > 65536) throw const FormatException();
          final record = TaskRecord._read(
            id,
            jsonDecode(await file.readAsString()),
          );
          if (record.active) {
            // A second launcher may still own this job.
            RandomAccessFile? owner;
            try {
              owner = _lock('task:$id');
              final current = TaskRecord._read(
                id,
                jsonDecode(file.readAsStringSync()),
              );
              if (!current.active) {
                _records.add(current);
                continue;
              }
              _records.add(current);
              _finish(
                current,
                TaskStatus.interrupted,
                'Launcher closed. Review the last step before retrying.',
              );
            } on FileSystemException {
              warning = 'Some tasks may still be owned by another launcher.';
            } finally {
              owner?.closeSync();
            }
          } else {
            _records.add(record);
          }
        } catch (_) {
          warning = 'Unreadable task records were left unchanged. Check storage/tasks or upgrade Arcane.';
        }
      }
      _records.sort((a, b) => b.created.compareTo(a.created));
    } catch (e) {
      warning = redact('$e');
    }
    _notify();
  }

  void _save(TaskRecord task) {
    final file = _file('$_history/${task.id}.json');
    file.parent.createSync(recursive: true);
    final next = _file('$_history/${task.id}.tmp');
    next.writeAsStringSync(jsonEncode(task), flush: true);
    next.renameSync(file.path);
    _notify();
  }

  void _append(TaskRecord task, String line) {
    final file = _file(task.logPath);
    file.parent.createSync(recursive: true);
    final safe = redact(line);
    final entry =
        '${DateTime.now().toIso8601String()}  ${safe.substring(0, min(2048, safe.length))}\n';
    if (file.existsSync() && file.lengthSync() >= _maxLog) {
      file.renameSync(_file('${task.logPath}.old').path);
    }
    file.writeAsStringSync(entry, mode: FileMode.append);
  }

  String log(TaskRecord task) {
    try {
      return [
            for (final suffix in ['.old', '']) _file('${task.logPath}$suffix'),
          ]
          .where((f) => f.existsSync() && f.lengthSync() <= _maxLog + 10000)
          .map((f) => redact(f.readAsStringSync()))
          .join();
    } catch (e) {
      return redact('$e');
    }
  }

  TaskRecord submit({
    required String instanceId,
    required String instanceName,
    required String operation,
    required String digest,
    required TaskWork run,
    Set<String> resources = const {},
    List<String> dependencies = const [],
    bool confirm = false,
    String? retryOf,
  }) {
    if (_closed) throw StateError('Queue closed');
    for (final id in dependencies) {
      if (!_records.any((r) => r.id == id)) {
        throw StateError('Unknown dependency');
      }
    }
    final random = Random.secure();
    final id = List.generate(
      12,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final record = TaskRecord._(
      id,
      instanceId,
      redact(instanceName),
      redact(operation),
      digest,
      List.unmodifiable(resources.toList()..sort()),
      List.unmodifiable(dependencies),
      retryOf,
      DateTime.now(),
      confirm ? TaskStatus.waitingForUser : TaskStatus.queued,
    )..step = confirm ? 'Awaiting confirmation' : 'Queued';
    final owner = _lock('task:$id');
    try {
      _append(record, '${record.instanceName} · $operation · ${record.step}');
      _records.insert(0, record);
      _jobs[id] = _Job(TaskContext._(this, record), run, owner);
      _save(record);
    } catch (_) {
      _records.remove(record);
      _jobs.remove(id);
      owner.closeSync();
      rethrow;
    }
    scheduleMicrotask(_pump);
    return record;
  }

  Future<void> wait(TaskRecord task) =>
      _jobs[task.id]?.done.future ?? Future.value();

  void approve(TaskRecord task) {
    if (task.status != TaskStatus.waitingForUser ||
        !_jobs.containsKey(task.id)) {
      return;
    }
    task.status = TaskStatus.queued;
    task.step = 'Queued';
    try {
      _save(task);
    } catch (e) {
      _finish(task, TaskStatus.failed, redact('$e'));
      return;
    }
    _pump();
  }

  void cancel(TaskRecord task) {
    if (!task.cancellable) return;
    final job = _jobs[task.id];
    if (job == null) return;
    if (task.status == TaskStatus.running) {
      task.status = TaskStatus.cancelling;
      job.context.abort?.call();
      _notify();
    } else {
      _finish(task, TaskStatus.cancelled);
      scheduleMicrotask(_pump);
    }
  }

  void _pump() {
    if (_closed) return;
    final held = {
      for (final job in _jobs.values)
        if (job.context.task.status == TaskStatus.running ||
            job.context.cancelled)
          ...job.context.task.resources,
    };
    for (final job in _jobs.values.toList()) {
      if (_running >= parallelism) break;
      final task = job.context.task;
      if (task.status != TaskStatus.queued) continue;
      final deps = task.dependencies.map(
        (id) => _records.firstWhere((r) => r.id == id),
      );
      if (deps.any(
        (d) => d.status.finished && d.status != TaskStatus.succeeded,
      )) {
        _finish(task, TaskStatus.failed, 'Prerequisite did not complete.');
        continue;
      }
      if (deps.any((d) => d.active) || task.resources.any(held.contains)) {
        continue;
      }
      try {
        for (final key in task.resources) {
          job.locks.add(_lock('resource:$key'));
        }
      } catch (e) {
        _finish(
          task,
          TaskStatus.failed,
          'Resource busy or unavailable. Retry later. $e',
        );
        continue;
      }
      held.addAll(task.resources);
      _running++;
      task.status = TaskStatus.running;
      unawaited(_run(job));
    }
  }

  Future<void> _run(_Job job) async {
    final task = job.context.task;
    try {
      _save(task);
      await job.work(job.context);
      job.context.check();
      task.lastCompleted = task.step;
      _finish(task, TaskStatus.succeeded);
    } catch (e) {
      if (job.context.cancelled || e is TaskCancelled) {
        _finish(task, TaskStatus.cancelled);
      } else {
        _finish(task, TaskStatus.failed, redact('$e'));
      }
    } finally {
      _running--;
      scheduleMicrotask(_pump);
    }
  }

  void _finish(TaskRecord task, TaskStatus status, [String? error]) {
    if (!task.active) return;
    task.status = status;
    task.error = error;
    task.progress = null;
    task.ended = DateTime.now();
    final job = _jobs.remove(task.id);
    try {
      _save(task);
      _append(task, '${status.name}  ${error ?? task.step}');
    } catch (e) {
      warning = 'Task history unavailable. ${redact('$e')}';
      _notify();
    } finally {
      if (job != null) {
        for (final handle in [...job.locks, job.owner]) {
          handle.closeSync();
        }
        job.done.complete();
      }
    }
  }

  Future<void> dispose() async {
    _closed = true;
    for (final task in _records.where((t) => t.active)) {
      cancel(task);
    }
    await Future.wait(_jobs.values.map((j) => j.done.future));
    _changed.dispose();
  }
}
