import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/bytes.dart';
import '../core/constants.dart';
import '../core/errors.dart';
import '../crypto/kdf.dart';
import '../crypto/key_wrap.dart';
import 'file_utils.dart';
import 'vault_paths.dart';

/// Contents of the plaintext `vault.meta` file.
///
/// Contains no user data: only KDF parameters, the wrapped master key and
/// app settings.
class VaultMeta {
  VaultMeta({
    required this.vaultId,
    required this.kdf,
    required this.wrappedKey,
    this.autoLockMinutes = VaultConstants.defaultAutoLockMinutes,
    this.themeMode = 'system',
    this.externalAccessEnabled = false,
    this.externalAccessEpoch = 0,
  });

  final String vaultId;
  final KdfParams kdf;
  final WrappedKey wrappedKey;
  final int autoLockMinutes;

  /// `system`, `light` or `dark`.
  final String themeMode;

  /// Whether the read-only localhost HTTP API should run while unlocked.
  final bool externalAccessEnabled;

  /// Changing this rotates the derived API key.
  final int externalAccessEpoch;

  VaultMeta copyWith({
    KdfParams? kdf,
    WrappedKey? wrappedKey,
    int? autoLockMinutes,
    String? themeMode,
    bool? externalAccessEnabled,
    int? externalAccessEpoch,
  }) => VaultMeta(
    vaultId: vaultId,
    kdf: kdf ?? this.kdf,
    wrappedKey: wrappedKey ?? this.wrappedKey,
    autoLockMinutes: autoLockMinutes ?? this.autoLockMinutes,
    themeMode: themeMode ?? this.themeMode,
    externalAccessEnabled: externalAccessEnabled ?? this.externalAccessEnabled,
    externalAccessEpoch: externalAccessEpoch ?? this.externalAccessEpoch,
  );

  Map<String, Object?> toJson() => {
    'format': VaultConstants.vaultFormat,
    'version': VaultConstants.formatVersion,
    'vaultId': vaultId,
    'kdf': kdf.toJson(),
    'masterKeyWrap': wrappedKey.toJson(),
    'settings': {
      'autoLockMinutes': autoLockMinutes,
      'themeMode': themeMode,
      'externalAccessEnabled': externalAccessEnabled,
      'externalAccessEpoch': externalAccessEpoch,
    },
  };

  factory VaultMeta.fromJson(Map<String, Object?> json) {
    if (json['format'] != VaultConstants.vaultFormat) {
      throw corruptVaultException('不是有效的保险库文件');
    }
    if (json['version'] != VaultConstants.formatVersion) {
      throw corruptVaultException('不支持的保险库版本: ${json['version']}');
    }
    final vaultId = json['vaultId'];
    if (vaultId is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(vaultId)) {
      throw corruptVaultException('保险库 ID 无效');
    }
    final kdfRaw = json['kdf'];
    final wrapRaw = json['masterKeyWrap'];
    if (kdfRaw is! Map || wrapRaw is! Map) {
      throw corruptVaultException('保险库密钥数据缺失');
    }
    final settings = json['settings'];
    var autoLockMinutes = VaultConstants.defaultAutoLockMinutes;
    var themeMode = 'system';
    var externalAccessEnabled = false;
    var externalAccessEpoch = 0;
    if (settings is Map) {
      final autoLockValue = settings['autoLockMinutes'];
      if (autoLockValue is int &&
          autoLockValue >= 0 &&
          autoLockValue <= 24 * 60) {
        autoLockMinutes = autoLockValue;
      }
      final themeValue = settings['themeMode'];
      if (themeValue == 'system' ||
          themeValue == 'light' ||
          themeValue == 'dark') {
        themeMode = themeValue as String;
      }
      final externalValue = settings['externalAccessEnabled'];
      if (externalValue is bool) {
        externalAccessEnabled = externalValue;
      }
      final epochValue = settings['externalAccessEpoch'];
      if (epochValue is int && epochValue >= 0) {
        externalAccessEpoch = epochValue;
      }
    }
    return VaultMeta(
      vaultId: vaultId,
      kdf: KdfParams.fromJson(Map<String, Object?>.from(kdfRaw)),
      wrappedKey: WrappedKey.fromJson(Map<String, Object?>.from(wrapRaw)),
      autoLockMinutes: autoLockMinutes,
      themeMode: themeMode,
      externalAccessEnabled: externalAccessEnabled,
      externalAccessEpoch: externalAccessEpoch,
    );
  }
}

class MetaStore {
  MetaStore(this.paths);

  final VaultPaths paths;

  Future<bool> exists() => File(paths.metaPath).exists();

  Future<VaultMeta> load() async {
    final file = File(paths.metaPath);
    final String source;
    try {
      source = await file.readAsString();
    } on FileSystemException catch (e) {
      throw ioException('无法读取保险库元数据', e);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (e) {
      throw corruptVaultException('保险库元数据已损坏', e);
    }
    if (decoded is! Map) {
      throw corruptVaultException('保险库元数据格式无效');
    }
    return VaultMeta.fromJson(Map<String, Object?>.from(decoded));
  }

  /// Writes the meta file; the meta file is the setup commit marker.
  Future<void> save(VaultMeta meta) async {
    final payload = utf8Bytes(
      const JsonEncoder.withIndent('  ').convert(meta.toJson()),
    );
    final tempPath = p.join(paths.vaultDir, 'vault.meta.tmp');
    await Directory(paths.vaultDir).create(recursive: true);
    await writeBytesFlushed(File(tempPath), payload);
    await renameWithRetry(tempPath, paths.metaPath);
  }
}
