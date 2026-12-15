import 'dart:async';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:path/path.dart' as p;

enum ServiceKind {
  mysql('MySQL', 'ready for connections'),
  auth('Auth', 'Added realm'),
  world('World', '(worldserver-daemon) ready...');

  const ServiceKind(this.label, this.marker);
  final String label;
  final String marker;

  String executable(ServerEntity s) => switch (this) {
    mysql => s.mysqldPath,
    auth => s.authServerPath,
    world => s.worldServerPath,
  };

  String config(ServerEntity s) => switch (this) {
    mysql => s.mysqlConfig,
    auth => s.authServerConfig,
    world => s.worldServerConfig,
  };

  String log(ServerEntity s) => switch (this) {
    mysql => '',
    auth => s.authServerLog,
    world => s.worldServerLog,
  };
}

typedef ServiceKey = (String, ServiceKind);
typedef DatabaseEndpoint = ({String host, int port});

/// Immutable input shared by the preflight, launcher and reconnection probe.
class ServiceSpec {
  ServiceSpec(
    ServerEntity server,
    this.kind,
    this.port, {
    this.databasePorts = const {},
    this.environment = const {},
  }) : id = server.id!,
       root = server.root,
       executable = kind.executable(server),
       config = kind.config(server),
       log = kind.log(server),
       data = kind == ServiceKind.mysql ? server.mysqlData : '';

  final String id, root, executable, config, log, data;
  final ServiceKind kind;
  final int port;
  final Set<int> databasePorts;
  final Map<String, String> environment;
  ServiceKey get key => (id, kind);
  String get resource => data.isNotEmpty ? data : log;

  List<Object> get identity => [
    id,
    kind.name,
    port,
    for (final path in [root, executable, config, data, log])
      path.isEmpty ? '' : PortablePaths.key(path),
  ];

  List<String> get arguments => kind == ServiceKind.mysql
      ? [
          if (config.isNotEmpty) '--defaults-file=$config',
          '--datadir=$data',
          '--port=$port',
          if (Platform.isWindows) '--no-monitor',
          '--console',
        ]
      : [
          // Boost path parsing can reject absolute names with spaces.
          if (config.isNotEmpty) ...[
            '-c',
            p.isWithin(p.dirname(executable), config)
                ? p.relative(config, from: p.dirname(executable))
                : config,
          ],
        ];
}

/// A capability for one launch, never a PID that can be passed to kill().
abstract interface class ServiceProcess {
  int get pid;
  Future<int> get exitCode;
  Iterable<Stream<List<int>>> get output;
  bool get verified;
  bool get previouslyReady;
  void markReady();
  Future<void> requestStop();
  void dispose();
}

abstract class ServicePlatform {
  Set<int> listeners(int port);
  ServiceProcess? reconnect(ServiceSpec spec);
  Future<ServiceProcess> launch(ServiceSpec spec);
  Object? fileId(String path) => null;
  void Function() lock(String resource) => () {};

  Future<bool> databaseAvailable(DatabaseEndpoint endpoint) async {
    Socket? socket;
    const timeout = Duration(seconds: 2);
    try {
      socket = await Socket.connect(
        endpoint.host,
        endpoint.port,
        timeout: timeout,
      );
      final header = await socket
          .expand((bytes) => bytes)
          .take(5)
          .toList()
          .timeout(timeout);
      // Initial server greeting: three length bytes, sequence 0, protocol 10.
      return header.length == 5 &&
          (header[0] | header[1] << 8 | header[2] << 16) > 1 &&
          header[3] == 0 &&
          header[4] == 10;
    } on IOException {
      return false;
    } on TimeoutException {
      return false;
    } finally {
      socket?.destroy();
    }
  }
}

/// Other desktop targets retain direct, session-only child management.
class DesktopServices extends ServicePlatform {
  final _children = <int, _Child>{};

  @override
  Set<int> listeners(int port) => {
    if (_children[port] case final child?) child.pid,
  };

  @override
  ServiceProcess? reconnect(ServiceSpec spec) => null;

  @override
  Future<ServiceProcess> launch(ServiceSpec spec) async {
    final process = await Process.start(
      spec.executable,
      spec.arguments,
      workingDirectory: File(spec.executable).parent.path,
    );
    final child = _Child(process);
    _children[spec.port] = child;
    unawaited(
      process.exitCode.then((_) {
        if (_children[spec.port] == child) _children.remove(spec.port);
      }),
    );
    return child;
  }
}

class _Child implements ServiceProcess {
  _Child(this.process) {
    unawaited(exitCode.then((_) => verified = false));
  }
  final Process process;
  @override
  int get pid => process.pid;
  @override
  Future<int> get exitCode => process.exitCode;
  @override
  Iterable<Stream<List<int>>> get output => [process.stdout, process.stderr];
  @override
  bool verified = true;
  @override
  bool get previouslyReady => false;
  @override
  void markReady() {}
  @override
  Future<void> requestStop() async {
    if (verified) process.kill(ProcessSignal.sigterm);
  }

  @override
  void dispose() {}
}
