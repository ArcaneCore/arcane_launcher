import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:arcane_launcher/emulator/azeroth_core.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

class ServicePlan {
  final services = <ServiceSpec>[];
  final external = <DatabaseEndpoint>{};

  static Future<ServicePlan> prepare(
    PortablePaths paths,
    ServerEntity server,
    Iterable<ServiceKind> kinds,
  ) async {
    if (!server.local || server.id == null) {
      throw StateError('Choose a local instance.');
    }
    final plan = ServicePlan();
    final ports = <int>{};
    final resources = <String>{};
    final endpoints = <DatabaseEndpoint>{};
    final updaters = <ServiceKind>[];
    final adapter = AzerothCore();
    for (final kind in kinds) {
      final exe = kind.executable(server);
      final conf = kind.config(server);
      if (exe.isEmpty) {
        throw StateError('Configure ${kind.label} in Settings → Instances.');
      }
      paths.checkTarget(server.root, exe);
      if (conf.toLowerCase().endsWith('.dist') ||
          (server.adapter == 'azerothcore' &&
              kind != ServiceKind.mysql &&
              conf.isEmpty)) {
        throw StateError(
          'Select a live ${kind.label} configuration instead of a template.',
        );
      }
      if (conf.isNotEmpty) paths.checkTarget(server.root, conf);
      if (kind == ServiceKind.mysql &&
          (server.mysqlData.isEmpty ||
              !Directory(server.mysqlData).existsSync())) {
        throw StateError(
          'Select an existing MySQL data directory. Nothing was initialized.',
        );
      }
      final warnings = <String>[];
      final values = await adapter.config(
        conf,
        warnings,
        mysql: kind == ServiceKind.mysql,
      );
      if (warnings.isNotEmpty) throw StateError(warnings.join('\n'));
      final (field, stored, fallback) = switch (kind) {
        ServiceKind.mysql => ('port', server.mysqlPort, 3306),
        ServiceKind.auth => ('RealmServerPort', server.authPort, 3724),
        ServiceKind.world => ('WorldServerPort', server.worldPort, 8085),
      };
      final port = values.containsKey(field)
          ? int.tryParse(values[field]!)
          : stored ?? fallback;
      if (port == null || port < 1 || port > 65535 || !ports.add(port)) {
        throw StateError(
          '${kind.label} has an invalid or duplicate port ($port).',
        );
      }
      final localPorts = <int>{};
      for (final key in [
        'LoginDatabaseInfo',
        'WorldDatabaseInfo',
        'CharacterDatabaseInfo',
      ]) {
        final fields = values[key]?.split(';');
        if (fields == null || kind == ServiceKind.mysql) continue;
        final dbPort = fields.length < 2 ? null : int.tryParse(fields[1]);
        if (dbPort == null ||
            dbPort < 1 ||
            dbPort > 65535 ||
            fields.first.isEmpty) {
          throw StateError('Check the host and TCP port in $key ($conf).');
        }
        final host = fields.first.trim().toLowerCase();
        if (_loopback(host)) localPorts.add(dbPort);
        endpoints.add((host: host, port: dbPort));
      }
      final spec = ServiceSpec(
        server,
        kind,
        port,
        databasePorts: Set.unmodifiable(localPorts),
        environment: kind == ServiceKind.auth
            ? _authEnvironment(adapter, server, values)
            : const {},
      );
      if (spec.resource.isNotEmpty &&
          !resources.add(PortablePaths.key(spec.resource))) {
        throw StateError('Check duplicate data or log paths.');
      }
      plan.services.add(spec);
      if (kind == ServiceKind.mysql) continue;
      if (server.adapter == 'azerothcore' &&
          values.containsKey('Updates.EnableDatabases')) {
        final mask = int.tryParse(values['Updates.EnableDatabases']!);
        if (mask == null) {
          throw StateError('Invalid Updates.EnableDatabases in $conf.');
        }
        if (mask.isOdd) updaters.add(kind);
      }
    }
    if (updaters.length > 1) {
      throw StateError(
        'Both services update the login database. Keep flag 1 of Updates.EnableDatabases in only one configuration. For example, use Auth 1 and World 6 to update all three databases.',
      );
    }
    final mysql = plan.services
        .where((s) => s.kind == ServiceKind.mysql)
        .firstOrNull;
    for (final endpoint in endpoints) {
      final local = _loopback(endpoint.host);
      if (mysql != null && local && endpoint.port != mysql.port) {
        throw StateError(
          'MySQL port ${mysql.port} differs from configured database port ${endpoint.port}.',
        );
      }
      if (mysql == null || !local) plan.external.add(endpoint);
    }
    return plan;
  }

  // A fast Auth restart can truncate and finish writing Auth.log between
  // polls. LogTail must treat a replacement snapshot as historical. Ask the
  // stock appender to append for this child so the new marker follows EOF.
  static Map<String, String> _authEnvironment(
    AzerothCore adapter,
    ServerEntity server,
    Map<String, String> values,
  ) {
    final log = server.authServerLog;
    if (server.adapter != 'azerothcore' ||
        values['Appender.Auth'] != '2,5,0,Auth.log,w' ||
        (values['LogFile'] ?? '').isNotEmpty ||
        log.isEmpty ||
        !p.equals(
          log,
          adapter.logPath(values, p.dirname(server.authServerPath), 'Auth'),
        ) ||
        !File(log).existsSync()) {
      return const {};
    }
    return const {'AC_APPENDER_AUTH': '2,5,0,Auth.log,a'};
  }

  static bool _loopback(String host) =>
      const {'127.0.0.1', 'localhost', '::1'}.contains(host);
}
