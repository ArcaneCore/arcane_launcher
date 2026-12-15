import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'requirements.dart';

typedef ModuleRows = Map<String, Json>;

String managedPath(String task, String name) =>
    '.arcane/workspace/modules/${checkedId(task)}/${moduleId(name)}';

/// Module paths are never taken from the catalog. Only explicit local
/// registrations may refer to arbitrary folders, and are always read-only.
String moduleRoot(PortablePaths root, String id, Json row) {
  moduleId(id);
  final path = row['path'];
  if (row['managed'] != null) {
    if (row['source'] != 'git' || path != managedPath(row['managed'], id)) {
      throw FormatException('Invalid managed module · $id');
    }
    return root.inside(path);
  }
  if (row['registered'] == true) {
    if (row['source'] != 'local') {
      throw FormatException('Expected local module · $id');
    }
    final dir = root.decode(path);
    if (dir.isEmpty ||
        p.equals(dir, root.root) ||
        p.isWithin(dir, root.root) ||
        p.isWithin(root.inside('.arcane'), dir) ||
        p.equals(dir, root.inside('.arcane')) ||
        p.isWithin(root.inside('code'), dir) ||
        p.equals(dir, root.inside('code'))) {
      throw StateError(
        'Choose a separate local module folder. Modules in code/modules are discovered directly.',
      );
    }
    return dir;
  }
  if (path != 'code/modules/$id') {
    throw FormatException('Review module mapping · $id');
  }
  return root.inside(path);
}

ModuleRows? readModules(PortablePaths root) {
  final file = File(root.inside(moduleFile));
  if (!file.existsSync()) return null;
  if (file.lengthSync() > 4 * 1024 * 1024) {
    throw const FormatException('Oversized modules.yaml');
  }
  final doc = jsonDecode(jsonEncode(loadYaml(file.readAsStringSync())));
  if (doc is! Json || doc['schema_version'] != 1 || doc['modules'] is! List) {
    throw const FormatException('Unsupported modules.yaml');
  }
  final rows = <String, Json>{};
  final names = <String>{};
  for (final m in (doc['modules'] as List).cast<Json>()) {
    final id = moduleId(m['id']);
    if (!names.add(id.toLowerCase()) ||
        m['enabled'] is! bool ||
        !const {null, 'git', 'local'}.contains(m['source']) ||
        (m['commit'] != null && m['auto_update'] == true)) {
      throw FormatException('Invalid or duplicate module · $id');
    }
    moduleRoot(root, id, m);
    rows[id] = m;
  }
  return rows;
}

/// JSON is a YAML subset. This keeps SHA strings, numeric names and refs
/// unambiguous. Only the reviewed baseline can be replaced.
void writeModules(
  PortablePaths root,
  ModuleRows rows,
  String? baseline,
  String task,
) {
  final temp = File(root.inside('$moduleFile.${checkedId(task)}.tmp'));
  temp.parent.createSync(recursive: true);
  temp.createSync(exclusive: true);
  try {
    final content = const JsonEncoder.withIndent('  ')
        .convert({'schema_version': 1, 'modules': rows.values.toList()});
    temp.writeAsStringSync(content, flush: true);
    if (temp.readAsStringSync() != content ||
        temp.lengthSync() > 4 * 1024 * 1024) {
      throw StateError('Could not verify module selection.');
    }
    requireMatch(fileHash(root, moduleFile), baseline, 'Module selection');
    if (File(root.inside(operationFile)).existsSync()) {
      throw StateError('Complete deployment recovery first.');
    }
    temp.renameSync(root.inside(moduleFile));
  } finally {
    if (temp.existsSync()) temp.deleteSync();
  }
}
