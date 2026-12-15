import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/feature/installation/extraction.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

/// A move report is read-only. It must work with no Git, compiler or network.
List<String> moveWarnings(ServerEntity s, PortablePaths launcher) {
  final warnings = <String>[];
  if (s.root.isEmpty || !s.local) return warnings;
  final root = PortablePaths(s.root);
  if (launcher.isExternal(s.root)) {
    warnings.add(
      'The instance is outside the launcher folder. Copy it separately and rebind it.',
    );
  }
  for (final (name, exe, conf) in [
    ('World', s.worldServerPath, s.worldServerConfig),
    ('Auth', s.authServerPath, s.authServerConfig),
    ('MySQL', s.mysqldPath, s.mysqlConfig),
  ]) {
    if (conf.isEmpty || exe.isEmpty) continue;
    try {
      launcher.checkTarget(s.root, conf);
      final doc = ConfigDocument.parseBytes(File(conf).readAsBytesSync());
      if (doc.problems.isNotEmpty) {
        warnings.add('$name · inspect syntax before moving.');
      }
      for (final key
          in name == 'MySQL'
              ? ['datadir', 'basedir']
              : ['SourceDirectory', 'MySQLExecutable', 'DataDir', 'LogsDir']) {
        final values = doc.entries
            .where((e) => e.key.toLowerCase() == key.toLowerCase())
            .toList();
        if (values.isEmpty) continue;
        if (values.length != 1) {
          warnings.add('$name · duplicate $key');
          continue;
        }
        final value = values.single.displayValue;
        if (value.isEmpty) {
          if (key == 'SourceDirectory') {
            warnings.add('$name · check compiled SQL location before moving.');
          }
          continue;
        }
        final path = p.normalize(p.join(p.dirname(exe), value));
        if (p.isAbsolute(value) || p.isRootRelative(value)) {
          warnings.add('$name · $key uses a fixed path. Review after moving.');
        } else if (!p.isWithin(root.root, path) && !p.equals(root.root, path)) {
          warnings.add('$name · $key points outside the instance.');
        } else if (FileSystemEntity.typeSync(path, followLinks: false) ==
            FileSystemEntityType.notFound) {
          warnings.add('$name · missing $key target.');
        }
      }
    } catch (_) {
      warnings.add('$name · cannot verify the configured paths.');
    }
  }
  try {
    for (final file in [
      operationFile,
      restorePending,
      configPending,
      extractionJournal,
      '.arcane/installation.json',
    ]) {
      if (File(root.inside(file)).existsSync()) {
        warnings.add('Finish $file before moving.');
      }
    }
  } catch (_) {
    warnings.add('Check linked or inaccessible operation paths.');
  }
  return warnings;
}
