import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:path/path.dart' as p;

import '../core/constants.dart';
import '../core/errors.dart';
import '../domain/index_ops.dart';
import '../domain/models.dart';
import '../services/external_access_server.dart';
import '../services/vault_service.dart';
import '../storage/meta_store.dart';
import '../storage/vault_locator.dart';
import '../storage/vault_paths.dart';
import '../storage/windows_native.dart';

enum AppPhase { loading, setup, locked, missingLocation, unlocked }

enum EntrySortField { name, size, modified }

/// UI-facing state for the vault. Holds no key material.
class VaultController extends ChangeNotifier {
  VaultController({
    required this.locator,
    VaultService Function(VaultPaths paths)? serviceFactory,
    this.autoLockTick = const Duration(seconds: 10),
  }) : _serviceFactory = serviceFactory ?? _defaultServiceFactory;

  static VaultService _defaultServiceFactory(VaultPaths paths) =>
      VaultService(paths: paths);

  final VaultLocator locator;
  final VaultService Function(VaultPaths paths) _serviceFactory;
  final Duration autoLockTick;

  VaultService? _service;
  ExternalAccessServer? _externalServer;
  int? externalPort;
  String? externalAccessError;

  VaultService get service {
    final current = _service;
    if (current == null) throw invalidStateException('保险库尚未初始化');
    return current;
  }

  AppPhase phase = AppPhase.loading;
  bool busy = false;
  String? busyLabel;
  String? errorMessage;
  String? infoMessage;
  double? progress;

  String currentFolderId = VaultConstants.rootFolderId;
  final Set<String> selection = {};
  String searchQuery = '';
  EntrySortField sortField = EntrySortField.name;
  bool sortAscending = true;

  /// Changes whenever the vault is unlocked; used as a widget subtree key so
  /// all file data is dropped from the UI on lock.
  int sessionId = 0;

  Timer? _timer;
  DateTime _lastActivity = DateTime.now();
  DateTime _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;

  VaultIndex? get index =>
      _service?.isUnlocked == true ? _service!.index : null;
  VaultMeta? get meta => _service?.meta;
  int get autoLockMinutes => _service?.meta?.autoLockMinutes ?? 5;
  String get vaultDirectory => _service?.paths.vaultDir ?? '';
  String get currentBaseDir => _service?.paths.baseDir ?? locator.baseDir;
  String get defaultBaseDir => locator.defaultBaseDir;
  String get missingLocationPath => locator.baseDir;
  bool get hasConfiguredLocation => locator.hasConfig;
  bool get isUnlocked => phase == AppPhase.unlocked;

  bool get externalAccessEnabled =>
      _service?.meta?.externalAccessEnabled ?? false;
  String? get externalAccessToken => _service?.externalAccessToken;
  String? get externalAccessBaseUrl =>
      externalPort == null ? null : 'http://127.0.0.1:$externalPort/v1';

  ThemeMode _themeMode = ThemeMode.system;
  ThemeMode get themeMode => _themeMode;

  static ThemeMode _parseThemeMode(String? value) => switch (value) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  static String _themeModeValue(ThemeMode mode) => switch (mode) {
    ThemeMode.light => 'light',
    ThemeMode.dark => 'dark',
    ThemeMode.system => 'system',
  };

  Future<void> initialize() async {
    try {
      await locator.load();
    } on Object catch (e) {
      _service = null;
      phase = AppPhase.missingLocation;
      errorMessage = describeError(e);
      _notify();
      return;
    }

    final baseDir = locator.baseDir;
    VaultService? service;
    try {
      service = _serviceFactory(VaultPaths.atBase(baseDir));
      await service.initialize();
      _service = service;
      _themeMode = _parseThemeMode(service.meta?.themeMode);
      final metaExists = await File(service.paths.metaPath).exists();
      if (metaExists) {
        phase = AppPhase.locked;
      } else if (locator.hasConfig) {
        phase = AppPhase.missingLocation;
        errorMessage = '找不到保险库数据（缺少 vault.meta）：$baseDir';
      } else {
        phase = AppPhase.setup;
      }
    } on Object catch (e) {
      _service = service;
      _themeMode = _parseThemeMode(service?.meta?.themeMode);
      final metaExists = await File(p.join(baseDir, 'vault', 'vault.meta'))
          .exists();
      if (metaExists) {
        phase = AppPhase.locked;
      } else {
        phase = AppPhase.missingLocation;
      }
      errorMessage = describeError(e);
    }
    _notify();
  }

