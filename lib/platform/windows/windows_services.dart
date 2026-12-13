import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:arcane_launcher/core/portable_paths.dart';
import 'package:arcane_launcher/core/service_log.dart';
import 'package:arcane_launcher/core/service_process.dart';
import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';
import 'package:win32/winsock2.dart' show AF_INET, AF_INET6;

final _kernel = DynamicLibrary.open('kernel32.dll');
final _openMapping = _kernel
    .lookupFunction<
      IntPtr Function(Uint32, Int32, Pointer<Utf16>),
      int Function(int, int, Pointer<Utf16>)
    >('OpenFileMappingW');
final _map = _kernel
    .lookupFunction<
      Pointer<Int64> Function(IntPtr, Uint32, Uint32, Uint32, IntPtr),
      Pointer<Int64> Function(int, int, int, int, int)
    >('MapViewOfFile');
final _unmap = _kernel
    .lookupFunction<
      Int32 Function(Pointer<Int64>),
      int Function(Pointer<Int64>)
    >('UnmapViewOfFile');
final _tcpTable = DynamicLibrary.open('iphlpapi.dll')
    .lookupFunction<
      Uint32 Function(
        Pointer<Uint32>,
        Pointer<Uint32>,
        Int32,
        Uint32,
        Int32,
        Uint32,
      ),
      int Function(Pointer<Uint32>, Pointer<Uint32>, int, int, int, int)
    >('GetExtendedTcpTable');

String _digest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();
String _name(String key) => 'Local\\Arcane.$key';
typedef _Stamp = ({int pid, int created, int host});

/// The host publishes the actual child's PID and FILETIME in an OS object
/// scoped to the exact profile. No PID files travel with the portable folder.
_Stamp? _read(String key) => using((arena) {
  const read = 4; // FILE_MAP_READ
  final handle = _openMapping(
    read,
    FALSE,
    _name(key).toNativeUtf16(allocator: arena),
  );
  // Missing/inaccessible mapping means there is no control capability.
  // Listener checks and the host's exclusive leases still apply.
  if (handle == 0) return null;
  try {
    final view = _map(handle, read, 0, 0, 24);
    if (view == nullptr) throw StateError('Cannot read the service identity.');
    try {
      final pid = view[2];
      return pid == 0 ? null : (pid: pid, created: view[0], host: view[1]);
    } finally {
      _unmap(view);
    }
  } finally {
    CloseHandle(handle);
  }
});

bool _matches(_Stamp stamp, String executable) => using((arena) {
  final process = OpenProcess(
    PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE,
    FALSE,
    stamp.pid,
  );
  if (process == 0) return false;
  try {
    final times = arena<FILETIME>(4);
    if (GetProcessTimes(process, times, times + 1, times + 2, times + 3) == 0 ||
        (times.ref.dwHighDateTime << 32 | times.ref.dwLowDateTime) !=
            stamp.created) {
      return false;
    }
    final size = arena<Uint32>()..value = 32768;
    final path = arena<Uint16>(size.value).cast<Utf16>();
    return QueryFullProcessImageName(process, 0, path, size) != 0 &&
        PortablePaths.key(path.toDartString(length: size.value)) ==
            executable &&
        WaitForSingleObject(process, 0) == WAIT_TIMEOUT;
  } finally {
    CloseHandle(process);
  }
});

class WindowsServices extends ServicePlatform {
  WindowsServices(this.paths);
  final PortablePaths paths;

  @override
  Object? fileId(String path) => using((arena) {
    final handle = CreateFile(
      path.toNativeUtf16(allocator: arena),
      0,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
      nullptr,
      OPEN_EXISTING,
      0,
      0,
    );
    if (handle == INVALID_HANDLE_VALUE) return null;
    try {
      final info = arena<BY_HANDLE_FILE_INFORMATION>();
      if (GetFileInformationByHandle(handle, info) == 0) return null;
      final f = info.ref;
      return (f.dwVolumeSerialNumber, f.nFileIndexHigh, f.nFileIndexLow);
    } finally {
      CloseHandle(handle);
    }
  });

  @override
  void Function() lock(String resource) => using((arena) {
    final name = 'Global\\Arcane.${_digest(resource)}'.toNativeUtf16(
      allocator: arena,
    );
    // Only the creator can consume this auto-reset event's initial signal.
    final handle = CreateEvent(nullptr, FALSE, TRUE, name);
    if (handle == 0 || WaitForSingleObject(handle, 0) != WAIT_OBJECT_0) {
      if (handle != 0) CloseHandle(handle);
      throw StateError('Another launcher is using this resource.');
    }
    return () {
      CloseHandle(handle);
    };
  });

