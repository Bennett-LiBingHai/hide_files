import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../core/bytes.dart';
import '../core/constants.dart';
import '../core/errors.dart';
import 'aead.dart';

/// A master key wrapped (encrypted) by a password-derived key.
class WrappedKey {
  const WrappedKey({required this.nonce, required this.cipherTextWithTag});

  factory WrappedKey.fromParts({
    required List<int> nonce,
    required List<int> cipherText,
    required List<int> mac,
  }) => WrappedKey(
    nonce: Uint8List.fromList(nonce),
    cipherTextWithTag: concatBytes([cipherText, mac]),
  );

  static const int tagLength = VaultConstants.tagLength;

  final Uint8List nonce;

  /// AES-GCM ciphertext followed by the 16-byte authentication tag.
  final Uint8List cipherTextWithTag;

  Uint8List get cipherText => Uint8List.sublistView(
    cipherTextWithTag,
    0,
    cipherTextWithTag.length - tagLength,
  );

  Uint8List get mac => Uint8List.sublistView(
    cipherTextWithTag,
    cipherTextWithTag.length - tagLength,
  );

  Map<String, Object?> toJson() => {
    'cipher': 'aes-256-gcm',
    'nonceB64': toBase64(nonce),
    'ciphertextTagB64': toBase64(cipherTextWithTag),
  };

  static WrappedKey fromJson(Map<String, Object?> json) {
    if (json['cipher'] != 'aes-256-gcm') {
      throw corruptVaultException('不支持的密钥包裹算法: ${json['cipher']}');
    }
    final nonceB64 = json['nonceB64'];
    final payloadB64 = json['ciphertextTagB64'];
    if (nonceB64 is! String || payloadB64 is! String) {
      throw corruptVaultException('保险库密钥数据无效');
    }
    try {
      final nonce = fromBase64(nonceB64);
      final payload = fromBase64(payloadB64);
      if (nonce.length != VaultConstants.nonceLength ||
          payload.length <= VaultConstants.tagLength) {
        throw corruptVaultException('保险库密钥数据无效');
      }
      return WrappedKey(nonce: nonce, cipherTextWithTag: payload);
    } on FormatException catch (e) {
      throw corruptVaultException('保险库密钥数据无效', e);
    }
  }
}

List<int> _wrapAad(String vaultId) =>
    utf8Bytes('${VaultConstants.keyWrapAadPrefix}$vaultId');

Future<WrappedKey> wrapMasterKey({
  required Uint8List kek,
  required Uint8List masterKey,
  required String vaultId,
}) async {
  final nonce = randomBytes(VaultConstants.nonceLength);
  final box = await encryptAead(
    secretKey: secretKeyFrom(kek),
    plaintext: masterKey,
    nonce: nonce,
    aad: _wrapAad(vaultId),
  );
  return WrappedKey.fromParts(
    nonce: nonce,
    cipherText: box.cipherText,
    mac: box.mac.bytes,
  );
}

/// Throws [VaultError.wrongPassword] when the password-derived key is wrong.
Future<Uint8List> unwrapMasterKey({
  required Uint8List kek,
  required WrappedKey wrapped,
  required String vaultId,
}) async {
  final Uint8List masterKey;
  try {
    masterKey = await decryptAead(
      secretKey: secretKeyFrom(kek),
      cipherText: wrapped.cipherText,
      nonce: wrapped.nonce,
      mac: wrapped.mac,
      aad: _wrapAad(vaultId),
    );
  } on SecretBoxAuthenticationError {
    throw wrongPasswordException();
  }
  if (masterKey.length != VaultConstants.masterKeyLength) {
    wipeBytes(masterKey);
    throw corruptVaultException('主密钥长度无效');
  }
  return masterKey;
}