  Future<bool> setupVault(String password, {String? baseDir}) async {
    final current = service;
    final targetBase = baseDir == null
        ? current.paths.baseDir
        : p.normalize(baseDir);
    final hadConfig = locator.hasConfig;
    final previousBase = locator.baseDir;

    final result = await _run('正在创建保险库', () async {
      await locator.setBase(targetBase);
      try {
        await current.createVault(password: password, baseDir: targetBase);
      } on Object {
        if (hadConfig) {
          await locator.setBase(previousBase);
        } else {
          await locator.clear();
        }
        rethrow;
      }
      _themeMode = _parseThemeMode(current.meta?.themeMode);
      _enterUnlocked();
      await _restartExternalServer();
      return true;
    });
    return result ?? false;
  }

  Future<bool> unlock(String password) async {
    final result = await _run('正在解锁', () async {
      await service.unlock(password);
      _enterUnlocked();
      await _restartExternalServer();
      return true;
    });
    return result ?? false;
  }

  Future<void> lock() async {
    if (_service == null || !_service!.isUnlocked) return;
    _stopTimer();
    await _externalServer?.stop();
    _externalServer = null;
    externalPort = null;
    externalAccessError = null;
    try {
      await service.lock();
    } on Object catch (e) {
      errorMessage = describeError(e);
    }
    phase = AppPhase.locked;
    busy = false;
    busyLabel = null;
    progress = null;
    selection.clear();
    searchQuery = '';
    currentFolderId = VaultConstants.rootFolderId;
    errorMessage = null;
    infoMessage = null;
    _notify();
  }

  /// Points the app at an existing vault found in [pickedPath].
  Future<bool> relinkLocation(String pickedPath) async {
    final base = VaultLocator.normalizePickedBase(pickedPath);
    final result = await _run('正在载入保险库', () async {
      final metaPath = File(p.join(base, 'vault', 'vault.meta'));
      if (!await metaPath.exists()) {
        throw notFoundException('该文件夹中没有保险库（缺少 vault\\vault.meta）');
      }
      final candidate = _serviceFactory(VaultPaths.atBase(base));
      await candidate.initialize();
      if (candidate.meta == null) {
        throw corruptVaultException('保险库元数据无法读取');
      }
      _themeMode = _parseThemeMode(candidate.meta?.themeMode);
      await locator.setBase(base);
      _service = candidate;
      phase = AppPhase.locked;
      return true;
    });
    return result ?? false;
  }

  /// Retries the configured location (for example after plugging in a drive).
  Future<bool> retryMissingLocation() => relinkLocation(locator.baseDir);

  /// Forgets the configured location and uses the default directory.
  Future<bool> useDefaultLocation() async {
    final result = await _run('正在切换位置', () async {
      await locator.clear();
      final candidate = _serviceFactory(
        VaultPaths.atBase(locator.defaultBaseDir),
      );
      await candidate.initialize();
      _service = candidate;
      _themeMode = _parseThemeMode(candidate.meta?.themeMode);
      phase = candidate.meta != null ? AppPhase.locked : AppPhase.setup;
      return true;
    });
    return result ?? false;
  }

  /// Copies the encrypted vault to [newBaseDir] and switches to it.
  Future<bool> moveVaultTo({
    required String newBaseDir,
    required bool keepOldCopy,
  }) async {
    final current = service;
    final oldBase = current.paths.baseDir;
    final target = p.normalize(newBaseDir);
    final result = await _run('正在移动保险库', () async {
      if (p.equals(target, oldBase)) {
        throw invalidStateException('目标位置与当前位置相同');
      }
      await current.copyVaultTo(
        target,
        onProgress: (done, total) {
          if (total > 0) {
            progress = done / total;
            _notifyProgress();
          }
        },
      );
      try {
        await locator.setBase(target);
      } on Object {
        await current.removeVaultAt(target);
        rethrow;
      }
      current.switchToBase(target);
      if (!keepOldCopy) {
        try {
          await current.removeVaultAt(oldBase);
        } on Object {
          infoMessage = '已切换到新位置，但旧位置的副本未能完全删除，可稍后手动清理';
        }
      }
      return true;
    });
    return result ?? false;
  }

