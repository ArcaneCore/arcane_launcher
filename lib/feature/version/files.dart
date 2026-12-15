import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

typedef Json = Map<String, dynamic>;
typedef Hashes = Map<String, String>;

const deploymentFile = '.arcane/deployment.json';
const operationFile = '.arcane/operations/pending.json';
const configPending = '.arcane/operations/config.json';
const restorePending = '.arcane/operations/restore.json';
const moduleFile = '.arcane/modules.yaml';

bool supportsBuild(ServerEntity s) =>
    s.local &&
    s.id != null &&
    s.mode == InstanceMode.source &&
    s.adapter == 'azerothcore' &&
    s.root.isNotEmpty &&
    s.sourcePath.isNotEmpty;

PortablePaths instanceRoot(ServerEntity s) {
  if (!supportsBuild(s)) {
    throw StateError('Choose an AzerothCore source instance.');
  }
  final paths = PortablePaths(s.root);
  if (!Directory(paths.root).existsSync() ||
      FileSystemEntity.isLinkSync(paths.root) ||
      !p.equals(paths.inside('code'), s.sourcePath)) {
    throw StateError(
      'Requires a dedicated instance with a separate code/ directory.',
    );
  }
  return paths;
}

String checkedId(dynamic id) {
  if (id is! String || !RegExp(r'^[0-9a-f]{24}$').hasMatch(id)) {
    throw const FormatException('Invalid operation ID');
  }
  return id;
}

String relative(String path, String base) =>
    p.relative(path, from: base).replaceAll(r'\', '/');

Json? readJson(PortablePaths paths, String name) {
  final f = File(paths.inside(name));
  if (!f.existsSync()) return null;
  final data = jsonDecode(f.readAsStringSync()) as Json;
  if (data['schema_version'] != 1) {
    throw FormatException('Unsupported format · $name');
  }
  return data;
}

void saveJson(PortablePaths paths, String name, Json data) {
  readJson(paths, name);
  final f = File(paths.inside(name));
  f.parent.createSync(recursive: true);
  final temp = File(
    paths.inside('$name.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp'),
  );
  temp.createSync(exclusive: true);
  try {
    temp.writeAsStringSync(
      jsonEncode({'schema_version': 1, ...data}),
      flush: true,
    );
    temp.renameSync(paths.inside(name));
  } finally {
    if (temp.existsSync()) temp.deleteSync();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest digest;
  @override
  void add(Digest data) => digest = data;
  @override
  void close() {}
}

String hashFile(File f) {
  final output = _DigestSink();
  final sink = sha256.startChunkedConversion(output);
  final reader = f.openSync();
  try {
    while (true) {
      final bytes = reader.readSync(512 * 1024);
      if (bytes.isEmpty) break;
      sink.add(bytes);
    }
    sink.close();
    return output.digest.toString();
  } finally {
    reader.closeSync();
  }
}

String? fileHash(PortablePaths paths, String name) {
  final file = File(paths.inside(name));
  return file.existsSync() ? hashFile(file) : null;
}

/// Stable ordering, no links, no traversal into Git administrative data.
/// Heavy file I/O is called from worker isolates.
Hashes tree(
  String root, {
  bool source = false,
  String? copyTo,
  Map<String, String>? moduleRoots,
}) {
  final paths = PortablePaths(root);
  final dest = copyTo == null ? null : PortablePaths(copyTo);
  final files = <String, String>{};
  void walk(Directory dir) {
    final entries = dir.listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final entry in entries) {
      if (source && p.basename(entry.path).toLowerCase() == '.git') continue;
      final name = relative(entry.path, root);
      if (entry is Directory) {
        if (moduleRoots != null && p.posix.dirname(name) == 'modules') continue;
        if (dest != null) {
          Directory(dest.inside(name)).createSync(recursive: true);
        }
        walk(entry);
      } else if (entry is File) {
        files[name] = hashFile(entry);
        if (dest != null) {
          final target = File(dest.inside(name));
          target.parent.createSync(recursive: true);
          target.createSync(exclusive: true);
          entry.copySync(target.path);
        }
      } else {
        throw FileSystemException('Links are unsupported', paths.inside(name));
      }
    }
  }

  final dir = Directory(root);
  if (FileSystemEntity.isLinkSync(root)) {
    throw FileSystemException('Linked directory', root);
  }
  if (dest != null) Directory(dest.root).createSync(recursive: true);
  walk(dir);
  // Preserve core-owned files such as modules/CMakeLists.txt. Only approved
  // directories are overlaid into the isolated source snapshot.
  if (moduleRoots != null) {
    for (final e in moduleRoots.entries) {
      final prefix = 'modules/${e.key}';
      final part = tree(e.value, source: true, copyTo: dest?.inside(prefix));
      for (final file in part.entries) {
        files['$prefix/${file.key}'] = file.value;
      }
    }
  }
  return files;
}

Future<Hashes> inspectTree(
  String path, {
  bool source = false,
  String? copyTo,
  Map<String, String>? moduleRoots,
}) => Isolate.run(
  () => tree(path, source: source, copyTo: copyTo, moduleRoots: moduleRoots),
);

String hashMap(Map<String, dynamic> files) => taskDigest({
  for (final name in files.keys.toList()..sort()) name: files[name],
});

void requireMatch(String? actual, String? expected, String item) {
  if (actual != expected) {
    throw StateError('$item changed or failed verification. Review again.');
  }
}
