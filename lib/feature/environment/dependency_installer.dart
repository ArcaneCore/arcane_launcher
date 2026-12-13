import 'dart:io';

import 'package:arcane_launcher/core/task_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/dependencies.dart';
import 'package:arcane_launcher/feature/environment/package_cache.dart';
import 'package:arcane_launcher/platform/windows/installer.dart';
import 'package:arcane_launcher/platform/windows/toolchain.dart';
import 'package:path/path.dart' as p;

class DependencyInstaller {
  DependencyInstaller(
    this.cache,
    this.tools, {
    this.authenticate = verifySignature,
    this.systemInstall = installBuildTools,
    this.available = freeBytes,
  });
  final PackageCache cache;
  final WindowsToolchain tools;
  final Future<void> Function(String file) authenticate;
  final Future<int> Function(String file) systemInstall;
  final int? Function(String path) available;

  Future<ToolResult> install(
    Dependency def,
    TaskContext context, {
    File? local,
  }) async {
    final paths = cache.paths;
    final component = def.component;
    context.step('Checking ${component.title} destination');
    final dest = def.system ? null : Directory(paths.inside(def.location));
    if (dest != null && await dest.exists()) {
      context.log('Already installed. Verifying without replacing files.');
      return _verify(def, dest.path, context);
    }
    final free = available(paths.root);
    final space = def.spaceMiB * 1024 * 1024;
    if (free != null && free < space) {
      throw StateError(
        'Free at least ${def.spaceMiB} MiB in the launcher directory.',
      );
    }
    final file = await cache.obtain(def.package, context, local: local);
    context.check();
    if (def.system) {
      context.step('Verifying Visual Studio installer signature');
      final exit = await withReadLease(file.path, () async {
        await cache.revalidate(def.package);
        await authenticate(file.path);
        context.commit(
          'Waiting for Visual Studio Installer · cancel in its window',
        );
        return systemInstall(file.path);
      });
      context.log('Visual Studio Installer · exit $exit');
      if ([1223, 5004].contains(exit)) throw TaskCancelled();
      if (exit != 0 && exit != 3010) {
        throw StateError(
          'Visual Studio Installer exited with $exit. Review system changes and recheck.',
        );
      }
      context.step('Rechecking MSVC, MSBuild and SDK');
      final result = await tools.find(component, context);
      if (!result.ready) {
        throw StateError(
          '${result.error}. ${exit == 3010 ? "Restart Windows and check again." : "Check the Visual Studio components."}',
        );
      }
      return result;
    }
    final work = 'cache/staging/${context.task.id}';
    final staging = Directory(paths.inside(work));
    await staging.parent.create(recursive: true);
    if (await staging.exists()) {
      throw StateError('Staging directory already exists.');
    }
    await staging.create();
    try {
      if (def.type == PackageType.inno) {
        final sibling = local == null
            ? null
            : File(p.join(local.parent.path, innoExtract.filename));
        final helper = await cache.obtain(
          innoExtract,
          context,
          local: sibling != null && await sibling.exists() ? sibling : null,
        );
        context.step('Preparing verified innoextract');
        await unpackZip(
          helper.path,
          paths.inside('$work/helper'),
          8 * 1024 * 1024,
        );
        context.step('Extracting Boost headers and VC143 libraries');
        await runTool(
          context,
          paths.inside('$work/helper/innoextract.exe'),
          [
            '--silent',
            '--include',
            r'app\boost',
            '--include',
            r'app\lib64-msvc-14.3',
            file.path,
          ],
          directory: staging.path,
          timeout: const Duration(minutes: 12),
        );
      } else {
        context.step('Extracting ${component.title}');
        await unpackZip(file.path, staging.path, space);
        context.check();
        if (component == Component.openssl) {
          await Directory(paths.inside('$work/ssl'))
              .rename(paths.inside('$work/x64/ssl'));
        }
      }
      final source = def.folder == '.' ? work : '$work/${def.folder}';
      final directory = Directory(paths.inside(source));
      context.step('Verifying extracted files and version');
      await _verify(def, directory.path, context);
      await dest!.parent.create(recursive: true);
      context.check();
      if (await FileSystemEntity.type(
            paths.inside(def.location),
            followLinks: false,
          ) !=
          FileSystemEntityType.notFound) {
        throw StateError('Destination changed. Check the existing directory.');
      }
      context.commit('Publishing ${component.title} ${def.version}');
      await Directory(paths.inside(source)).rename(paths.inside(def.location));
      try {
        context.step('Rechecking installed ${component.title}');
        final result = await tools.inspect(
          component,
          paths.inside(def.location),
          context,
        );
        if (!result.ready || result.version != def.version) {
          throw StateError('Installed version failed the final check.');
        }
        return result;
      } catch (_) {
        // Only roll back the directory published by this operation.
        await Directory(paths.inside(def.location))
            .rename(paths.inside(source));
        rethrow;
      }
    } finally {
      final remaining = Directory(paths.inside(work));
      if (await remaining.exists()) await remaining.delete(recursive: true);
    }
  }

  Future<ToolResult> _verify(
    Dependency def,
    String root,
    TaskContext context,
  ) async {
    for (final relative in def.files) {
      context.check();
      final path = cache.paths.inside(relative, base: root);
      if (!File(path).existsSync()) {
        throw StateError('Missing $relative in ${def.component.title}.');
      }
      if (relative.endsWith('.exe') || relative.endsWith('.dll')) {
        context.log('Checking signature · ${p.basename(path)}');
        await authenticate(path);
      }
    }
    context.check();
    final result = await tools.inspect(def.component, root, context);
    if (!result.ready || result.version != def.version) {
      throw StateError('Expected ${def.version}, found ${result.version}.');
    }
    return result;
  }
}
