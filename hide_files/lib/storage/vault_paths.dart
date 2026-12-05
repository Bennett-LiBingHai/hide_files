import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/errors.dart';

/// Filesystem layout of the vault.
///
/// ```
/// <baseDir>/vault/vault.meta
/// <baseDir>/vault/index.bin
/// <baseDir>/vault/index.bin.bak      (transient)
/// <baseDir>/vault/blobs/<32 hex>
/// <baseDir>/vault/staging/           (transient)
/// <baseDir>/vault.setup/             (setup staging, deleted after commit)
/// ```
class VaultPaths {
  VaultPaths._(this.baseDir, this.vaultDir);

  factory VaultPaths.atBase(String baseDir) {
    final normalized = p.normalize(baseDir);
    return VaultPaths._(normalized, p.join(normalized, 'vault'));
  }

  factory VaultPaths.atVaultDir(String vaultDir) {
    final normalized = p.normalize(vaultDir);
    return VaultPaths._(p.dirname(normalized), normalized);
  }

  /// Resolves `%LOCALAPPDATA%\HideFiles`.
  ///
  /// Local AppData is used instead of Roaming so the vault is not synced by
  /// OneDrive Known Folder Move and stays user/machine specific.
  static VaultPaths defaultWindows() {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.trim().isEmpty) {
      throw ioException('无法定位 %LOCALAPPDATA% 目录，应用无法启动');
    }
    return VaultPaths.atBase(p.join(local, 'HideFiles'));
  }

  final String baseDir;
  final String vaultDir;

  String get setupDir => p.join(baseDir, 'vault.setup');
  String get metaPath => p.join(vaultDir, 'vault.meta');
  String get indexPath => p.join(vaultDir, 'index.bin');
  String get indexBackupPath => p.join(vaultDir, 'index.bin.bak');
  String get blobsDir => p.join(vaultDir, 'blobs');
  String get stagingDir => p.join(vaultDir, 'staging');

  String blobPath(String fileId) => p.join(blobsDir, fileId);

  /// Directories that should carry hidden/system attributes.
  List<String> get protectedDirectories => [
    baseDir,
    vaultDir,
    blobsDir,
    stagingDir,
  ];

  Future<bool> vaultExists() => File(metaPath).exists();

  Future<void> ensureLayout() async {
    await Directory(blobsDir).create(recursive: true);
    await Directory(stagingDir).create(recursive: true);
  }

  /// Removes an abandoned `vault.setup` directory from a previously failed setup.
  Future<void> removeAbandonedSetup() async {
    final dir = Directory(setupDir);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }
}
