import 'dart:isolate';
import 'dart:typed_data';

import 'package:hashlib/hashlib.dart' as hashlib;

import '../core/bytes.dart';
import '../core/constants.dart';
import '../core/errors.dart';

/// Argon2id parameters persisted in `vault.meta`.
class KdfParams {
  KdfParams({
    required this.salt,
    this.memoryKiB = VaultConstants.argon2MemoryKiB,
    this.iterations = VaultConstants.argon2Iterations,
    this.parallelism = VaultConstants.argon2Parallelism,
    this.hashLength = VaultConstants.argon2HashLength,
  }) {
    if (salt.length < 8 || salt.length > 64) {
      throw ArgumentError.value(salt.length, 'salt', '必须为 8-64 字节');
    }
    if (memoryKiB < 8 * parallelism || memoryKiB > 4 * 1024 * 1024) {
      throw ArgumentError.value(memoryKiB, 'memoryKiB', '内存参数超出范围');
    }
    if (iterations < 1 || iterations > 64) {
      throw ArgumentError.value(iterations, 'iterations', '迭代次数超出范围');
    }
    if (parallelism < 1 || parallelism > 16) {
      throw ArgumentError.value(parallelism, 'parallelism', '并行度超出范围');
    }
    if (hashLength < 16 || hashLength > 64) {
      throw ArgumentError.value(hashLength, 'hashLength', '输出长度超出范围');
    }
  }

  factory KdfParams.random() =>
      KdfParams(salt: randomBytes(VaultConstants.saltLength));

  final Uint8List salt;
  final int memoryKiB;
  final int iterations;
  final int parallelism;
  final int hashLength;

  static const String algorithm = 'argon2id';

  Map<String, Object?> toJson() => {
    'algorithm': algorithm,
    'saltB64': toBase64(salt),
    'memoryKiB': memoryKiB,
    'iterations': iterations,
    'parallelism': parallelism,
    'hashLength': hashLength,
  };

  static KdfParams fromJson(Map<String, Object?> json) {
    if (json['algorithm'] != algorithm) {
      throw corruptVaultException('不支持的密钥派生算法: ${json['algorithm']}');
    }
    final saltB64 = json['saltB64'];
    final memory = json['memoryKiB'];
    final iterations = json['iterations'];
    final parallelism = json['parallelism'];
    final hashLength = json['hashLength'];
    if (saltB64 is! String ||
        memory is! int ||
        iterations is! int ||
        parallelism is! int ||
        hashLength is! int) {
      throw corruptVaultException('保险库密钥参数无效');
    }
    try {
      return KdfParams(
        salt: fromBase64(saltB64),
        memoryKiB: memory,
        iterations: iterations,
        parallelism: parallelism,
        hashLength: hashLength,
      );
    } on ArgumentError catch (e) {
      throw corruptVaultException('保险库密钥参数无效', e);
    } on FormatException catch (e) {
      throw corruptVaultException('保险库密钥参数无效', e);
    }
  }
}

/// Derives the 32-byte key-encryption key from [password].
///
/// Runs on a background isolate because Argon2id is intentionally expensive.
Future<Uint8List> deriveKey(String password, KdfParams params) {
  final passwordBytes = utf8Bytes(password);
  return Isolate.run(() {
    final argon2 = hashlib.Argon2(
      type: hashlib.Argon2Type.argon2id,
      parallelism: params.parallelism,
      memorySizeKB: params.memoryKiB,
      iterations: params.iterations,
      hashLength: params.hashLength,
      salt: params.salt,
    );
    final digest = argon2.convert(passwordBytes);
    wipeBytes(passwordBytes);
    return Uint8List.fromList(digest.bytes);
  });
}
