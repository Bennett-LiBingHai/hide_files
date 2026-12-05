/// Error categories surfaced to the UI.
enum VaultError {
  wrongPassword,
  corrupt,
  notFound,
  conflict,
  invalidName,
  invalidState,
  io,
  unsupported,
}

/// A user-presentable vault error. Messages are safe to show directly.
class VaultException implements Exception {
  const VaultException(this.error, this.message, [this.cause]);

  final VaultError error;
  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

VaultException wrongPasswordException() =>
    const VaultException(VaultError.wrongPassword, '密码错误');

VaultException corruptVaultException([
  String message = '保险库数据已损坏或被篡改',
  Object? cause,
]) => VaultException(VaultError.corrupt, message, cause);

VaultException notFoundException(String message) =>
    VaultException(VaultError.notFound, message);

VaultException conflictException(String message) =>
    VaultException(VaultError.conflict, message);

VaultException invalidNameException(String message) =>
    VaultException(VaultError.invalidName, message);

VaultException invalidStateException(String message) =>
    VaultException(VaultError.invalidState, message);

VaultException ioException(String message, [Object? cause]) =>
    VaultException(VaultError.io, message, cause);