  void _enterUnlocked() {
    phase = AppPhase.unlocked;
    sessionId++;
    currentFolderId = VaultConstants.rootFolderId;
    selection.clear();
    searchQuery = '';
    sortField = EntrySortField.name;
    sortAscending = true;
    _lastActivity = DateTime.now();
    infoMessage = null;
    _startTimer();
  }

  // ---------------------------------------------------------------- navigation

  List<FolderRecord> get breadcrumbs =>
      index?.folderPath(currentFolderId) ?? const [];

  String get currentFolderName =>
      index?.folderOrNull(currentFolderId)?.name ?? '';

  void openFolder(String folderId) {
    final vaultIndex = index;
    if (vaultIndex?.folderOrNull(folderId) == null) return;
    currentFolderId = folderId;
    selection.clear();
    searchQuery = '';
    _notify();
  }

  void goUp() {
    final folder = index?.folderOrNull(currentFolderId);
    final parentId = folder?.parentId;
    if (parentId != null) openFolder(parentId);
  }

  bool get isSearching => searchQuery.trim().isNotEmpty;

  List<FolderRecord> get visibleFolders {
    final vaultIndex = index;
    if (vaultIndex == null) return const [];
    final list = isSearching
        ? searchFolders(vaultIndex, searchQuery)
        : vaultIndex.childFolders(currentFolderId);
    list.sort(_compareFolders);
    return list;
  }

  List<FileRecord> get visibleFiles {
    final vaultIndex = index;
    if (vaultIndex == null) return const [];
    final list = isSearching
        ? searchFiles(vaultIndex, searchQuery)
        : vaultIndex.childFiles(currentFolderId);
    list.sort(_compareFiles);
    return list;
  }

  int _compareFolders(FolderRecord a, FolderRecord b) {
    final result = switch (sortField) {
      EntrySortField.name => a.name.toLowerCase().compareTo(
        b.name.toLowerCase(),
      ),
      EntrySortField.size => 0,
      EntrySortField.modified => a.updatedAt.compareTo(b.updatedAt),
    };
    return sortAscending ? result : -result;
  }

  int _compareFiles(FileRecord a, FileRecord b) {
    final result = switch (sortField) {
      EntrySortField.name => a.name.toLowerCase().compareTo(
        b.name.toLowerCase(),
      ),
      EntrySortField.size => a.size.compareTo(b.size),
      EntrySortField.modified => a.modifiedAt.compareTo(b.modifiedAt),
    };
    return sortAscending ? result : -result;
  }

  void setSearchQuery(String value) {
    if (searchQuery == value) return;
    searchQuery = value;
    selection.clear();
    _notify();
  }

  void toggleSort(EntrySortField field) {
    if (sortField == field) {
      sortAscending = !sortAscending;
    } else {
      sortField = field;
      sortAscending = true;
    }
    _notify();
  }

  // ----------------------------------------------------------------- selection

  void toggleSelection(String id, {bool? selected}) {
    final shouldSelect = selected ?? !selection.contains(id);
    if (shouldSelect) {
      selection.add(id);
    } else {
      selection.remove(id);
    }
    _notify();
  }

  void clearSelection() {
    if (selection.isEmpty) return;
    selection.clear();
    _notify();
  }

  void selectAllVisible() {
    selection
      ..clear()
      ..addAll(visibleFolders.map((folder) => folder.id))
      ..addAll(visibleFiles.map((file) => file.id));
    _notify();
  }

  bool isSelected(String id) => selection.contains(id);

  // ------------------------------------------------------------------ actions

  Future<void> importPaths(
    List<String> paths, {
    required bool deleteSource,
  }) async {
    if (paths.isEmpty) return;
    progress = 0;
    final result = await _run('正在导入 ${paths.length} 项', () async {
      final outcome = await service.importEntries(
        sourcePaths: paths,
        parentId: currentFolderId,
        deleteSource: deleteSource,
        onProgress: (done, total) {
          if (total > 0) {
            progress = done / total;
            _notifyProgress();
          }
        },
      );
      infoMessage = _importSummary(outcome);
      return outcome;
    });
    if (result == null) return;
  }

