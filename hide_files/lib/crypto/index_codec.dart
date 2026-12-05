import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../core/bytes.dart';
import '../core/constants.dart';
import '../core/errors.dart';
import 'aead.dart';

/// Encrypted index wire format: `nonce[12] || ciphertext || tag[16]`.
Future<Uint8List> encryptIndex({
  required Uint8List masterKey,
  required String vaultId,
  required List<int> plaintext,
}) async {
  final nonce = randomBytes(VaultConstants.nonceLength);
  final box = await encryptAead(
    secretKey: secretKeyFrom(masterKey),
    plaintext: plaintext,
    nonce: nonce,
    aad: utf8Bytes('${VaultConstants.indexAadPrefix}$vaultId'),
  );
  return concatBytes([nonce, box.cipherText, box.mac.bytes]);
}

Future<Uint8List> decryptIndex({
  required Uint8List masterKey,
  required String vaultId,
  required Uint8List data,
}) async {
  const overhead = VaultConstants.nonceLength + VaultConstants.tagLength;
  if (data.length < overhead) {
    throw corruptVaultException('保险库索引长度无效');
  }
  final nonce = data.sublist(0, VaultConstants.nonceLength);
  final cipherText = data.sublist(
    VaultConstants.nonceLength,
    data.length - VaultConstants.tagLength,
  );
  final mac = data.sublist(data.length - VaultConstants.tagLength);
  try {
    return await decryptAead(
      secretKey: secretKeyFrom(masterKey),
      cipherText: cipherText,
      nonce: nonce,
      mac: mac,
      aad: utf8Bytes('${VaultConstants.indexAadPrefix}$vaultId'),
    );
  } on SecretBoxAuthenticationError catch (e) {
    throw corruptVaultException('保险库索引损坏或密钥不匹配', e);
  }
}
