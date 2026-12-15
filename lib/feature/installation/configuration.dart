import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/feature/config/review.dart';
import 'package:arcane_launcher/feature/version/candidate.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'database.dart';

/// Change only the selected values in a new template, preserving comments,
/// unknown fields, mixed line endings, spacing and the UTF-8 byte order mark.
String configure(List<int> bytes, Map<String, String> values) {
  final original = ConfigDocument.parseBytes(bytes).source;
  final bom = original.startsWith('\uFEFF') ? '\uFEFF' : '';
  final document = ConfigDocument.parse(original.substring(bom.length));
  var text = document.source;
  for (final entry in values.entries) {
    final key = RegExp.escape(entry.key);
    final pattern = RegExp(
      '^([ \\t]*$key[ \\t]*=[ \\t]*)("[^"\\r\\n]*"|[^\\s#]+)(?=[ \\t]*(?:#.*)?\\r?\$)',
      multiLine: true,
    );
    if (document.entries.where((e) => e.key == entry.key).length != 1 ||
        pattern.allMatches(text).length != 1) {
      throw StateError(
        'Missing, invalid or duplicate template key · ${entry.key}',
      );
    }
    text = text.replaceFirstMapped(pattern, (m) => '${m[1]}${entry.value}');
  }
  return '$bom$text';
}

Map<String, List<int>> initialConfigs(
  ServerEntity s,
  Candidate candidate,
  String secret,
) {
  final root = instanceRoot(s);
  final mysql = p.join(p.dirname(s.mysqldPath), 'mysql.exe');
  final runtime = root.inside('core');
  final executable = p.relative(mysql, from: runtime).replaceAll(r'\', '/');
  if (executable.contains(RegExp(r'["\r\n]'))) {
    throw StateError('Unsupported MySQL path.');
  }
  final result = <String, List<int>>{};
  for (final path in candidate.files.keys.where(
    (n) => n.endsWith('.conf.dist'),
  )) {
    final original = File(root.inside('${candidate.folder}/files/$path'))
        .readAsBytesSync();
    final live = path.substring(0, path.length - 5);
    final issues = configProblems(ConfigDocument.parseBytes(original));
    if (issues.isNotEmpty) {
      throw StateError('$path · ${issues.join(" · ")}');
    }
    if (path.startsWith('configs/modules/')) {
      result[live] = original;
      continue;
    }
    final auth = live.endsWith('authserver.conf');
    final world = live.endsWith('worldserver.conf');
    String db(String name) => '"127.0.0.1;${s.mysqlPort};acore;$secret;$name"';
    result[live] = utf8.encode(
      configure(original, {
        'SourceDirectory': '"./sql-source"',
        'MySQLExecutable': '"$executable"',
        'LoginDatabaseInfo': db(schemas[0]),
        if (!auth) ...{
          'CharacterDatabaseInfo': db(schemas[1]),
          'WorldDatabaseInfo': db(schemas[2]),
        },
        'Updates.EnableDatabases': auth
            ? '1'
            : world
            ? '6'
            : '7',
        'Updates.AutoSetup': '1',
        if (world || auth) 'BindIP': '"127.0.0.1"',
        if (auth) 'RealmServerPort': '${s.authPort}',
        if (world) ...{
          'WorldServerPort': '${s.worldPort}',
          'DataDir': '"./data"',
          'RealmID': '1',
        },
      }),
    );
  }
  return result;
}

void writeMissing(
  PortablePaths runtime,
  Map<String, List<int>> configs, {
  required bool resume,
}) {
  for (final entry in configs.entries) {
    final dest = File(runtime.inside(entry.key));
    if (dest.existsSync()) {
      if (!resume) {
        throw StateError('Configuration already exists. Review ${entry.key}.');
      }
      requireMatch(
        hashFile(dest),
        sha256.convert(entry.value).toString(),
        entry.key,
      );
    }
  }
  for (final entry in configs.entries) {
    final file = File(runtime.inside(entry.key));
    if (file.existsSync()) continue;
    file.parent.createSync(recursive: true);
    file.createSync(exclusive: true);
    file.writeAsBytesSync(entry.value, flush: true);
  }
  for (final entry in configs.entries) {
    requireMatch(
      fileHash(runtime, entry.key),
      sha256.convert(entry.value).toString(),
      entry.key,
    );
  }
}