  String _importSummary(ImportOutcome outcome) {
    final parts = <String>[];
    if (outcome.importedFolders > 0 || outcome.imported.isNotEmpty) {
      final counts = <String>[
        if (outcome.importedFolders > 0) '${outcome.importedFolders} 个文件夹',
        if (outcome.imported.isNotEmpty) '${outcome.imported.length} 个文件',
      ];
      parts.add('已导入 ${counts.join('、')}');
    }
    if (outcome.failures.isNotEmpty) {
      parts.add('${outcome.failures.length} 个失败');
      final reason = outcome.failures.first;
      parts.add(reason.length > 90 ? '${reason.substring(0, 90)}…' : reason);
    }
    if (outcome.deleteFailures.isNotEmpty) {
      parts.add('${outcome.deleteFailures.length} 个源文件未能删除');
    }
    return parts.isEmpty ? '没有内容被导入' : parts.join('，');
  }

  Future<bool> createFolder(String name) async {
    final result = await _run('正在创建文件夹', () async {
      await service.createFolder(parentId: currentFolderId, name: name);
      return true;
    });
    return result ?? false;
  }

  Future<bool> renameEntry(String id, String newName) async {
    final result = await _run('正在重命名', () async {
      final vaultIndex = index;
      if (vaultIndex == null) return false;
      if (vaultIndex.folderOrNull(id) != null) {
        await service.renameFolder(id, newName);
      } else if (vaultIndex.fileOrNull(id) != null) {
        await service.renameFile(id, newName);
      } else {
        throw notFoundException('项目不存在');
      }
      return true;
    });
    return result ?? false;
  }

  Future<bool> moveEntries(Set<String> ids, String targetFolderId) async {
    final result = await _run('正在移动', () async {
      final vaultIndex = index;
      if (vaultIndex == null) return false;
      vaultIndex.folderById(targetFolderId);
      final folderIds = ids
          .where((id) => vaultIndex.folderOrNull(id) != null)
          .toList();
      for (final id in folderIds) {
        if (id == VaultConstants.rootFolderId) {
          throw invalidStateException('不能移动根目录');
        }
        if (!canMoveFolder(vaultIndex, id, targetFolderId)) {
          throw invalidStateException('不能把文件夹移动到它自己或子目录中');
        }
      }
      final fileIds = ids
          .where((id) => vaultIndex.fileOrNull(id) != null)
          .toList();
      for (final id in folderIds) {
        await service.moveFolder(id, targetFolderId);
      }
      for (final id in fileIds) {
        await service.moveFile(id, targetFolderId);
      }
      selection.clear();
      return true;
    });
    return result ?? false;
  }

  Future<bool> deleteEntries(Set<String> ids) async {
    final result = await _run('正在删除', () async {
      final vaultIndex = index;
      if (vaultIndex == null) return false;
      final folderIds =
          ids.where((id) => vaultIndex.folderOrNull(id) != null).toList()
            ..removeWhere((id) => id == VaultConstants.rootFolderId);
      final fileIds = ids
          .where((id) => vaultIndex.fileOrNull(id) != null)
          .toList();
      if (fileIds.isNotEmpty) {
        await service.deleteFiles(fileIds);
      }
      for (final id in folderIds) {
        await service.deleteFolder(id);
      }
      if (index?.folderOrNull(currentFolderId) == null) {
        currentFolderId = VaultConstants.rootFolderId;
      }
      selection.clear();
      return true;
    });
    return result ?? false;
  }

  Future<bool> openFile(String fileId) async {
    final result = await _run('正在准备打开文件', () async {
      final tempFile = await service.prepareOpenInTemp(fileId);
      if (!openWithDefaultApplication(tempFile.path)) {
        throw const VaultException(
          VaultError.unsupported,
          '没有找到可打开此文件的默认程序（可改为导出后打开）',
        );
      }
      return true;
    });
    return result ?? false;
  }

  Future<bool> exportFile(String fileId, String targetPath) async {
    progress = 0;
    final result = await _run('正在导出', () async {
      await service.exportFile(
        fileId: fileId,
        targetPath: targetPath,
        onProgress: (done, total) {
          if (total > 0) {
            progress = done / total;
            _notifyProgress();
          }
        },
      );
      return true;
    });
    return result ?? false;
  }

