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
  Map<String, String>? environment,
  bool quiet = false,
  bool allowMissing = false,
  int captureLimit = 32768,
  BytesBuilder? stdoutBytes,
  bool streamLog = false,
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
    environment: environment,
  );
  context.abort = () => process.kill();
  if (context.cancelled) process.kill();
  var timedOut = false;
  final timer = Timer(timeout, () {
    timedOut = true;
    process.kill();
  });
  var truncated = false;
  Future<String> consume(
    Stream<List<int>> stream, {
    BytesBuilder? binary,
  }) async {
    if (streamLog && !quiet) {
      await for (final line
          in stream
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())) {
        if (line.isNotEmpty) context.log(line);
      }
      return '';
    }
    final out = binary ?? BytesBuilder(copy: false);
    await for (final data in stream) {
      if (binary != null && out.length + data.length > captureLimit) {
        truncated = true;
      }
      if (out.length < captureLimit) {
        out.add(data.take(captureLimit - out.length).toList());
      }
    }
    if (binary != null) return '';
    return utf8.decode(out.takeBytes(), allowMalformed: true).trim();
  }

  try {
    unawaited(process.stdin.close());
    final result = await (
      process.exitCode,
      consume(process.stdout, binary: stdoutBytes),
      consume(process.stderr),
    ).wait;
    final (exit, output, errors) = result;
    final name = p.basename(executable);
    context.log('$name · exit $exit');
    if (!quiet && !streamLog) {
      if (output.isNotEmpty) context.log(output);
      if (errors.isNotEmpty) context.log(errors);
    }
    context.check();
    if (timedOut) throw TimeoutException('$name timed out', timeout);
    if (truncated) throw StateError('$name output exceeds the size limit.');
    if (allowMissing && exit == 1) return '';
    if (exit != 0) throw StateError('$name exited with $exit. See task log.');
    return output;
  } finally {
    timer.cancel();
    context.abort = null;
  }
}
