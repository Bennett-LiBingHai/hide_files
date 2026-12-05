import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

const int _invalidFileAttributes = 0xFFFFFFFF;

final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');

typedef _CreateMutexWNative = IntPtr Function(
  Pointer<Void>,
  Int32,
  Pointer<Utf16>,
);
typedef _CreateMutexWDart = int Function(Pointer<Void>, int, Pointer<Utf16>);
typedef _CloseHandleNative = Int32 Function(IntPtr);
typedef _CloseHandleDart = int Function(int);
typedef _GetLastErrorNative = Uint32 Function();
typedef _GetLastErrorDart = int Function();

final _CreateMutexWDart _createMutexW = _kernel32
    .lookupFunction<_CreateMutexWNative, _CreateMutexWDart>('CreateMutexW');
final _CloseHandleDart _closeHandle = _kernel32
    .lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');
final _GetLastErrorDart _getLastError = _kernel32
    .lookupFunction<_GetLastErrorNative, _GetLastErrorDart>('GetLastError');

int? _singleInstanceMutex;

/// Applies `FILE_ATTRIBUTE_HIDDEN | FILE_ATTRIBUTE_SYSTEM` to [path].
///
/// This is cosmetic hardening only; encryption is the real protection.
/// Returns false when the attributes could not be applied.
bool applyHiddenSystemAttributes(String path) {
  if (!Platform.isWindows) return false;
  final pcwstr = path.toPcwstr();
  try {
    final current = GetFileAttributes(pcwstr);
    final existing = current.value == _invalidFileAttributes
        ? 0
        : current.value;
    final result = SetFileAttributes(
      pcwstr,
      FILE_FLAGS_AND_ATTRIBUTES(
        existing | FILE_ATTRIBUTE_HIDDEN | FILE_ATTRIBUTE_SYSTEM,
      ),
    );
    return result.value;
  } on Object {
    return false;
  } finally {
    free(pcwstr);
  }
}

/// Opens [path] with its default application via ShellExecuteW.
///
/// Returns false when Windows reports no association or launch failure.
bool openWithDefaultApplication(String path) {
  if (!Platform.isWindows) return false;
  final pcwstr = path.toPcwstr();
  try {
    final result = ShellExecute(null, null, pcwstr, null, null, SW_SHOWNORMAL);
    return result.address > 32;
  } on Object {
    return false;
  } finally {
    free(pcwstr);
  }
}

/// Whether [path] is a symbolic link, junction or other reparse point.
bool isReparsePoint(String path) {
  if (!Platform.isWindows) return false;
  final pcwstr = path.toPcwstr();
  try {
    final attributes = GetFileAttributes(pcwstr).value;
    if (attributes == _invalidFileAttributes) return false;
    return attributes & FILE_ATTRIBUTE_REPARSE_POINT != 0;
  } on Object {
    return false;
  } finally {
    free(pcwstr);
  }
}

/// Acquires the process-wide single-instance mutex.
///
/// Returns true when this process owns the vault, or when the mutex API is
/// unavailable (fail open so the app remains usable).
bool acquireSingleInstance() {
  if (!Platform.isWindows) return true;
  if (_singleInstanceMutex != null) return true;

  const name = 'Local\\HideFiles.SingleInstance.v1';
  final namePtr = name.toNativeUtf16();
  try {
    final handle = _createMutexW(nullptr, 0, namePtr);
    if (handle == 0) return true;
    if (_getLastError() == ERROR_ALREADY_EXISTS) {
      _closeHandle(handle);
      return false;
    }
    _singleInstanceMutex = handle;
    return true;
  } finally {
    free(namePtr);
  }
}