  Future<bool> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final result = await _run('正在修改密码', () async {
      await service.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      return true;
    });
    return result ?? false;
  }

  Future<bool> setAutoLockMinutes(int minutes) async {
    final result = await _run('正在保存设置', () async {
      await service.setAutoLockMinutes(minutes);
      _lastActivity = DateTime.now();
      return true;
    });
    return result ?? false;
  }

  Future<bool> setThemeMode(ThemeMode mode) async {
    final result = await _run('正在保存设置', () async {
      await service.setThemeMode(_themeModeValue(mode));
      _themeMode = mode;
      return true;
    });
    return result ?? false;
  }

  Future<bool> setExternalAccessEnabled(bool enabled) async {
    final result = await _run('正在保存设置', () async {
      await service.setExternalAccessEnabled(enabled);
      await _restartExternalServer();
      return true;
    });
    return result ?? false;
  }

  Future<bool> regenerateExternalAccessKey() async {
    final result = await _run('正在生成新密钥', () async {
      await service.regenerateExternalAccessKey();
      await _restartExternalServer();
      return true;
    });
    return result ?? false;
  }

  Future<void> _restartExternalServer() async {
    await _externalServer?.stop();
    _externalServer = null;
    externalPort = null;
    externalAccessError = null;
    if (!isUnlocked || !externalAccessEnabled) {
      _notify();
      return;
    }
    final token = externalAccessToken;
    if (token == null) {
      externalAccessError = '无法生成访问密钥';
      _notify();
      return;
    }
    final server = ExternalAccessServer(service: service, token: token);
    try {
      await server.start();
      _externalServer = server;
      externalPort = server.port;
    } on Object catch (error) {
      externalAccessError = describeError(error);
    }
    _notify();
  }

  Future<bool> cleanupTempFiles() async {
    final result = await _run('正在清理临时文件', () async {
      await service.cleanupTempFiles();
      return true;
    });
    return result ?? false;
  }

  void recordActivity() {
    _lastActivity = DateTime.now();
  }

  @visibleForTesting
  void debugSetLastActivity(DateTime value) => _lastActivity = value;

  @visibleForTesting
  void debugCheckAutoLock() => _checkAutoLock();

  void clearMessages() {
    if (errorMessage == null && infoMessage == null) return;
    errorMessage = null;
    infoMessage = null;
    _notify();
  }

  void clearInfoMessage() {
    if (infoMessage == null) return;
    infoMessage = null;
    _notify();
  }

  void clearError() {
    if (errorMessage == null) return;
    errorMessage = null;
    _notify();
  }

  // ------------------------------------------------------------------- helpers

  Future<T?> _run<T>(String label, Future<T> Function() action) async {
    if (busy) return null;
    busy = true;
    busyLabel = label;
    errorMessage = null;
    progress = null;
    _notify();
    try {
      final result = await action();
      return result;
    } on Object catch (e) {
      errorMessage = describeError(e);
      return null;
    } finally {
      busy = false;
      busyLabel = null;
      progress = null;
      _notify();
      _checkAutoLock();
    }
  }

  void _startTimer() {
    _timer?.cancel();
    if (autoLockTick <= Duration.zero) return;
    _timer = Timer.periodic(autoLockTick, (_) => _checkAutoLock());
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _checkAutoLock() {
    if (_disposed || phase != AppPhase.unlocked || busy) return;
    final minutes = autoLockMinutes;
    if (minutes <= 0) return;
    final elapsed = DateTime.now().difference(_lastActivity);
    if (elapsed >= Duration(minutes: minutes)) {
      unawaited(lock());
    }
  }

  void _notifyProgress() {
    final now = DateTime.now();
    if (now.difference(_lastProgressNotify) <
        const Duration(milliseconds: 120)) {
      return;
    }
    _lastProgressNotify = now;
    _notify();
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopTimer();
    final server = _externalServer;
    _externalServer = null;
    if (server != null) {
      unawaited(server.stop());
    }
    super.dispose();
  }
}

String describeError(Object error) {
  if (error is VaultException) return error.message;
  if (error is FileSystemException) {
    if (error.osError?.errorCode == 32) return '文件正被其他程序占用';
    return '文件系统错误：${error.osError?.message ?? error.message}';
  }
  return error.toString();
}
