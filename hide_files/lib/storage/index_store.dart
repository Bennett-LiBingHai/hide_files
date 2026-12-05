import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../core/bytes.dart';
import '../core/errors.dart';
import '../crypto/index_codec.dart';
import '../domain/models.dart';
import 'file_utils.dart';
import 'vault_paths.dart';

class IndexLoadResult {
  const IndexLoadResult({
    required this.index,
    required this.recoveredFromBackup,
  });

  final VaultIndex index;
  final bool recoveredFromBackup;
}

/// Persists the encrypted index with a transient backup for crash recovery.
class IndexStore {
  IndexStore(this.paths);

  final VaultPaths paths;

  Future<IndexLoadResult?> load({
    required Uint8List masterKey,
    required String vaultId,
  }) async {
    final main = File(paths.indexPath);
    final backup = File(paths.indexBackupPath);

    if (await main.exists()) {
      try {
        final index = await _loadFile(main, masterKey, vaultId);
        return IndexLoadResult(index: index, recoveredFromBackup: false);
      } on VaultException {
        if (!await backup.exists()) rethrow;
      }
    }

    if (await backup.exists()) {
      final index = await _loadFile(backup, masterKey, vaultId);
      // Promote the backup; a failure here leaves the backup in place for the
      // next startup attempt.
      await renameWithRetry(backup.path, main.path);
      return IndexLoadResult(index: index, recoveredFromBackup: true);
    }
    return null;
  }

  Future<void> save({
    required VaultIndex index,
    required Uint8List masterKey,
    required String vaultId,
  }) async {
    final plaintext = utf8Bytes(jsonEncode(index.toJson()));
    final encrypted = await encryptIndex(
      masterKey: masterKey,
      vaultId: vaultId,
      plaintext: plaintext,
    );

    await Directory(paths.stagingDir).create(recursive: true);
    final temp = File(p.join(paths.stagingDir, 'index.tmp'));
    await writeBytesFlushed(temp, encrypted);

    final main = File(paths.indexPath);
    final backup = File(paths.indexBackupPath);

    if (await main.exists()) {
      // Move the previous index out of the way first: if the process dies
      // after this point, load() recovers from the backup.
      await deleteFileQuietly(backup.path);
      await renameWithRetry(main.path, backup.path);
    }
    await renameWithRetry(temp.path, main.path);

    await deleteFileQuietly(backup.path);
  }

  Future<VaultIndex> _loadFile(
    File file,
    Uint8List masterKey,
    String vaultId,
  ) async {
    final bytes = await file.readAsBytes();
    final clear = await decryptIndex(
      masterKey: masterKey,
      vaultId: vaultId,
      data: bytes,
    );
    try {
      return VaultIndex.decodeJson(utf8String(clear));
    } on FormatException catch (e) {
      throw corruptVaultException('保险库索引编码无效', e);
    }
  }
}
