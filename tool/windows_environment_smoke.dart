// Local archives by default. Never invoke a system installer or server.
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/dependency_installer.dart';
import 'package:arcane_launcher/feature/environment/package_cache.dart';
import 'package:arcane_launcher/platform/windows/installer.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> folders) async {
  if (!Platform.isWindows) throw UnsupportedError('Windows required.');
  final online = folders.length == 1 && folders.single == '--online';
  final temp = await Directory.systemTemp.createTemp('Arcane 工具 ');
  final paths = PortablePaths(temp.path);
  final queue = TaskQueue(paths);
  final tools = WindowsToolchain(paths);
  final cache = online
      ? PackageCache(paths)
      : PackageCache(
          paths,
          download: (package, output, context) async {
            final file = folders
                .map((f) => File(p.join(f, package.filename)))
                .firstWhere((f) => f.existsSync());
            await file.copy(output.path);
          },
        );
  final installer = DependencyInstaller(
    cache,
    tools,
    systemInstall: (_) => throw StateError('System installation prohibited'),
  );
  try {
    for (final component in Component.values) {
      final def = component.definition;
      final task = queue.submit(
        instanceId: 'smoke',
        instanceName: 'Temporary',
        operation: component.title,
        digest: def.package.key,
        run: (ctx) async {
          if (def.system && folders.isNotEmpty) {
            final setup = await cache.obtain(def.package, ctx);
            await withReadLease(setup.path, () async {
              await cache.revalidate(def.package);
              await verifySignature(setup.path);
            });
          }
          if (!def.system && folders.isNotEmpty) {
            await installer.install(def, ctx);
          }
          final actual = await tools.find(component, ctx);
          if (!actual.ready ||
              (folders.isNotEmpty &&
                  !def.system &&
                  !p.isWithin(temp.path, actual.path))) {
            throw StateError(actual.error ?? 'Unexpected system fallback');
          }
          stdout.writeln(
            '${component.title} · ${actual.version} · ${actual.path}',
          );
        },
      );
      await queue.wait(task);
      if (task.status != TaskStatus.succeeded) {
        stderr.writeln(queue.log(task));
        exitCode = 1;
      }
    }
  } finally {
    await queue.dispose();
    await temp.delete(recursive: true);
  }
}
