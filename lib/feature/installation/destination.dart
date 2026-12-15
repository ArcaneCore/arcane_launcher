import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/environment/package_cache.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/platform/windows/installer.dart';
import 'package:path/path.dart' as p;

Directory checkedFolder(String path) {
  final dir = Directory(PortablePaths.absolute(path));
  for (var current = dir; ; current = current.parent) {
    if (FileSystemEntity.isLinkSync(current.path)) {
      throw StateError('Choose a folder without links or junctions.');
    }
    if (current.parent.path == current.path) break;
  }
  return dir;
}

int? checkDestination(String path, int minimum, {bool resume = false}) {
  final dir = checkedFolder(path);
  if (dir.path == dir.parent.path ||
      File(path).existsSync() ||
      (!resume &&
          dir.existsSync() &&
          dir.listSync(followLinks: false).isNotEmpty)) {
    throw StateError(
      'Choose a new or empty directory. To reuse files, select Import directory.',
    );
  }
  var nearest = dir;
  while (!nearest.existsSync()) {
    if (nearest.parent.path == nearest.path) {
      throw StateError('Drive unavailable.');
    }
    nearest = nearest.parent;
  }
  final space = freeBytes(nearest.path);
  if ((space == null && Platform.isWindows) ||
      (space != null && space < minimum)) {
    throw StateError('Check free space on the destination drive.');
  }
  final test = nearest.createTempSync('.arcane-write-');
  test.deleteSync();
  return space;
}

class LocalPackage {
  LocalPackage._(this.path, this.root, this.summary, this.digest);
  final String path, root, digest;
  final ZipSummary summary;
  static const maxSize = 64 * 1024 * 1024 * 1024;

  static Future<LocalPackage> review(String path, String root) async {
    if (p.extension(path).toLowerCase() != '.zip' ||
        !File(PortablePaths.absolute(path)).existsSync()) {
      throw StateError('Choose a local ZIP archive.');
    }
    final summary = await inspectZip(path, maxSize, prebuilt: true);
    checkDestination(root, summary.bytes);
    return LocalPackage._(path, root, summary, await _hash(path));
  }

  static Future<String> _hash(String file) =>
      Isolate.run(() => hashFile(File(file)));

  Future<void> unpack(TaskContext ctx) async {
    final target = checkedFolder(root);
    checkDestination(root, summary.bytes);
    target.parent.createSync(recursive: true);
    final stage = target.parent.createTempSync('.arcane-zip-');
    try {
      ctx.step('Verifying local ZIP');
      requireMatch(await _hash(path), digest, 'ZIP');
      ctx.step('Extracting ${summary.files} files');
      final actual = await inspectZip(
        path,
        summary.bytes,
        destination: stage.path,
        prebuilt: true,
      );
      if (actual != summary) throw StateError('ZIP entries changed.');
      requireMatch(await _hash(path), digest, 'ZIP');
      ctx.check();
      checkDestination(root, 0);
      ctx.commit('Moving verified files to the empty directory');
      if (target.existsSync()) {
        target.deleteSync(); // Nonrecursive. Fails if no longer empty.
      }
      stage.renameSync(target.path);
    } finally {
      if (stage.existsSync()) await stage.delete(recursive: true);
    }
  }
}
