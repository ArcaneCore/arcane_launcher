import 'dart:io';

import 'package:path/path.dart' as p;

/// The executable directory is the only implicit base. Relative references
/// never fall back to the process working directory.
class PortablePaths {
  PortablePaths([String? directory])
    : root = absolute(directory ?? p.dirname(Platform.resolvedExecutable));

  final String root;

  bool isExternal(String value) =>
      value.isNotEmpty &&
      p.isAbsolute(value) &&
      !p.isRootRelative(value) &&
      !p.equals(root, value) &&
      !p.isWithin(root, value);

  static String absolute(String path) {
    if (!p.isAbsolute(path) ||
        p.isRootRelative(path) ||
        path.contains('\x00') ||
        RegExp(r'^[\\/]{2}[?.][\\/]').hasMatch(path)) {
      throw FormatException('Expected an absolute path', path);
    }
    return p.normalize(path);
  }

  /// Reject traversal and links (including Windows directory junctions) even
  /// when the final file or some of its parents do not exist yet.
  String inside(String relative, {String? base}) {
    final origin = base == null ? root : absolute(base);
    if (relative == '.') return origin;
    final parts = relative.split(RegExp(r'[\\/]'));
    var current = origin;
    for (final part in parts) {
      if (part.isEmpty ||
          part == '.' ||
          part == '..' ||
          part.contains(RegExp(r'[:\x00]')) ||
          (Platform.isWindows && (part.endsWith(' ') || part.endsWith('.')))) {
        throw FormatException('Unsafe relative path', relative);
      }
      current = p.join(current, part);
      if (FileSystemEntity.typeSync(current, followLinks: false) ==
          FileSystemEntityType.link) {
        throw FileSystemException('Linked paths are not portable', current);
      }
    }
    return current;
  }

  String resolve(String path, {String? base}) {
    if (path.isEmpty) return '';
    return p.isAbsolute(path) ? absolute(path) : inside(path, base: base);
  }

  /// Recheck ancestors immediately before using a configured file. A folder
  /// may have been replaced by a junction since the profile was loaded.
  void checkTarget(String instance, String path) {
    if (instance.isNotEmpty && !isExternal(instance)) {
      inside(p.relative(instance, from: root));
    }
    final origin = instance.isNotEmpty && p.isWithin(instance, path)
        ? instance
        : root;
    if (p.isWithin(origin, path)) {
      inside(p.relative(path, from: origin), base: origin);
    }
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw FileSystemException('File was moved or replaced', path);
    }
  }

  static String key(String path) {
    var value = absolute(path);
    if (Directory(value).existsSync()) {
      value = Directory(value).resolveSymbolicLinksSync();
    } else if (File(value).existsSync()) {
      value = File(value).resolveSymbolicLinksSync();
    }
    return Platform.isWindows ? value.toLowerCase() : value;
  }

  /// Internal paths are stored as plain strings. A sibling such as a shared
  /// client can still travel with the launcher, even for an external instance.
  Object encode(String path, {String? base}) {
    if (path.isEmpty) return '';
    final full = resolve(path, base: base);
    for (final origin in {if (base != null) base, root}) {
      if (!p.equals(origin, full) && !p.isWithin(origin, full)) continue;
      final relative = p.relative(full, from: origin).replaceAll(r'\', '/');
      inside(relative, base: origin);
      if (base != null && !p.equals(origin, base)) {
        return {'location': 'launcher', 'path': relative};
      }
      return relative;
    }
    return {'location': 'external', 'path': full.replaceAll(r'\', '/')};
  }

  String decode(Object? ref, {String? base}) {
    if (ref == null || ref == '') return '';
    if (ref is String) return inside(ref, base: base);
    if (ref is Map && ref['path'] is String) {
      final path = ref['path'] as String;
      if (ref['location'] == 'external') return absolute(path);
      if (ref['location'] == 'launcher') return inside(path);
    }
    throw const FormatException('Invalid path or location');
  }

  Map<String, Object> entry(String field, String path) {
    final ref = encode(path);
    return ref is Map
        ? {'location': 'external', field: ref['path'] as String}
        : {'location': 'internal', field: ref};
  }

  String readEntry(String field, Map row) => switch (row['location']) {
    'external' => absolute(row[field] as String),
    'internal' => decode(row[field]),
    _ => throw FormatException('Invalid $field location'),
  };
}
