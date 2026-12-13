import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcane_launcher/core/task_queue.dart';
import 'package:path/path.dart' as p;

/// Consume both pipes concurrently, even after the diagnostic limit. Never
/// echo the command line or the inherited environment into the journal.
Future<String> runTool(
  TaskContext context,
  String executable,
  List<String> args, {
  String? directory,
  Duration timeout = const Duration(seconds: 30),
}) async {
  context.check();
  if (!p.isAbsolute(executable)) {
    throw ArgumentError('Absolute tool path required');
  }
  final process = await Process.start(
    executable,
    args,
    workingDirectory: directory ?? p.dirname(executable),
  );
  context.abort = () => process.kill();
  if (context.cancelled) process.kill();
  var timedOut = false;
  final timer = Timer(timeout, () {
    timedOut = true;
    process.kill();
  });
  Future<String> consume(Stream<List<int>> stream) async {
    final out = BytesBuilder(copy: false);
    await for (final data in stream) {
      if (out.length < 32768) out.add(data.take(32768 - out.length).toList());
    }
    return utf8.decode(out.takeBytes(), allowMalformed: true).trim();
  }

  try {
    unawaited(process.stdin.close());
    final result = await (
      process.exitCode,
      consume(process.stdout),
      consume(process.stderr),
    ).wait;
    final (exit, output, errors) = result;
    final name = p.basename(executable);
    context.log('$name · exit $exit');
    if (output.isNotEmpty) context.log(output);
    if (errors.isNotEmpty) context.log(errors);
    context.check();
    if (timedOut) throw TimeoutException('$name timed out', timeout);
    if (exit != 0) throw StateError('$name exited with $exit. See task log.');
    return output;
  } finally {
    timer.cancel();
    context.abort = null;
  }
}
