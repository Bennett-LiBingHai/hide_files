import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/bytes.dart';
import '../core/errors.dart';
import 'file_utils.dart';
import 'windows_native.dart';

/// Stores which base directory the vault lives in.
///
/// The pointer file is fixed at `<LOCALAPPDATA>\HideFiles\location.json` so it
/// is always found before the vault location is known. It contains only a path,
/// never any key material.
class VaultLocator {
  VaultLocator({required this.configPath, required this.defaultBaseDir});

  /// Default pointer location: `%LOCALAPPDATA%\HideFiles\location.json`.
  factory VaultLocator.windows() {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.trim().isEmpty) {
      throw ioException('无法定位 %LOCALAPPDATA% 目录，应用无法启动');
    }
    final dir = p.join(local, 'HideFiles');
    return VaultLocator(
      configPath: p.join(dir, 'location.json'),
      defaultBaseDir: dir,
    );
  }

  final String configPath;
  final String defaultBaseDir;

  String? _configuredBaseDir;

  /// Whether the user explicitly chose a location (the pointer file exists).
  bool get hasConfig => _configuredBaseDir != null;

  /// Currently selected base directory (custom or default).
  String get baseDir => _configuredBaseDir ?? defaultBaseDir;

  /// The directory that actually holds `vault.meta`, `index.bin` and `blobs`.
  String get dataDir => p.join(baseDir, 'vault');

  /// Reads the pointer file. Throws a [VaultException] when it is malformed.
  Future<void> load() async {
    final file = File(configPath);
    if (!await file.exists()) {
      _configuredBaseDir = null;
      return;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(await file.readAsString());
    } on FormatException catch (e) {
      throw corruptVaultException('位置配置已损坏', e);
    } on FileSystemException catch (e) {
      throw ioException('无法读取位置配置', e);
    }
    if (decoded is! Map) {
      throw corruptVaultException('位置配置格式无效');
    }
    final version = decoded['version'];
    final baseDir = decoded['baseDir'];
    if (version != 1 ||
        baseDir is! String ||
        baseDir.trim().isEmpty ||
        !p.isAbsolute(baseDir)) {
      throw corruptVaultException('位置配置格式无效');
    }
    _configuredBaseDir = p.normalize(baseDir);
  }

  /// Atomically persists [baseDir] as the vault location.
  Future<void> setBase(String baseDir) async {
    if (!p.isAbsolute(baseDir)) {
      throw invalidStateException('保险库位置必须是绝对路径');
    }
    final normalized = p.normalize(baseDir);
    final configDir = p.dirname(configPath);
    await Directory(configDir).create(recursive: true);
    applyHiddenSystemAttributes(configDir);
    final payload = utf8Bytes(
      jsonEncode({'version': 1, 'baseDir': normalized}),
    );
    final tempPath = '$configPath.tmp';
    await writeBytesFlushed(File(tempPath), payload);
    await renameWithRetry(tempPath, configPath);
    _configuredBaseDir = normalized;
  }

  /// Forgets the configured location so the default directory is used.
  Future<void> clear() async {
    await deleteFileQuietly(configPath);
    _configuredBaseDir = null;
  }

  /// If the user picked the `vault` directory itself, return its parent base.
  static String normalizePickedBase(String picked) {
    final normalized = p.normalize(picked);
    final looksLikeVaultDir =
        p.basename(normalized).toLowerCase() == 'vault' &&
        File(p.join(normalized, 'vault.meta')).existsSync();
    return looksLikeVaultDir ? p.dirname(normalized) : normalized;
  }
}
