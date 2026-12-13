import 'dart:async';
import 'dart:convert';

import 'package:arcane_launcher/core/service_process.dart';

class FakeProcess implements ServiceProcess {
  FakeProcess(this.spec, this.pid, this.platform);
  final ServiceSpec spec;
  final FakeServices platform;
  final stdout = StreamController<List<int>>();
  final stderr = StreamController<List<int>>();
  final done = Completer<int>();
  @override
  final int pid;
  bool identityMatches = true;
  bool ignoreStop = false;
  @override
  bool previouslyReady = false;
  @override
  void markReady() => previouslyReady = true;
  @override
  bool get verified => identityMatches && !done.isCompleted;
  @override
  Future<int> get exitCode => done.future;
  @override
  Iterable<Stream<List<int>>> get output => [stdout.stream, stderr.stream];
  void ready() => stdout.add(utf8.encode('${spec.kind.marker}\n'));
  void exit([int code = 0]) {
    if (done.isCompleted) return;
    platform.ports[spec.port]?.remove(pid);
    done.complete(code);
    stdout.close();
    stderr.close();
  }

  @override
  Future<void> requestStop() async {
    platform.stops.add(spec.kind);
    if (!ignoreStop) exit();
  }

  @override
  void dispose() {}
}

class FakeServices extends ServicePlatform {
  final ports = <int, Set<int>>{};
  final children = <FakeProcess>[];
  final stops = <ServiceKind>[];
  final databases = <DatabaseEndpoint>[];
  bool databaseOnline = true;
  bool autoReady = false;
  bool listen = true;
  Completer<void>? launching;
  @override
  Future<bool> databaseAvailable(DatabaseEndpoint endpoint) async {
    databases.add(endpoint);
    return databaseOnline;
  }

  @override
  Set<int> listeners(int port) => ports[port] ?? {};
  @override
  ServiceProcess? reconnect(ServiceSpec spec) => null;
  @override
  Future<ServiceProcess> launch(ServiceSpec spec) async {
    final process = FakeProcess(spec, children.length + 101, this);
    children.add(process);
    if (listen) ports[spec.port] = {process.pid};
    if (autoReady) process.ready();
    await launching?.future;
    return process;
  }

  Future<FakeProcess> child(int index) async {
    for (var i = 0; i < 200 && children.length <= index; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return children[index];
  }

  void dispose() {
    for (final child in children) {
      child.exit();
    }
  }
}
