import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late TaskQueue queue;
  late Directory root;
  setUp(() {
    root = Directory.systemTemp.createTempSync('队列 test ');
    queue = TaskQueue(PortablePaths(root.path));
  });
  tearDown(() async {
    await queue.dispose();
    await root.delete(recursive: true);
  });
  TaskRecord submit(
    TaskWork work, {
    String key = 'cache',
    bool confirm = false,
    List<String> deps = const [],
    TaskQueue? other,
  }) => (other ?? queue).submit(
    instanceId: 'one',
    instanceName: 'One',
    operation: 'Probe',
    digest: taskDigest(['input']),
    resources: {key},
    dependencies: deps,
    confirm: confirm,
    run: work,
  );

  test('independent tasks run while a conflicting resource waits', () async {
    final gate = Completer<void>();
    final first = submit((ctx) async {
      ctx.step('Starting');
      await gate.future;
    });
    final next = submit((ctx) async => ctx.step('Next'));
    final other = submit((ctx) async => ctx.step('Parallel'), key: 'other');
    await queue.wait(other);
    expect(other.status, TaskStatus.succeeded);
    expect(first.status, TaskStatus.running);
    expect(next.status, TaskStatus.queued);
    gate.complete();
    await queue.wait(next);
    expect(next.status, TaskStatus.succeeded);
    expect(first.lastCompleted, 'Starting');
  });

  test('confirmation holds no lock, cancellation aborts once and blocks dependents', () async {
    final gate = Completer<void>();
    var aborts = 0;
    final pending = submit((ctx) async {
      ctx.step('Loading');
      ctx.abort = () {
        aborts++;
        gate.complete();
      };
      await gate.future;
      ctx.check();
    }, confirm: true);
    final free = submit((ctx) async {});
    await queue.wait(free);
    expect(free.status, TaskStatus.succeeded);
    expect(pending.status, TaskStatus.waitingForUser);
    queue.approve(pending);
    final after = submit((_) async => fail('must not run'), deps: [pending.id]);
    final skipped = submit((_) async => fail('must not run'));
    queue.cancel(skipped);
    queue.cancel(pending);
    queue.cancel(pending);
    expect(pending.status, TaskStatus.cancelling);
    await queue.wait(after);
    expect(aborts, 1);
    expect(pending.status, TaskStatus.cancelled);
    expect(skipped.status, TaskStatus.cancelled);
    expect(after.status, TaskStatus.failed);
    final post = submit((ctx) async {
      ctx.commit('Publishing');
      queue.cancel(ctx.task);
      expect(ctx.task.cancellable, isFalse);
    });
    await queue.wait(post);
    expect(post.status, TaskStatus.succeeded);
  });

  test(
    'restores interrupted work without replay and retains unknown versions',
    () async {
      final item = submit((ctx) async {
        ctx.step('Fetching');
        ctx.step('Verifying');
      });
      await queue.wait(item);
      final file = File(queue.paths.inside('storage/tasks/${item.id}.json'));
      final data = jsonDecode(file.readAsStringSync());
      data['status'] = 'running';
      data['ended'] = null;
      file.writeAsStringSync(jsonEncode(data));
      final future = File(queue.paths.inside('storage/tasks/${"f" * 24}.json'))
        ..writeAsStringSync('{"schema_version":2}');
      final restored = TaskQueue(queue.paths);
      await restored.restore();
      expect(restored.tasks.single.status, TaskStatus.interrupted);
      expect(restored.tasks.single.step, 'Verifying');
      expect(restored.warning, isNotNull);
      expect(future.readAsStringSync(), '{"schema_version":2}');
      expect(jsonDecode(file.readAsStringSync())['status'], 'interrupted');
      await restored.dispose();
    },
  );

  test('failure releases lock and logs and journal mask credentials', () async {
    final task = submit((ctx) async {
      ctx.step('Connect https://user:private@localhost/file?key=private');
      ctx.log('password=private\nhost;3306;user;private;world');
      throw StateError('token=private');
    });
    await queue.wait(task);
    expect(task.status, TaskStatus.failed);
    expect(queue.log(task), isNot(contains('private')));
    expect(jsonEncode(task), isNot(contains('private')));
    final next = submit((_) async {});
    await queue.wait(next);
    expect(next.status, TaskStatus.succeeded);
  });

  test('another Windows launcher cannot steal an active lock or interrupt its owner', () async {
    final gate = Completer<void>();
    final task = submit((ctx) => gate.future);
    await Future<void>.delayed(Duration.zero);
    final other = TaskQueue(queue.paths);
    await other.restore();
    final collision = submit((ctx) async {}, other: other);
    await other.wait(collision);
    gate.complete();
    await queue.wait(task);
    expect(task.status, TaskStatus.succeeded);
    expect(collision.status, TaskStatus.failed);
    expect(other.tasks, hasLength(1));
    await other.dispose();
  }, skip: !Platform.isWindows);
}
