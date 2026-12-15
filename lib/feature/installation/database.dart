import 'dart:io';
import 'dart:math';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/task_process.dart';
import 'package:arcane_launcher/core/task_queue.dart';
import 'package:arcane_launcher/feature/version/files.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

const schemas = ['acore_auth', 'acore_characters', 'acore_world'];

String _secret() {
  final rng = Random.secure();
  return List.generate(
    24,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Only prepares a private database in a fresh staging directory. Existing
/// installations are never passed to --initialize or to the bootstrap SQL.
class InitialDatabase {
  InitialDatabase(this.server);
  final ServerEntity server;
  PortablePaths get root => instanceRoot(server);
  String get client => p.join(p.dirname(server.mysqldPath), 'mysql.exe');
  String get servicePassword {
    final value = File(root.inside('database/service.cnf'))
        .readAsLinesSync()
        .last;
    if (!RegExp(r'^password=[0-9a-f]{48}$').hasMatch(value)) {
      throw StateError('Check database/service.cnf.');
    }
    return value.substring('password='.length);
  }

  static String identity(PortablePaths db) => taskDigest([
    for (final name in ['my.ini', 'admin.cnf', 'service.cnf', 'data/auto.cnf'])
      hashFile(File(db.inside(name))),
  ]);

  Future<void> create(
    TaskContext ctx, {
    void Function(String)? beforePublish,
  }) async {
    final dest = root.inside('database');
    if (FileSystemEntity.typeSync(dest) != FileSystemEntityType.notFound) {
      throw StateError(
        'Database directory already exists. Nothing was initialized.',
      );
    }
    final stage = Directory(root.inside('.arcane/mysql-${ctx.task.id}'));
    if (stage.existsSync()) {
      throw StateError('Database staging directory already exists.');
    }
    stage.createSync(recursive: true);
    final db = PortablePaths(stage.path);
    final data = Directory(db.inside('data'))..createSync();
    void file(String name, String content) {
      File(db.inside(name))
        ..createSync(exclusive: true)
        ..writeAsStringSync(content, flush: true);
    }

    final rootKey = _secret();
    final service = _secret();
    file('admin.cnf', '[client]\nuser=root\npassword=$rootKey\n');
    file('service.cnf', '[client]\nuser=acore\npassword=$service\n');
    file(
      'my.ini',
      '[mysqld]\nbind-address=127.0.0.1\nport=${server.mysqlPort}\nmysqlx=OFF\nskip-name-resolve\nskip-log-bin\n',
    );
    file(
      'bootstrap.sql',
      [
        "ALTER USER 'root'@'localhost' IDENTIFIED BY '$rootKey';",
        "CREATE USER 'acore'@'127.0.0.1' IDENTIFIED BY '$service';",
        for (final name in schemas) ...[
          'CREATE DATABASE $name CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;',
          "GRANT ALL PRIVILEGES ON $name.* TO 'acore'@'127.0.0.1';",
        ],
        '',
      ].join('\n'),
    );
    final script = File(db.inside('bootstrap.sql'));
    try {
      if (data.listSync().isNotEmpty) {
        throw StateError('Expected empty database staging.');
      }
      await runTool(
        ctx,
        server.mysqldPath,
        [
          '--no-defaults',
          '--initialize-insecure',
          '--skip-networking',
          '--mysqlx=OFF',
          '--skip-log-bin',
          '--datadir=${data.path}',
          '--init-file=${script.path}',
          '--console',
        ],
        directory: stage.path,
        quiet: true,
        timeout: const Duration(minutes: 5),
      );
    } finally {
      script.deleteSync();
    }
    for (final name in schemas) {
      if (!Directory(db.inside('data/$name')).existsSync()) {
        throw StateError('Missing initial schema $name.');
      }
    }
    if (Directory(root.inside('database')).existsSync()) {
      throw StateError('Database path changed. Review before continuing.');
    }
    beforePublish?.call(identity(db));
    stage.renameSync(dest);
  }

  /// Connect using a private option file. Check the server identity before
  /// touching realm 1, including on retries after an interrupted startup.
  Future<void> verify(TaskContext ctx, {bool realm = false}) async {
    Future<String> sql(String query) => runTool(
      ctx,
      client,
      [
        '--defaults-file=${root.inside('database/service.cnf')}',
        '--no-login-paths',
        '--protocol=TCP',
        '--host=127.0.0.1',
        '--port=${server.mysqlPort}',
        '--connect-timeout=5',
        '--batch',
        '--raw',
        '--skip-column-names',
        '-e',
        query,
      ],
      directory: root.root,
      quiet: true,
    );
    final identity = (await sql(
      "SELECT @@datadir, @@port, CURRENT_USER(), (SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name IN ('acore_auth','acore_world','acore_characters'))",
    )).split('\t');
    if (identity.length != 4 ||
        !p.equals(identity.first, server.mysqlData) ||
        identity[1] != '${server.mysqlPort}' ||
        identity[2] != 'acore@127.0.0.1' ||
        identity[3] != '3') {
      throw StateError('Cannot verify local database identity and schemas.');
    }
    if (realm) {
      final port = server.worldPort!;
      final value = await sql(
        "UPDATE acore_auth.realmlist SET port=$port WHERE id=1 AND address='127.0.0.1'; SELECT port FROM acore_auth.realmlist WHERE id=1 AND address='127.0.0.1'",
      );
      requireMatch(value, '$port', 'Local realm');
    }
  }
}
