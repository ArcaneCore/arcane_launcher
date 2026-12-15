import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/installation/checkout.dart';
import 'package:arcane_launcher/feature/version/builder.dart';
import 'package:arcane_launcher/feature/version/source.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:arcane_launcher/schema/server.dart';

/// Clone the selected trusted local branch. No existing service or data access.
Future<void> main(List<String> args) async {
  if (!Platform.isWindows || (args.length != 5 && args.length != 6)) {
    throw ArgumentError(
      'Pass trusted checkout, branch, Boost, OpenSSL and MySQL program folders.',
    );
  }
  final temp = await Directory.systemTemp.createTemp('p6-');
  final paths = PortablePaths(temp.path);
  final queue = TaskQueue(paths);
  final server = ServerEntity(
    id: 'smoke',
    root: paths.root,
    sourcePath: paths.inside('code'),
    mode: InstanceMode.source,
    adapter: 'azerothcore',
  );
  final prefs = {
    Component.boost: args[2],
    Component.openssl: args[3],
    Component.mysql: args[4],
  };
  try {
    final task = queue.submit(
      instanceId: 'smoke',
      instanceName: 'Test',
      operation: 'Full source build',
      digest: 'local',
      run: (ctx) async {
        final chain = <Component, ToolResult>{};
        for (final c in Component.values) {
          final t = await WindowsToolchain(paths)
              .find(c, ctx, selected: prefs[c] ?? '');
          if (!t.ready) throw StateError('${c.name} · ${t.error}');
          chain[c] = t;
        }
        final git = chain[Component.git]!.path;
        await InstallSource(args[0], args[1]).clone(ctx, git, paths, 'code');
        final repo = SourceRepository(server, git, ctx);
        final candidate = await CandidateBuilder(
          repo,
          chain,
          const BuildRequest(local: true, jobs: 6),
        ).build(await repo.inspect());
        await candidate!.verify(server);
        if (args.length == 6) {
          final output = Directory(PortablePaths.absolute(args[5]));
          if (output.existsSync()) {
            throw StateError('Choose a new output directory.');
          }
          final copy = await inspectTree(
            paths.inside('${candidate.folder}/files'),
            copyTo: output.path,
          );
          requireMatch(
            hashMap(copy),
            hashMap(candidate.files),
            'Exported smoke test files',
          );
        }
        stdout.writeln(
          'Verified ${candidate.commit} · ${candidate.files.length} candidate files',
        );
      },
    );
    stdout.writeln(paths.inside(task.logPath));
    await queue.wait(task);
    if (task.error != null) throw StateError(queue.log(task));
  } finally {
    await queue.dispose();
    await temp.delete(recursive: true);
  }
}
