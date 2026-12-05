import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show Hmac, SecretKeyData;
import 'package:path/path.dart' as p;

import '../core/bytes.dart';
import '../core/constants.dart';
import '../core/errors.dart';
import '../crypto/blob_cipher.dart';
import '../crypto/kdf.dart';
import '../crypto/key_wrap.dart';
import '../domain/index_ops.dart';
import '../domain/models.dart';
import '../domain/names.dart';
import '../storage/blob_store.dart';
import '../storage/file_utils.dart';
import '../storage/index_store.dart';
import '../storage/meta_store.dart';
import '../storage/temp_manager.dart';
import '../storage/vault_paths.dart';
import '../storage/windows_native.dart';

class ImportOutcome {
  const ImportOutcome({
    required this.imported,
    required this.failures,
    required this.deleteFailures,
    this.importedFolders = 0,
  });

  final List<FileRecord> imported;
  final List<String> failures;
  final List<String> deleteFailures;
  final int importedFolders;
}

/// The vault brain: owns the master key and every mutation.
///
/// The UI never receives key material. All mutating calls are serialized so a
/// batch import cannot interleave with a rename or delete.
class VaultService {
  VaultService({required VaultPaths paths, this.kdfFactory}) {
    _adoptBase(paths);
  }

  /// Overridable Argon2id parameters, used by tests to keep unlock fast.
  final KdfParams Function()? kdfFactory;

  late VaultPaths _paths;
  late MetaStore _metaStore;
  late IndexStore _indexStore;
  late BlobStore _blobStore;

  VaultPaths get paths => _paths;
  MetaStore get metaStore => _metaStore;
  IndexStore get indexStore => _indexStore;
  BlobStore get blobStore => _blobStore;

  VaultMeta? _meta;
  VaultIndex? _index;
  Uint8List? _masterKey;
  TempManager? _tempManager;
  String? _externalAccessToken;

  Future<void> _queue = Future<void>.value();

  void _adoptBase(VaultPaths target) {
    _paths = target;
    _metaStore = MetaStore(target);
    _indexStore = IndexStore(target);
    _blobStore = BlobStore(target);
  }

  VaultMeta? get meta => _meta;
  bool get isUnlocked => _masterKey != null && _index != null;
  bool get vaultExists => File(paths.metaPath).existsSync();

  bool get externalAccessEnabled => _meta?.externalAccessEnabled ?? false;
  int get externalAccessEpoch => _meta?.externalAccessEpoch ?? 0;

  /// API key derived from the master key; only available while unlocked.
  String? get externalAccessToken => _externalAccessToken;

  VaultIndex get index {
    final value = _index;
    if (value == null) throw invalidStateException('保险库尚未解锁');
    return value;
  }

  VaultMeta get metaOrThrow {
    final value = _meta;
    if (value == null) throw invalidStateException('保险库尚未初始化');
    return value;
  }

  VaultPaths get vaultPaths => paths;

