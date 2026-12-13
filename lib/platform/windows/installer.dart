import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

/// Hold the file open without write/delete sharing across verification and
/// hand-off. A different executable must not be substituted before UAC.
Future<T> withReadLease<T>(String path, Future<T> Function() use) async {
  if (!Platform.isWindows) return use();
  final handle = using(
    (arena) => CreateFile(
      path.toNativeUtf16(allocator: arena),
      GENERIC_READ,
      FILE_SHARE_READ,
      nullptr,
      OPEN_EXISTING,
      FILE_ATTRIBUTE_NORMAL,
      0,
    ),
  );
  if (handle == INVALID_HANDLE_VALUE) {
    throw StateError('Package is busy. Close other tools and retry.');
  }
  try {
    return await use();
  } finally {
    CloseHandle(handle);
  }
}

int? freeBytes(String root) {
  if (!Platform.isWindows) return null;
  return using((arena) {
    final bytes = arena<Uint64>();
    return GetDiskFreeSpaceEx(
              root.toNativeUtf16(allocator: arena),
              bytes,
              nullptr,
              nullptr,
            ) ==
            0
        ? null
        : bytes.value;
  });
}

final class _TrustFile extends Struct {
  @Uint32()
  external int size;
  external Pointer<Utf16> path;
  external Pointer<Void> handle;
  external Pointer<GUID> subject;
}

final class _TrustData extends Struct {
  @Uint32()
  external int size;
  external Pointer<Void> policy;
  external Pointer<Void> client;
  @Uint32()
  external int ui;
  @Uint32()
  external int revocation;
  @Uint32()
  external int choice;
  external Pointer<_TrustFile> file;
  @Uint32()
  external int action;
  external Pointer<Void> state;
  external Pointer<Utf16> url;
  @Uint32()
  external int flags;
  @Uint32()
  external int context;
  external Pointer<Void> settings;
}

Future<void> verifySignature(String file) => Isolate.run(() {
  if (!Platform.isWindows) throw UnsupportedError('Windows required');
  final verify = DynamicLibrary.open('wintrust.dll')
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<GUID>, Pointer<_TrustData>),
        int Function(int, Pointer<GUID>, Pointer<_TrustData>)
      >('WinVerifyTrust');
  using((arena) {
    final action = GUIDFromString(
      '{00AAC56B-CD44-11D0-8CC2-00C04FC295EE}',
      allocator: arena,
    );
    final target = arena<_TrustFile>();
    target.ref
      ..size = sizeOf<_TrustFile>()
      ..path = file.toNativeUtf16(allocator: arena);
    final data = arena<_TrustData>();
    data.ref
      ..size = sizeOf<_TrustData>()
      ..ui =
          2 // WTD_UI_NONE
      ..choice =
          1 // WTD_CHOICE_FILE
      ..file = target;
    final result = verify(-1, action, data);
    if (result != 0) {
      throw StateError(
        'Authenticode verification failed for ${p.basename(file)} ($result).',
      );
    }
  });
});

/// Elevation applies only to the hash-pinned, Authenticode-checked bootstrapper.
/// Leave the installer interactive so the user can review components or cancel.
Future<int> installBuildTools(String installer) => Isolate.run(
  () => using((arena) {
    final request = arena<SHELLEXECUTEINFO>();
    request.ref
      ..cbSize = sizeOf<SHELLEXECUTEINFO>()
      ..fMask =
          0x40 |
          0x100 // SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC
      ..lpVerb = 'runas'.toNativeUtf16(allocator: arena)
      ..lpFile = installer.toNativeUtf16(allocator: arena)
      ..lpDirectory = p.dirname(installer).toNativeUtf16(allocator: arena)
      ..lpParameters = '--wait --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended'
          .toNativeUtf16(allocator: arena)
      ..nShow = SW_SHOWNORMAL;
    if (ShellExecuteEx(request) == 0) return GetLastError();
    final process = request.ref.hProcess;
    if (process == 0) {
      throw StateError('Could not track the Visual Studio installer.');
    }
    try {
      final result = arena<Uint32>();
      if (WaitForSingleObject(process, INFINITE) != WAIT_OBJECT_0 ||
          GetExitCodeProcess(process, result) == 0) {
        throw StateError('Cannot confirm installer exit. Recheck the system.');
      }
      return result.value;
    } finally {
      CloseHandle(process);
    }
  }),
);