  @override
  Set<int> listeners(int port) => using((arena) {
    final owners = <int>{};
    for (final family in [AF_INET, AF_INET6]) {
      final size = arena<Uint32>();
      Pointer<Uint32> rows = nullptr;
      // TCP_TABLE_OWNER_PID_LISTENER. Tables can grow between calls.
      for (var attempt = 0; ; attempt++) {
        final result = _tcpTable(rows, size, FALSE, family, 3, 0);
        if (result == 0) break;
        if (result != ERROR_INSUFFICIENT_BUFFER || attempt >= 3) {
          throw StateError('Cannot inspect TCP port $port (Windows $result).');
        }
        rows = arena<Uint32>((size.value + 3) ~/ 4);
      }
      // MIB_TCPROW_OWNER_PID and MIB_TCP6ROW_OWNER_PID in DWORDs.
      final v4 = family == AF_INET;
      final stride = v4 ? 6 : 14;
      for (var i = 0; i < rows[0]; i++) {
        final row = 1 + i * stride;
        final network = rows[row + (v4 ? 2 : 5)];
        if ((network & 255) * 256 + ((network >> 8) & 255) == port) {
          owners.add(rows[row + stride - 1]);
        }
      }
    }
    return owners;
  });

  @override
  ServiceProcess? reconnect(ServiceSpec spec) {
    final key = _digest(spec.identity);
    final stamp = _read(key);
    if (stamp == null) return null;
    return _WindowsProcess(
      key,
      stamp,
      PortablePaths.key(spec.executable),
      null,
    );
  }

  @override
  Future<ServiceProcess> launch(ServiceSpec spec) async {
    final key = _digest(spec.identity);
    final host = await Process.start(paths.inside('arcane_service.exe'), [
      key,
      'port.${spec.port}',
      spec.resource.isEmpty ? '' : _digest(PortablePaths.key(spec.resource)),
      spec.kind.name,
      spec.executable,
      ...spec.arguments,
    ], workingDirectory: p.dirname(spec.executable));
    int? exit;
    unawaited(host.exitCode.then((code) => exit = code));
    final clock = Stopwatch()..start();
    while (exit == null && clock.elapsed < const Duration(seconds: 5)) {
      final stamp = _read(key);
      if (stamp != null && stamp.host == host.pid) {
        return _WindowsProcess(
          key,
          stamp,
          PortablePaths.key(spec.executable),
          host,
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    var diagnostics = '';
    Future<void> drain(Stream<List<int>> stream) async {
      final decoder = LogDecoder((lines) {
        for (final line in lines) {
          if (line.trim().isNotEmpty) diagnostics = line;
        }
      });
      await stream.forEach(decoder.add);
      decoder.add([], end: true);
    }

    await Future.wait([drain(host.stdout), drain(host.stderr)])
        .timeout(const Duration(milliseconds: 250), onTimeout: () => []);
    throw StateError(
      '${exit == null ? 'No service identity within 5 seconds' : 'Service exited ($exit)'}. '
      '${diagnostics.isEmpty ? 'Check the log and retry.' : diagnostics}',
    );
  }
}

class _WindowsProcess implements ServiceProcess {
  _WindowsProcess(this.key, this.stamp, this.executable, this.host) {
    if (host == null) {
      _child = OpenProcess(
        PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE,
        FALSE,
        pid,
      );
      _watch = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (_child != 0 &&
            WaitForSingleObject(_child, 0) == WAIT_TIMEOUT &&
            _read(key) == stamp) {
          return;
        }
        _watch?.cancel();
        final code = using((arena) {
          final value = arena<Uint32>();
          return WaitForSingleObject(_child, 0) == WAIT_OBJECT_0 &&
                  GetExitCodeProcess(_child, value) != 0
              ? value.value
              : -1;
        });
        _disconnected.complete(code);
      });
    }
  }
  final String key;
  final _Stamp stamp;
  final String executable;
  final Process? host;
  final _disconnected = Completer<int>();
  int _child = 0;
  Timer? _watch;

  @override
  int get pid => stamp.pid;
  @override
  Future<int> get exitCode => host?.exitCode ?? _disconnected.future;
  @override
  Iterable<Stream<List<int>>> get output => [
    if (host != null) ...[host!.stdout, host!.stderr],
  ];
  @override
  bool get verified => _read(key) == stamp && _matches(stamp, executable);

  bool _event(String suffix, {bool read = false}) => using((arena) {
    final name = '${_name(key)}.$pid.${stamp.created}.$suffix';
    final event = OpenEvent(
      read ? SYNCHRONIZE : EVENT_MODIFY_STATE,
      FALSE,
      name.toNativeUtf16(allocator: arena),
    );
    if (event == 0) return false;
    try {
      return read
          ? WaitForSingleObject(event, 0) == WAIT_OBJECT_0
          : SetEvent(event) != 0;
    } finally {
      CloseHandle(event);
    }
  });

  @override
  bool get previouslyReady => _event('ready', read: true);
  @override
  void markReady() => _event('ready');
  @override
  Future<void> requestStop() async {
    if (!verified || !_event('stop')) {
      throw StateError('Service identity changed. No shutdown was sent.');
    }
  }

  @override
  void dispose() {
    _watch?.cancel();
    if (_child != 0) CloseHandle(_child);
    _child = 0;
  }
}
