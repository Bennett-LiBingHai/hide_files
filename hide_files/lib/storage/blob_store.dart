import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../crypto/blob_cipher.dart';
import 'file_utils.dart';
import 'vault_paths.dart';
import 'windows_native.dart';

/// Owns the encrypted blob files under `vault/blobs`.
class BlobStore {
  BlobStore(this.paths);

  final VaultPaths paths;

  /// Encrypts [source] into `blobs/<fileId>`, staged and renamed into place.
  Future<void> storeEncryptedFile({
    required File source,
    required String fileId,
    required int size,
    required Uint8List masterKey,
    required String vaultId,
    BlobFormat format = const BlobFormat(),
    void Function(int processedBytes)? onProgress,
  }) async {
    await Directory(paths.stagingDir).create(recursive: true);
    final staged = File(p.join(paths.stagingDir, '$fileId.blob.tmp'));
    try {
      await encryptFileToBlob(
        source: source,
        target: staged,
        size: size,
        masterKey: masterKey,
        vaultId: vaultId,
        fileId: fileId,
        format: format,
        onProgress: onProgress,
      );
      await Directory(paths.blobsDir).create(recursive: true);
      final target = File(paths.blobPath(fileId));
      await renameWithRetry(staged.path, target.path);
      applyHiddenSystemAttributes(target.path);
    } on Object {
      await deleteFileQuietly(staged.path);
      rethrow;
    }
  }

  Future<void> decryptToFile({
    required String fileId,
    required File target,
    required int size,
    required Uint8List masterKey,
    required String vaultId,
    BlobFormat format = const BlobFormat(),
    void Function(int processedBytes)? onProgress,
  }) {
    return decryptBlobToFile(
      blob: File(paths.blobPath(fileId)),
      target: target,
      size: size,
      masterKey: masterKey,
      vaultId: vaultId,
      fileId: fileId,
      format: format,
      onProgress: onProgress,
    );
  }

  Future<void> deleteBlob(String fileId) =>
      deleteFileQuietly(paths.blobPath(fileId));

  /// Deletes blob files that no longer appear in the index.
  Future<int> sweepOrphans(Set<String> keepIds) async {
    final dir = Directory(paths.blobsDir);
    if (!await dir.exists()) return 0;
    var removed = 0;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      if (!keepIds.contains(p.basename(entity.path))) {
        await deleteFileQuietly(entity.path);
        removed++;
      }
    }
    return removed;
  }

  /// Clears leftover temporary files from interrupted imports/exports.
  Future<void> clearStaging() async {
    final dir = Directory(paths.stagingDir);
    if (!await dir.exists()) return;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) {
        await deleteFileQuietly(entity.path);
      } else if (entity is Directory) {
        await deleteDirectoryQuietly(entity.path);
      }
    }
  }
}
