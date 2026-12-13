import 'dart:async';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:path/path.dart' as p;

class ProcessUtil {
  Future<Process> start(String name, {List<String>? arguments}) {
    final executable = PortablePaths.absolute(name);
    return Process.start(
      executable,
      arguments ?? [],
      workingDirectory: p.dirname(executable),
    );
  }

  Future<Process> startHidden(String name, {List<String>? arguments}) async {
    final process = await start(name, arguments: arguments);
    unawaited(process.stdout.drain<void>().catchError((_) {}));
    unawaited(process.stderr.drain<void>().catchError((_) {}));
    return process;
  }
}
