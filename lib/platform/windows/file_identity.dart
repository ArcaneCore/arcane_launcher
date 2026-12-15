import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

Object? windowsFileId(String path, {bool requireWritable = false}) =>
    using((arena) {
      final handle = CreateFile(
        path.toNativeUtf16(allocator: arena),
        requireWritable ? GENERIC_READ | GENERIC_WRITE | DELETE : 0,
        requireWritable
            ? 0
            : FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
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

void publishNewConfig(String temp, String path) => using((arena) {
  if (MoveFile(
        temp.toNativeUtf16(allocator: arena),
        path.toNativeUtf16(allocator: arena),
      ) ==
      0) {
    throw StateError(
      'Cannot create configuration. Check for a new file or lock.',
    );
  }
});
