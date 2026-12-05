import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../core/bytes.dart';
import '../core/constants.dart';

final AesGcm _aesGcm = AesGcm.with256bits();

SecretKey secretKeyFrom(Uint8List key) => SecretKeyData(key);

Future<SecretBox> encryptAead({
  required SecretKey secretKey,
  required List<int> plaintext,
  required List<int> aad,
  Uint8List? nonce,
}) {
  return _aesGcm.encrypt(
    plaintext,
    secretKey: secretKey,
    nonce: nonce ?? randomBytes(VaultConstants.nonceLength),
    aad: aad,
  );
}

/// Throws [SecretBoxAuthenticationError] when the MAC does not verify.
Future<Uint8List> decryptAead({
  required SecretKey secretKey,
  required List<int> cipherText,
  required List<int> nonce,
  required List<int> mac,
  required List<int> aad,
}) async {
  final clear = await _aesGcm.decrypt(
    SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
    secretKey: secretKey,
    aad: aad,
  );
  return Uint8List.fromList(clear);
}