  /// Loads the meta file (if any) and cleans up leftover temporary state.
  Future<void> initialize() async {
    await TempManager.cleanupStaleSessions();
    await paths.removeAbandonedSetup();
    _applyProtectedAttributes();
    if (await metaStore.exists()) {
      _meta = await metaStore.load();
    } else {
      _meta = null;
    }
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Uint8List _requireMasterKey() {
    final key = _masterKey;
    if (key == null) throw invalidStateException('保险库尚未解锁');
    return key;
  }

  TempManager _requireTempManager() {
    final temp = _tempManager;
    if (temp == null) throw invalidStateException('保险库尚未解锁');
    return temp;
  }

  Future<void> createVault({
    required String password,
    int autoLockMinutes = VaultConstants.defaultAutoLockMinutes,
    String? baseDir,
  }) {
    return _serialized(() async {
      _validatePassword(password);
      final target = baseDir == null
          ? _paths
          : VaultPaths.atBase(p.normalize(baseDir));

      if (!p.equals(target.baseDir, _paths.baseDir) &&
          p.isWithin(_paths.baseDir, target.baseDir)) {
        throw invalidStateException('不能把保险库创建在当前数据目录内部');
      }
      if (await File(target.metaPath).exists()) {
        throw invalidStateException('保险库已存在');
      }
      if (await Directory(target.vaultDir).exists()) {
        throw invalidStateException('目标位置已存在 vault 目录，请先清空：${target.vaultDir}');
      }
      await target.removeAbandonedSetup();
      await Directory(target.baseDir).create(recursive: true);

      final setupPaths = VaultPaths.atVaultDir(target.setupDir);
      await setupPaths.ensureLayout();

      final kdf = kdfFactory?.call() ?? KdfParams.random();
      final kek = await deriveKey(password, kdf);
      final masterKey = randomBytes(VaultConstants.masterKeyLength);
      final vaultId = randomHexId();
      final wrapped = await wrapMasterKey(
        kek: kek,
        masterKey: masterKey,
        vaultId: vaultId,
      );
      wipeBytes(kek);

      final index = VaultIndex.empty();
      final meta = VaultMeta(
        vaultId: vaultId,
        kdf: kdf,
        wrappedKey: wrapped,
        autoLockMinutes: autoLockMinutes,
      );

      try {
        await IndexStore(setupPaths)
            .save(index: index, masterKey: masterKey, vaultId: vaultId);
        await MetaStore(setupPaths).save(meta);
        await Directory(target.setupDir).rename(target.vaultDir);
      } on Object {
        await deleteDirectoryQuietly(target.setupDir);
        wipeBytes(masterKey);
        rethrow;
      }

      _adoptBase(target);
      _meta = meta;
      _index = index;
      _masterKey = masterKey;
      await _refreshExternalAccessToken();
      _tempManager = await TempManager.create();
      _applyProtectedAttributes();
    });
  }

  /// Copies the encrypted vault into `newBaseDir/vault` and verifies that the
  /// copy is complete and decryptable with the current master key.
  ///
  /// The in-memory vault is not switched; call [switchToBase] afterwards.
  Future<void> copyVaultTo(
    String newBaseDir, {
    void Function(int processedBytes, int totalBytes)? onProgress,
  }) {
    return _serialized(() async {
      if (!isUnlocked) {
        throw invalidStateException('请先解锁保险库');
      }
      final source = _paths;
      final target = VaultPaths.atBase(p.normalize(newBaseDir));
      if (p.equals(target.baseDir, source.baseDir)) {
        throw invalidStateException('目标位置与当前位置相同');
      }
      if (p.isWithin(source.baseDir, target.baseDir)) {
        throw invalidStateException('不能移动到当前数据目录内部');
      }
      if (await Directory(target.vaultDir).exists()) {
        throw conflictException('目标位置已存在 vault 目录，请换一个文件夹');
      }
      if (!await Directory(source.vaultDir).exists()) {
        throw notFoundException('当前保险库目录不存在');
      }

      await Directory(target.baseDir).create(recursive: true);
      await Directory(target.blobsDir).create(recursive: true);
      await Directory(target.stagingDir).create(recursive: true);

      final files = <File>[];
      for (final path in [
        source.metaPath,
        source.indexPath,
        source.indexBackupPath,
      ]) {
        final file = File(path);
        if (await file.exists()) files.add(file);
      }
      final blobsDir = Directory(source.blobsDir);
      if (await blobsDir.exists()) {
        await for (final entity in blobsDir.list(followLinks: false)) {
          if (entity is File) files.add(entity);
        }
      }

      final sizes = <File, int>{};
      var total = 0;
      for (final file in files) {
        final length = await file.length();
        sizes[file] = length;
        total += length;
      }

      var done = 0;
      for (final file in files) {
        final relative = p.relative(file.path, from: source.vaultDir);
        final destination = File(p.join(target.vaultDir, relative));
        await destination.parent.create(recursive: true);
        await file.copy(destination.path);
        final copiedLength = await destination.length();
        if (copiedLength != sizes[file]) {
          throw ioException('复制校验失败：${p.basename(file.path)}');
        }
        if (p.isWithin(source.blobsDir, file.path)) {
          applyHiddenSystemAttributes(destination.path);
        }
        done += sizes[file]!;
        onProgress?.call(done, total);
      }

      for (final dir in [
        target.baseDir,
        target.vaultDir,
        target.blobsDir,
        target.stagingDir,
      ]) {
        applyHiddenSystemAttributes(dir);
      }

      final copiedMeta = await MetaStore(target).load();
      if (copiedMeta.vaultId != metaOrThrow.vaultId) {
        throw corruptVaultException('复制后的元数据不匹配');
      }
      final result = await IndexStore(target)
          .load(masterKey: _requireMasterKey(), vaultId: copiedMeta.vaultId);
      if (result == null) {
        throw corruptVaultException('复制后的索引文件缺失');
      }
    });
  }

  /// Switches the active vault directory after the pointer file was updated.
  void switchToBase(String newBaseDir) {
    if (!isUnlocked) {
      throw invalidStateException('请先解锁保险库');
    }
    _adoptBase(VaultPaths.atBase(p.normalize(newBaseDir)));
    _applyProtectedAttributes();
  }

  /// Deletes the `vault` directory at [baseDir] (never the active one).
  Future<void> removeVaultAt(String baseDir) async {
    final target = VaultPaths.atBase(p.normalize(baseDir));
    if (p.equals(target.vaultDir, _paths.vaultDir)) {
      throw invalidStateException('不能删除正在使用的保险库');
    }
    await deleteDirectoryQuietly(target.vaultDir);
    await deleteDirectoryQuietly(target.setupDir);
  }

  Future<void> unlock(String password) {
    return _serialized(() async {
      final meta = _meta ?? await metaStore.load();
      final kek = await deriveKey(password, meta.kdf);
      final Uint8List masterKey;
      try {
        masterKey = await unwrapMasterKey(
          kek: kek,
          wrapped: meta.wrappedKey,
          vaultId: meta.vaultId,
        );
      } finally {
        wipeBytes(kek);
      }

      try {
        final result = await indexStore.load(
          masterKey: masterKey,
          vaultId: meta.vaultId,
        );
        if (result == null) {
          throw corruptVaultException('保险库索引文件缺失');
        }
        _meta = meta;
        _masterKey = masterKey;
        _index = result.index;
        await _refreshExternalAccessToken();
        _tempManager = await TempManager.create();
        await _postUnlockMaintenance();
      } on Object {
        wipeBytes(masterKey);
        _masterKey = null;
        _index = null;
        rethrow;
      }
    });
  }

  Future<void> lock() {
    return _serialized(() async {
      await _tempManager?.deleteAll();
      _tempManager = null;
      _index = null;
      _externalAccessToken = null;
      final key = _masterKey;
      _masterKey = null;
      wipeBytes(key);
    });
  }

  Future<void> _refreshExternalAccessToken() async {
    final meta = _meta;
    final key = _masterKey;
    if (meta == null || key == null) {
      _externalAccessToken = null;
      return;
    }
    final mac = await Hmac.sha256().calculateMac(
      utf8Bytes(
        'hidefiles-external-access-v1|${meta.vaultId}|'
        '${meta.externalAccessEpoch}',
      ),
      secretKey: SecretKeyData(key),
    );
    _externalAccessToken = toHex(mac.bytes);
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) {
    return _serialized(() async {
      final meta = metaOrThrow;
      final masterKey = _requireMasterKey();
      _validatePassword(newPassword);

      final kek = await deriveKey(currentPassword, meta.kdf);
      final Uint8List verified;
      try {
        verified = await unwrapMasterKey(
          kek: kek,
          wrapped: meta.wrappedKey,
          vaultId: meta.vaultId,
        );
      } finally {
        wipeBytes(kek);
      }
      final matches = constantTimeEquals(verified, masterKey);
      wipeBytes(verified);
      if (!matches) throw wrongPasswordException();

      final newKdf = kdfFactory?.call() ?? KdfParams.random();
      final newKek = await deriveKey(newPassword, newKdf);
      try {
        final wrapped = await wrapMasterKey(
          kek: newKek,
          masterKey: masterKey,
          vaultId: meta.vaultId,
        );
        final updated = meta.copyWith(kdf: newKdf, wrappedKey: wrapped);
        await metaStore.save(updated);
        _meta = updated;
      } finally {
        wipeBytes(newKek);
      }
    });
  }

  Future<void> setAutoLockMinutes(int minutes) {
    return _serialized(() async {
      if (minutes < 0 || minutes > 24 * 60) {
        throw invalidStateException('自动锁定时间无效');
      }
      final meta = metaOrThrow;
      final updated = meta.copyWith(autoLockMinutes: minutes);
      await metaStore.save(updated);
      _meta = updated;
    });
  }

  /// Persists the theme preference: `system`, `light` or `dark`.
  Future<void> setThemeMode(String mode) {
    return _serialized(() async {
      if (mode != 'system' && mode != 'light' && mode != 'dark') {
        throw invalidStateException('主题设置无效');
      }
      final meta = metaOrThrow;
      final updated = meta.copyWith(themeMode: mode);
      await metaStore.save(updated);
      _meta = updated;
    });
  }

  /// Toggles the read-only localhost HTTP API.
  Future<void> setExternalAccessEnabled(bool enabled) {
    return _serialized(() async {
      final meta = metaOrThrow;
      final updated = meta.copyWith(externalAccessEnabled: enabled);
      await metaStore.save(updated);
      _meta = updated;
    });
  }

  /// Rotates the derived API key. Requires an unlocked vault.
  Future<void> regenerateExternalAccessKey() {
    return _serialized(() async {
      if (!isUnlocked) {
        throw invalidStateException('请先解锁保险库');
      }
      final meta = metaOrThrow;
      final updated = meta.copyWith(
        externalAccessEpoch: meta.externalAccessEpoch + 1,
      );
      await metaStore.save(updated);
      _meta = updated;
      await _refreshExternalAccessToken();
    });
  }

  /// Streams the plaintext range `[start, end)` for HTTP Range requests.
  Stream<Uint8List> streamFileRange(String fileId, int start, int end) {
    final record = index.fileById(fileId);
    final key = _requireMasterKey();
    final meta = metaOrThrow;
    return decryptBlobRange(
      blob: File(paths.blobPath(fileId)),
      size: record.size,
      masterKey: key,
      vaultId: meta.vaultId,
      fileId: fileId,
      start: start,
      end: end,
      format: index.blobFormat,
    );
  }

  /// Imports files and/or whole directories, preserving folder structure.
  Future<ImportOutcome> importEntries({
    required List<String> sourcePaths,
    required String parentId,
    bool deleteSource = false,
    void Function(int processedBytes, int totalBytes)? onProgress,
  }) {
    return _serialized(() async {
      final index = this.index;
      final meta = metaOrThrow;
      final masterKey = _requireMasterKey();
      index.folderById(parentId);

      final plan = await _buildImportPlan(sourcePaths);
      final failures = <String>[...plan.failures];
      final deleteFailures = <String>[];
      final imported = <FileRecord>[];
      final createdBlobIds = <String>[];
      final sourcesToDelete = <String>[];
      final folderIdsBySource = <String, String>{'': parentId};
      final previousFolders = List<FolderRecord>.of(index.folders);
      final previousFiles = List<FileRecord>.of(index.files);
      final now = DateTime.now().toUtc();
      var importedFolders = 0;

      for (final folder in plan.folders) {
        final virtualParentId = folderIdsBySource[folder.parentSourcePath];
        if (virtualParentId == null) {
          failures.add('${folder.name}：父文件夹未导入');
          continue;
        }
        final unique = uniqueSiblingName(
          sanitizeEntryName(folder.name),
          index.siblingNamesLower(virtualParentId),
        );
        final record = FolderRecord(
          id: randomHexId(),
          parentId: virtualParentId,
          name: unique,
          createdAt: now,
          updatedAt: now,
        );
        index.folders.add(record);
        folderIdsBySource[folder.sourcePath] = record.id;
        importedFolders++;
      }

      var processedBytes = 0;
      for (final planned in plan.files) {
        final virtualParentId = folderIdsBySource[planned.parentSourcePath];
        if (virtualParentId == null) {
          failures.add('${planned.name}：父文件夹未导入');
          continue;
        }
        try {
          final fileId = _newFileId(index);
          var fileProcessed = 0;
          await blobStore.storeEncryptedFile(
            source: File(planned.path),
            fileId: fileId,
            size: planned.size,
            masterKey: masterKey,
            vaultId: meta.vaultId,
            format: index.blobFormat,
            onProgress: (processed) {
              processedBytes += processed - fileProcessed;
              fileProcessed = processed;
              if (plan.totalBytes > 0) {
                onProgress?.call(processedBytes, plan.totalBytes);
              }
            },
          );
          createdBlobIds.add(fileId);

          final unique = uniqueSiblingName(
            sanitizeEntryName(planned.name),
            index.siblingNamesLower(virtualParentId),
          );
          final record = FileRecord(
            id: fileId,
            parentId: virtualParentId,
            name: unique,
            size: planned.size,
            paddedSize: index.blobFormat.paddedSizeFor(planned.size),
            createdAt: now,
            importedAt: now,
            modifiedAt: planned.modified,
          );
          index.files.add(record);
          imported.add(record);
          sourcesToDelete.add(planned.path);
        } on Object catch (e) {
          failures.add('${planned.name}：${_describeError(e)}');
        }
      }

      if (importedFolders > 0 || imported.isNotEmpty) {
        try {
          await _saveIndex();
        } on Object {
          index.folders
            ..clear()
            ..addAll(previousFolders);
          index.files
            ..clear()
            ..addAll(previousFiles);
          for (final id in createdBlobIds) {
            await blobStore.deleteBlob(id);
          }
          rethrow;
        }
      } else if (createdBlobIds.isNotEmpty) {
        for (final id in createdBlobIds) {
          await blobStore.deleteBlob(id);
        }
      }

      if (deleteSource) {
        for (final path in sourcesToDelete) {
          try {
            await File(path).delete();
          } on FileSystemException catch (e) {
            deleteFailures.add('${p.basename(path)}：${_describeError(e)}');
          }
        }
        // Remove now-empty source directories, deepest first.
        final directories =
            plan.folders.map((folder) => folder.sourcePath).toList()
              ..sort((a, b) => b.length.compareTo(a.length));
        for (final directoryPath in directories) {
          try {
            final directory = Directory(directoryPath);
            if (await directory.exists()) {
              await directory.delete();
            }
          } on FileSystemException {
            // Not empty (failed or skipped entries) or in use.
          }
        }
      }

      return ImportOutcome(
        imported: imported,
        failures: failures,
        deleteFailures: deleteFailures,
        importedFolders: importedFolders,
      );
    });
  }

  /// Backwards-compatible alias used by the UI and existing tests.
  Future<ImportOutcome> importFiles({
    required List<String> sourcePaths,
    required String parentId,
    bool deleteSource = false,
    void Function(int processedBytes, int totalBytes)? onProgress,
  }) => importEntries(
    sourcePaths: sourcePaths,
    parentId: parentId,
    deleteSource: deleteSource,
    onProgress: onProgress,
  );

  Future<_ImportPlan> _buildImportPlan(List<String> sourcePaths) async {
    final plan = _ImportPlan();
    for (final rawPath in sourcePaths) {
      final trimmed = rawPath.trim();
      if (trimmed.isEmpty) {
        plan.failures.add('无法读取所选位置，请先在资源管理器中复制到本机磁盘');
        continue;
      }
      if (trimmed.contains('::{')) {
        plan.failures.add('不支持手机/便携设备中的文件夹，请先复制到本机磁盘');
        continue;
      }
      final sourcePath = p.normalize(trimmed);
      if (!p.isAbsolute(sourcePath)) {
        plan.failures.add('不支持该位置（可能是手机/便携设备），请先复制到本机磁盘');
        continue;
      }
      try {
        if (p.equals(sourcePath, paths.vaultDir) ||
            p.isWithin(paths.vaultDir, sourcePath)) {
          throw invalidStateException('不能导入保险库内部的文件');
        }
        if (isReparsePoint(sourcePath)) {
          plan.failures.add('${p.basename(sourcePath)}：跳过符号链接/联接点');
          continue;
        }
        final type = await FileSystemEntity.type(
          sourcePath,
          followLinks: false,
        );
        if (type == FileSystemEntityType.file) {
          final stat = await File(sourcePath).stat();
          plan.files.add(
            _PlannedFile(
              parentSourcePath: '',
              path: sourcePath,
              name: p.basename(sourcePath),
              size: stat.size,
              modified: stat.modified.toUtc(),
            ),
          );
          plan.totalBytes += stat.size;
        } else if (type == FileSystemEntityType.directory) {
          if (p.basename(sourcePath).isEmpty) {
            throw invalidStateException('请选择具体的文件夹，而不是驱动器根目录');
          }
          await _planDirectory(
            plan,
            Directory(sourcePath),
            '',
            p.basename(sourcePath),
            0,
          );
        } else if (type == FileSystemEntityType.link) {
          plan.failures.add('${p.basename(sourcePath)}：跳过符号链接/联接点');
        } else if (type == FileSystemEntityType.notFound) {
          plan.failures.add('路径不存在或无法访问，请先在资源管理器中复制到本机磁盘');
        } else {
          plan.failures.add('${p.basename(sourcePath)}：不是普通文件或文件夹');
        }
      } on VaultException catch (e) {
        plan.failures.add(e.message);
      } on Object catch (e) {
        plan.failures.add('${p.basename(sourcePath)}：${_describeError(e)}');
      }
    }
    return plan;
  }

  Future<void> _planDirectory(
    _ImportPlan plan,
    Directory directory,
    String parentSourcePath,
    String name,
    int depth,
  ) async {
    final sourcePath = p.normalize(directory.path);
    if (depth > 64) {
      plan.failures.add('$name：目录层级过深，已跳过');
      return;
    }
    plan.folders.add(
      _PlannedFolder(
        sourcePath: sourcePath,
        parentSourcePath: parentSourcePath,
        name: name,
      ),
    );

    final List<FileSystemEntity> entries;
    try {
      entries = await directory.list(followLinks: false).toList();
    } on Object catch (e) {
      plan.failures.add('$name：${_describeError(e)}');
      return;
    }

    for (final entity in entries) {
      final entityPath = p.normalize(entity.path);
      // Never pull vault internals into the import.
      if (p.equals(entityPath, paths.vaultDir) ||
          p.isWithin(paths.vaultDir, entityPath)) {
        continue;
      }
      final entityName = p.basename(entityPath);
      if (isReparsePoint(entityPath)) {
        plan.failures.add('$entityName：跳过符号链接/联接点');
        continue;
      }
      try {
        final type = await FileSystemEntity.type(
          entityPath,
          followLinks: false,
        );
        if (type == FileSystemEntityType.directory) {
          await _planDirectory(
            plan,
            Directory(entityPath),
            sourcePath,
            entityName,
            depth + 1,
          );
        } else if (type == FileSystemEntityType.file) {
          final stat = await File(entityPath).stat();
          plan.files.add(
            _PlannedFile(
              parentSourcePath: sourcePath,
              path: entityPath,
              name: entityName,
              size: stat.size,
              modified: stat.modified.toUtc(),
            ),
          );
          plan.totalBytes += stat.size;
        } else if (type == FileSystemEntityType.notFound) {
          continue;
        } else {
          plan.failures.add('$entityName：跳过非普通文件');
        }
      } on Object catch (e) {
        plan.failures.add('$entityName：${_describeError(e)}');
      }
    }
  }

  Future<void> exportFile({
    required String fileId,
    required String targetPath,
    void Function(int processedBytes, int totalBytes)? onProgress,
  }) async {
    final index = this.index;
    final meta = metaOrThrow;
    final masterKey = _requireMasterKey();
    final record = index.fileById(fileId);
    if (p.isWithin(paths.vaultDir, targetPath)) {
      throw invalidStateException('不能导出到保险库目录');
    }
    final partPath = '$targetPath.part';
    final target = File(partPath);
    try {
      await blobStore.decryptToFile(
        fileId: fileId,
        target: target,
        size: record.size,
        masterKey: masterKey,
        vaultId: meta.vaultId,
        format: index.blobFormat,
        onProgress: (processed) => onProgress?.call(processed, record.size),
      );
      await renameWithRetry(partPath, targetPath);
    } on Object {
      await deleteFileQuietly(partPath);
      rethrow;
    }
  }

  /// Decrypts [fileId] into the session temp directory for external viewing.
  Future<File> prepareOpenInTemp(String fileId) async {
    final index = this.index;
    final meta = metaOrThrow;
    final masterKey = _requireMasterKey();
    final record = index.fileById(fileId);
    final temp = _requireTempManager();
    final targetPath = await temp.reservePath(record.name);
    final target = File(targetPath);
    try {
      await blobStore.decryptToFile(
        fileId: fileId,
        target: target,
        size: record.size,
        masterKey: masterKey,
        vaultId: meta.vaultId,
        format: index.blobFormat,
      );
      return target;
    } on Object {
      await deleteFileQuietly(targetPath);
      rethrow;
    }
  }

  Future<FolderRecord> createFolder({
    required String parentId,
    required String name,
  }) {
    return _serialized(() async {
      final index = this.index;
      index.folderById(parentId);
      final unique = uniqueNameIn(index, parentId, name);
      final timestamp = DateTime.now().toUtc();
      final folder = FolderRecord(
        id: randomHexId(),
        parentId: parentId,
        name: unique,
        createdAt: timestamp,
        updatedAt: timestamp,
      );
      final previousFolders = List<FolderRecord>.of(index.folders);
      final previousFiles = List<FileRecord>.of(index.files);
      index.folders.add(folder);
      await _saveWithRollback(previousFolders, previousFiles);
      return folder;
    });
  }

  Future<void> renameFolder(String folderId, String newName) {
    return _serialized(() async {
      final index = this.index;
      final folder = index.folderById(folderId);
      if (folder.isRoot) throw invalidStateException('不能重命名根目录');
      final unique = uniqueNameIn(
        index,
        folder.parentId!,
        newName,
        excludingId: folderId,
      );
      final previousFolders = List<FolderRecord>.of(index.folders);
      final previousFiles = List<FileRecord>.of(index.files);
      _replaceFolder(
        folder.copyWith(name: unique, updatedAt: DateTime.now().toUtc()),
      );
      await _saveWithRollback(previousFolders, previousFiles);
    });
  }

  Future<void> renameFile(String fileId, String newName) {
    return _serialized(() async {
      final index = this.index;
      final file = index.fileById(fileId);
      final unique = uniqueNameIn(
        index,
        file.parentId,
        newName,
        excludingId: fileId,
      );
      final previousFolders = List<FolderRecord>.of(index.folders);
      final previousFiles = List<FileRecord>.of(index.files);
      _replaceFile(file.copyWith(name: unique));
      await _saveWithRollback(previousFolders, previousFiles);
    });
  }

  Future<void> moveFolder(String folderId, String newParentId) {
    return _serialized(() async {
      final index = this.index;
      final folder = index.folderById(folderId);
      if (!canMoveFolder(index, folderId, newParentId)) {
        throw invalidStateException('无法移动到该位置');
      }
      if (folder.parentId == newParentId) return;
      final unique = uniqueNameIn(index, newParentId, folder.name);
      final previousFolders = List<FolderRecord>.of(index.folders);
      final previousFiles = List<FileRecord>.of(index.files);
      _replaceFolder(
        folder.copyWith(
          parentId: newParentId,
          name: unique,
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      await _saveWithRollback(previousFolders, previousFiles);
    });
  }

  Future<void> moveFile(String fileId, String newParentId) {
    return _serialized(() async {
      final index = this.index;
      final file = index.fileById(fileId);
      index.folderById(newParentId);
      if (file.parentId == newParentId) return;
      final unique = uniqueNameIn(index, newParentId, file.name);
      final previousFolders = List<FolderRecord>.of(index.folders);
      final previousFiles = List<FileRecord>.of(index.files);
      _replaceFile(file.copyWith(parentId: newParentId, name: unique));
      await _saveWithRollback(previousFolders, previousFiles);
    });
  }

  Future<void> deleteFiles(List<String> fileIds) {
    return _serialized(() async {
      final index = this.index;
      final toDelete = <String>[];
      for (final id in fileIds) {
        if (index.fileOrNull(id) != null && !toDelete.contains(id)) {
          toDelete.add(id);
        }
      }
      if (toDelete.isEmpty) return;
      final previousFolders = List<FolderRecord>.of(index.folders);
      final previousFiles = List<FileRecord>.of(index.files);
      index.files.removeWhere((file) => toDelete.contains(file.id));
      await _saveWithRollback(previousFolders, previousFiles);
      for (final id in toDelete) {
        await blobStore.deleteBlob(id);
      }
    });
  }

  Future<void> deleteFolder(String folderId) {
    return _serialized(() async {
      final index = this.index;
      final folder = index.folderById(folderId);
      if (folder.isRoot) throw invalidStateException('不能删除根目录');
      final folderIds = <String>{};
      final fileIds = <String>{};
      index.collectSubtree(folderId, folderIds, fileIds);
      final previousFolders = List<FolderRecord>.of(index.folders);
      final previousFiles = List<FileRecord>.of(index.files);
      index.folders.removeWhere((item) => folderIds.contains(item.id));
      index.files.removeWhere((item) => fileIds.contains(item.id));
      await _saveWithRollback(previousFolders, previousFiles);
      for (final id in fileIds) {
        await blobStore.deleteBlob(id);
      }
    });
  }

  Future<void> _saveIndex() async {
    final key = _requireMasterKey();
    final meta = metaOrThrow;
    await indexStore.save(index: index, masterKey: key, vaultId: meta.vaultId);
  }

  Future<void> _saveWithRollback(
    List<FolderRecord> previousFolders,
    List<FileRecord> previousFiles,
  ) async {
    try {
      await _saveIndex();
    } on Object {
      index
        ..folders.clear()
        ..folders.addAll(previousFolders)
        ..files.clear()
        ..files.addAll(previousFiles);
      rethrow;
    }
  }

  void _replaceFolder(FolderRecord updated) {
    final folders = index.folders;
    final indexOf = folders.indexWhere((folder) => folder.id == updated.id);
    if (indexOf < 0) throw notFoundException('文件夹不存在');
    folders[indexOf] = updated;
  }

  void _replaceFile(FileRecord updated) {
    final files = index.files;
    final indexOf = files.indexWhere((file) => file.id == updated.id);
    if (indexOf < 0) throw notFoundException('文件不存在');
    files[indexOf] = updated;
  }

  String _newFileId(VaultIndex index) {
    for (var attempt = 0; attempt < 8; attempt++) {
      final id = randomHexId();
      if (index.fileOrNull(id) == null && index.folderOrNull(id) == null) {
        return id;
      }
    }
    throw invalidStateException('无法生成文件 ID');
  }

  Future<void> _postUnlockMaintenance() async {
    try {
      await blobStore.clearStaging();
      final known = index.files.map((file) => file.id).toSet();
      await blobStore.sweepOrphans(known);
      await reapplyProtectedAttributes();
    } on Object {
      // Maintenance failures must not prevent unlocking.
    }
  }

  /// Deletes plaintext copies created for "open with default app".
  Future<void> cleanupTempFiles() async {
    await _tempManager?.deleteAll();
  }

  void _applyProtectedAttributes() {
    // Only directories and immutable blobs carry attributes. Windows refuses
    // in-place rewrites of hidden/system files (CreateFile -> ACCESS_DENIED),
    // and vault.meta/index.bin are replaced frequently.
    for (final dir in [
      paths.baseDir,
      paths.vaultDir,
      paths.blobsDir,
      paths.stagingDir,
    ]) {
      if (Directory(dir).existsSync()) {
        applyHiddenSystemAttributes(dir);
      }
    }
  }

  /// Reapplies hidden/system attributes (called at startup and after writes).
  Future<void> reapplyProtectedAttributes() async {
    _applyProtectedAttributes();
    final dir = Directory(paths.blobsDir);
    if (!await dir.exists()) return;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) {
        applyHiddenSystemAttributes(entity.path);
      }
    }
  }

  void _validatePassword(String password) {
    if (password.length < VaultConstants.minPasswordLength) {
      throw invalidStateException(
        '密码至少需要 ${VaultConstants.minPasswordLength} 个字符',
      );
    }
  }

  String _describeError(Object error) {
    if (error is VaultException) return error.message;
    if (error is FileSystemException) {
      if (error.osError?.errorCode == 32) return '文件正被其他程序占用';
      return '文件系统错误：${error.osError?.message ?? error.message}';
    }
    return error.toString();
  }
}

class _PlannedFolder {
  const _PlannedFolder({
    required this.sourcePath,
    required this.parentSourcePath,
    required this.name,
  });

  /// Absolute path on disk, also used as the mapping key.
  final String sourcePath;

  /// Absolute path of the parent directory, or an empty string for the
  /// destination folder.
  final String parentSourcePath;

  final String name;
}

class _PlannedFile {
  const _PlannedFile({
    required this.parentSourcePath,
    required this.path,
    required this.name,
    required this.size,
    required this.modified,
  });

  final String parentSourcePath;
  final String path;
  final String name;
  final int size;
  final DateTime modified;
}

class _ImportPlan {
  final List<_PlannedFolder> folders = [];
  final List<_PlannedFile> files = [];
  final List<String> failures = [];
  int totalBytes = 0;
}
