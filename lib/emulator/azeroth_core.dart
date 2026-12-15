import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

class SourceEvidence {
  String branch = '';
  String origin = '';
  final modules = <String, String>{};
}

/// Read-only layout and configuration interpretation. No Git, build or
/// installation command is involved in discovery.
class AzerothCore {
  Future<SourceEvidence> inspect(
    ServerEntity server,
    List<String> warnings,
  ) async {
    final root = PortablePaths(server.root);
    final evidence = SourceEvidence();
    try {
      if (File(root.inside('build/CMakeCache.txt')).existsSync()) {
        server.buildPath = root.inside('build');
      }
      for (final prefix in ['code/', '']) {
        final project = root.inside('${prefix}CMakeLists.txt');
        if (!File(project).existsSync()) continue;
        final git = root.inside('$prefix.git');
        if (!Directory(git).existsSync() &&
            !File(git).existsSync() &&
            !(await File(
              project,
            ).readAsString()).toLowerCase().contains('azerothcore')) {
          continue;
        }
        server.sourcePath = p.dirname(project);
        server.mode = InstanceMode.source;
        server.adapter = 'azerothcore';
        final head = File(root.inside('$prefix.git/HEAD'));
        if (head.existsSync()) {
          final line = (await head.readAsString()).trim();
          if (line.startsWith('ref: refs/heads/')) {
            evidence.branch = line.substring('ref: refs/heads/'.length);
          }
        }
        final config = File(root.inside('$prefix.git/config'));
        if (config.existsSync()) {
          var origin = false;
          for (final line in await config.readAsLines()) {
            if (line.trim().startsWith('[')) {
              origin = line.trim() == '[remote "origin"]';
            }
            if (!origin || !line.trim().startsWith(RegExp(r'url\s*='))) {
              continue;
            }
            final url = Uri.tryParse(
              line.substring(line.indexOf('=') + 1).trim(),
            );
            if (url != null && url.host.isNotEmpty) {
              evidence.origin = '${url.host}${url.path}';
            }
          }
        }
        final modules = Directory(root.inside('${prefix}modules'));
        if (modules.existsSync()) {
          await for (final entry in modules.list(followLinks: false)) {
            final name = p.basename(entry.path);
            if (entry is! Directory || name.startsWith('.')) continue;
            final metadata = FileSystemEntity.typeSync(
              p.join(entry.path, '.git'),
              followLinks: false,
            );
            evidence.modules[name] = switch (metadata) {
              FileSystemEntityType.directory ||
              FileSystemEntityType.file => 'Git',
              FileSystemEntityType.notFound => 'local',
              _ => 'unknown',
            };
          }
        }
        break;
      }
    } on FileSystemException catch (error) {
      warnings.add('Cannot inspect ${error.path}');
    } on FormatException {
      warnings.add('Could not read source metadata.');
    }
    return evidence;
  }

  Future<Map<String, String>> config(
    String file,
    List<String> warnings, {
    bool mysql = false,
  }) async {
    final result = <String, String>{};
    if (file.isEmpty) return result;
    if (file.toLowerCase().endsWith('.dist')) {
      warnings.add(
        'Template only. Create the live configuration before starting $file',
      );
    }
    try {
      if (!mysql) {
        final doc = ConfigDocument.parseBytes(await File(file).readAsBytes());
        for (final key in doc.duplicates) {
          if (const {
            'LoginDatabaseInfo',
            'WorldDatabaseInfo',
            'CharacterDatabaseInfo',
            'Updates.EnableDatabases',
            'WorldServerPort',
            'RealmServerPort',
            'SourceDirectory',
            'MySQLExecutable',
          }.contains(key)) {
            final lines = doc.byKey[key]!.map((e) => e.number).join(', ');
            warnings.add('Duplicate $key in $file · lines $lines');
          }
        }
        for (final entry in doc.entries) {
          result[entry.key] = entry.displayValue;
        }
        return result;
      }
      var enabled = true;
      for (final raw in await File(file).readAsLines()) {
        final line = raw.trim();
        if (line.startsWith('[')) {
          enabled = line.toLowerCase() == '[mysqld]';
        }
        if (!enabled || line.startsWith('#') || line.startsWith(';')) continue;
        final eq = line.indexOf('=');
        if (eq <= 0) continue;
        final key = line.substring(0, eq).trim();
        final value = line.substring(eq + 1).trim();
        final quoted = RegExp(r'^"([^"]*)"').firstMatch(value);
        result[key] = quoted?.group(1) ?? value.split('#').first.trim();
      }
    } on FileSystemException {
      warnings.add('Could not read $file');
    } on FormatException {
      warnings.add('Unknown text encoding in $file');
    }
    return result;
  }

  String logPath(Map<String, String> conf, String runtime, String appender) {
    final fields = conf['Appender.$appender']?.split(',');
    final name = (conf['LogFile'] ?? '').trim();
    final filename = name.isNotEmpty
        ? name
        : fields != null && fields.length >= 4 && fields.first.trim() == '2'
        ? fields[3].trim()
        : '';
    if (filename.isEmpty) return '';
    final logs = conf['LogFileDir'] ?? conf['LogsDir'] ?? '';
    return p.normalize(p.join(runtime, logs, filename));
  }

  Future<void> inspectDatabase(
    ServerEntity server,
    List<String> warnings,
  ) async {
    if (server.mysqldPath.isEmpty) return;
    final bin = p.dirname(server.mysqldPath);
    final mysql = p.dirname(bin);
    final paths = PortablePaths(server.root);
    String firstExisting(List<String> candidates, {bool directory = false}) {
      for (final candidate in candidates) {
        if (!p.isWithin(paths.root, candidate)) continue;
        final path = paths.inside(p.relative(candidate, from: paths.root));
        if (directory
            ? Directory(path).existsSync()
            : File(path).existsSync()) {
          return path;
        }
      }
      return '';
    }

    server.mysqlConfig = firstExisting([
      p.join(mysql, 'my.ini'),
      p.join(bin, 'my.ini'),
      p.join(paths.root, 'database', 'my.ini'),
      p.join(paths.root, 'my.ini'),
    ]);
    final ini = await config(server.mysqlConfig, warnings, mysql: true);
    server.mysqlPort = int.tryParse(ini['port'] ?? '');
    final data = ini['datadir'] ?? '';
    server.mysqlData = data.isNotEmpty
        ? p.normalize(p.join(bin, data))
        : firstExisting([
            p.join(mysql, 'data'),
            p.join(paths.root, 'database', 'data'),
          ], directory: true);
    if (server.adapter == 'azerothcore' &&
        (server.mysqlData.isEmpty ||
            !Directory(server.mysqlData).existsSync())) {
      warnings.add(
        'MySQL data directory unverified. No data will be initialized.',
      );
    }
  }
}
