import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hide_files/core/bytes.dart';
import 'package:hide_files/core/constants.dart';
import 'package:hide_files/core/errors.dart';
import 'package:hide_files/crypto/blob_cipher.dart';
import 'package:hide_files/crypto/index_codec.dart';
import 'package:hide_files/crypto/kdf.dart';
import 'package:hide_files/crypto/key_wrap.dart';

KdfParams testKdfParams() => KdfParams(
  salt: randomBytes(16),
  memoryKiB: 1024,
  iterations: 1,
  parallelism: 1,
  hashLength: 32,
);

Future<Uint8List> readFile(File file) async => await file.readAsBytes();

bool containsBytes(List<int> haystack, List<int> needle) {
  if (needle.isEmpty) return true;
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var match = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

void main() {
  group('bytes', () {
    test('hex roundtrip', () {
      final raw = randomBytes(32);
      expect(fromHex(toHex(raw)), raw);
    });

    test('base64 roundtrip', () {
      final raw = randomBytes(48);
      expect(fromBase64(toBase64(raw)), raw);
    });

    test('random ids look like 32 hex characters', () {
      final id = randomHexId();
      expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(id), isTrue);
      expect(randomHexId() == id, isFalse);
    });

    test('constant time comparison', () {
      expect(constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
      expect(constantTimeEquals([1, 2, 3], [1, 2, 4]), isFalse);
      expect(constantTimeEquals([1, 2], [1, 2, 3]), isFalse);
    });
  });

  group('kdf', () {
    test('derivation is deterministic for the same salt', () async {
      final params = testKdfParams();
      final a = await deriveKey('correct horse', params);
      final b = await deriveKey('correct horse', params);
      expect(a, b);
      expect(a.length, 32);
    });

    test('password and salt both affect the key', () async {
      final params = testKdfParams();
      final a = await deriveKey('password-a', params);
      final b = await deriveKey('password-b', params);
      final c = await deriveKey('password-a', testKdfParams());
      expect(a, isNot(b));
      expect(a, isNot(c));
    });

    test('rejects malformed json', () {
      expect(
        () => KdfParams.fromJson({'algorithm': 'scrypt'}),
        throwsA(isA<VaultException>()),
      );
      expect(
        () => KdfParams.fromJson({
          'algorithm': 'argon2id',
          'saltB64': 'AA==',
          'memoryKiB': 1024,
          'iterations': 1,
          'parallelism': 1,
          'hashLength': 32,
        }),
        throwsA(isA<VaultException>()),
      );
    });
  });

  group('key wrap', () {
    test('roundtrip', () async {
      final kek = randomBytes(32);
      final masterKey = randomBytes(32);
      final wrapped = await wrapMasterKey(
        kek: kek,
        masterKey: masterKey,
        vaultId: 'vault-1',
      );
      final restored = await unwrapMasterKey(
        kek: kek,
        wrapped: wrapped,
        vaultId: 'vault-1',
      );
      expect(restored, masterKey);
    });

    test('wrong password is reported as wrongPassword', () async {
      final wrapped = await wrapMasterKey(
        kek: randomBytes(32),
        masterKey: randomBytes(32),
        vaultId: 'vault-1',
      );
      await expectLater(
        unwrapMasterKey(
          kek: randomBytes(32),
          wrapped: wrapped,
          vaultId: 'vault-1',
        ),
        throwsA(
          isA<VaultException>().having(
            (e) => e.error,
            'error',
            VaultError.wrongPassword,
          ),
        ),
      );
    });

    test('vault id is bound into the AAD', () async {
      final kek = randomBytes(32);
      final wrapped = await wrapMasterKey(
        kek: kek,
        masterKey: randomBytes(32),
        vaultId: 'vault-1',
      );
      await expectLater(
        unwrapMasterKey(kek: kek, wrapped: wrapped, vaultId: 'vault-2'),
        throwsA(
          isA<VaultException>().having(
            (e) => e.error,
            'error',
            VaultError.wrongPassword,
          ),
        ),
      );
    });
  });

  group('index codec', () {
    test('roundtrip and no plaintext leakage', () async {
      final masterKey = randomBytes(32);
      final plaintext = utf8Bytes(
        '{"name":"secret-report.pdf","folder":"私人资料"}',
      );
      final encrypted = await encryptIndex(
        masterKey: masterKey,
        vaultId: 'vault-1',
        plaintext: plaintext,
      );
      expect(encrypted.length, plaintext.length + 12 + 16);
      expect(containsBytes(encrypted, utf8Bytes('secret-report')), isFalse);

      final decrypted = await decryptIndex(
        masterKey: masterKey,
        vaultId: 'vault-1',
        data: encrypted,
      );
      expect(decrypted, plaintext);
    });

    test('tampering is detected', () async {
      final masterKey = randomBytes(32);
      final encrypted = await encryptIndex(
        masterKey: masterKey,
        vaultId: 'vault-1',
        plaintext: utf8Bytes('{"a":1}'),
      );
      encrypted[20] ^= 0x01;
      await expectLater(
        decryptIndex(masterKey: masterKey, vaultId: 'vault-1', data: encrypted),
        throwsA(
          isA<VaultException>().having(
            (e) => e.error,
            'error',
            VaultError.corrupt,
          ),
        ),
      );
    });

    test('wrong vault id fails authentication', () async {
      final masterKey = randomBytes(32);
      final encrypted = await encryptIndex(
        masterKey: masterKey,
        vaultId: 'vault-1',
        plaintext: utf8Bytes('{}'),
      );
      await expectLater(
        decryptIndex(masterKey: masterKey, vaultId: 'vault-2', data: encrypted),
        throwsA(isA<VaultException>()),
      );
    });
  });

  group('blob cipher', () {
    const format = BlobFormat(version: 1, chunkSize: 64, padTo: 16);
    const sizes = [0, 1, 15, 16, 17, 63, 64, 65, 127, 128, 129, 1000];

    late Directory tempDir;
    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hide_files_blob_test');
    });
    tearDown(() async {
      await tempDir.delete(recursive: true);
    });

    Future<void> expectRoundtrip(int size) async {
      final content = Uint8List.fromList(
        List.generate(size, (i) => (i * 37 + 11) & 0xff),
      );
      final source = File('${tempDir.path}/source_$size');
      await source.writeAsBytes(content);

      final masterKey = randomBytes(32);
      final blob = File('${tempDir.path}/blob_$size');
      await encryptFileToBlob(
        source: source,
        target: blob,
        size: size,
        masterKey: masterKey,
        vaultId: 'vault-1',
        fileId: 'file-1',
        format: format,
      );
      expect(await blob.length(), format.blobLengthFor(size));

      final output = File('${tempDir.path}/out_$size');
      await decryptBlobToFile(
        blob: blob,
        target: output,
        size: size,
        masterKey: masterKey,
        vaultId: 'vault-1',
        fileId: 'file-1',
        format: format,
      );
      expect(await readFile(output), content);
    }

    for (final size in sizes) {
      test('roundtrip size $size', () => expectRoundtrip(size));
    }

    test('no plaintext marker leaks into the blob', () async {
      const marker = 'TOP-SECRET-MARKER-42';
      final source = File('${tempDir.path}/marker.txt');
      await source.writeAsString('$marker\n' * 100);
      final blob = File('${tempDir.path}/marker.blob');
      await encryptFileToBlob(
        source: source,
        target: blob,
        size: await source.length(),
        masterKey: randomBytes(32),
        vaultId: 'vault-1',
        fileId: 'file-1',
        format: format,
      );
      expect(containsBytes(await readFile(blob), utf8Bytes(marker)), isFalse);
    });

    test('tampered blob is rejected', () async {
      final source = File('${tempDir.path}/tamper.txt');
      await source.writeAsBytes(
        Uint8List.fromList(List.generate(200, (i) => i)),
      );
      final masterKey = randomBytes(32);
      final blob = File('${tempDir.path}/tamper.blob');
      await encryptFileToBlob(
        source: source,
        target: blob,
        size: 200,
        masterKey: masterKey,
        vaultId: 'vault-1',
        fileId: 'file-1',
        format: format,
      );
      final bytes = await readFile(blob);
      bytes[100] ^= 0x80;
      await blob.writeAsBytes(bytes);

      await expectLater(
        decryptBlobToFile(
          blob: blob,
          target: File('${tempDir.path}/tamper.out'),
          size: 200,
          masterKey: masterKey,
          vaultId: 'vault-1',
          fileId: 'file-1',
          format: format,
        ),
        throwsA(isA<VaultException>()),
      );
    });

    test('truncated blob is rejected', () async {
      final source = File('${tempDir.path}/trunc.txt');
      await source.writeAsBytes(Uint8List(300));
      final masterKey = randomBytes(32);
      final blob = File('${tempDir.path}/trunc.blob');
      await encryptFileToBlob(
        source: source,
        target: blob,
        size: 300,
        masterKey: masterKey,
        vaultId: 'vault-1',
        fileId: 'file-1',
        format: format,
      );
      final bytes = await readFile(blob);
      await blob.writeAsBytes(bytes.sublist(0, bytes.length - 10));

      await expectLater(
        decryptBlobToFile(
          blob: blob,
          target: File('${tempDir.path}/trunc.out'),
          size: 300,
          masterKey: masterKey,
          vaultId: 'vault-1',
          fileId: 'file-1',
          format: format,
        ),
        throwsA(isA<VaultException>()),
      );
    });

    test('wrong file id or vault id fails authentication', () async {
      final source = File('${tempDir.path}/ids.txt');
      await source.writeAsBytes(Uint8List(100));
      final masterKey = randomBytes(32);
      final blob = File('${tempDir.path}/ids.blob');
      await encryptFileToBlob(
        source: source,
        target: blob,
        size: 100,
        masterKey: masterKey,
        vaultId: 'vault-1',
        fileId: 'file-1',
        format: format,
      );

      for (final ids in [('vault-1', 'file-2'), ('vault-2', 'file-1')]) {
        await expectLater(
          decryptBlobToFile(
            blob: blob,
            target: File('${tempDir.path}/ids.out'),
            size: 100,
            masterKey: masterKey,
            vaultId: ids.$1,
            fileId: ids.$2,
            format: format,
          ),
          throwsA(isA<VaultException>()),
        );
      }
    });

    test('reordered chunks are rejected', () async {
      final source = File('${tempDir.path}/order.txt');
      await source.writeAsBytes(
        Uint8List.fromList(List.generate(150, (i) => i)),
      );
      final masterKey = randomBytes(32);
      final blob = File('${tempDir.path}/order.blob');
      await encryptFileToBlob(
        source: source,
        target: blob,
        size: 150,
        masterKey: masterKey,
        vaultId: 'vault-1',
        fileId: 'file-1',
        format: format,
      );

      // Chunk 0 is 64 bytes + 28 overhead; chunk 1 follows.
      final bytes = await readFile(blob);
      const chunkLen = 64 + 28;
      final chunk0 = bytes.sublist(0, chunkLen);
      final chunk1 = bytes.sublist(chunkLen, chunkLen * 2);
      final rest = bytes.sublist(chunkLen * 2);
      await blob.writeAsBytes(concatBytes([chunk1, chunk0, rest]));

      await expectLater(
        decryptBlobToFile(
          blob: blob,
          target: File('${tempDir.path}/order.out'),
          size: 150,
          masterKey: masterKey,
          vaultId: 'vault-1',
          fileId: 'file-1',
          format: format,
        ),
        throwsA(isA<VaultException>()),
      );
    });

    test('range decryption matches plaintext slices', () async {
      const size = 1000;
      final content = Uint8List.fromList(
        List.generate(size, (i) => (i * 53 + 7) & 0xff),
      );
      final source = File('${tempDir.path}/range.txt');
      await source.writeAsBytes(content);
      final masterKey = randomBytes(32);
      final blob = File('${tempDir.path}/range.blob');
      await encryptFileToBlob(
        source: source,
        target: blob,
        size: size,
        masterKey: masterKey,
        vaultId: 'vault-1',
        fileId: 'file-1',
        format: format,
      );

      Future<Uint8List> collect(int start, int end) async {
        final builder = BytesBuilder();
        await for (final chunk in decryptBlobRange(
          blob: blob,
          size: size,
          masterKey: masterKey,
          vaultId: 'vault-1',
          fileId: 'file-1',
          start: start,
          end: end,
          format: format,
        )) {
          builder.add(chunk);
        }
        return builder.takeBytes();
      }

      for (final range in [
        (0, 1),
        (0, size),
        (10, 70),
        (63, 65),
        (64, 64),
        (500, 900),
        (size - 5, size),
      ]) {
        expect(
          await collect(range.$1, range.$2),
          content.sublist(range.$1, range.$2),
          reason: 'range ${range.$1}-${range.$2}',
        );
      }

      await expectLater(
        decryptBlobRange(
          blob: blob,
          size: size,
          masterKey: masterKey,
          vaultId: 'vault-1',
          fileId: 'wrong-id',
          start: 0,
          end: 10,
          format: format,
        ).toList(),
        throwsA(isA<VaultException>()),
      );
    });
  });

  group('blob format', () {
    test('length math', () {
      const format = BlobFormat();
      expect(format.paddedSizeFor(0), 0);
      expect(format.paddedSizeFor(1), VaultConstants.padTo);
      expect(format.paddedSizeFor(VaultConstants.padTo), VaultConstants.padTo);
      expect(
        format.paddedSizeFor(VaultConstants.padTo + 1),
        VaultConstants.padTo * 2,
      );
      expect(format.blobLengthFor(1), VaultConstants.padTo + 28);
    });

    test('rejects invalid parameters', () {
      expect(
        () => BlobFormat.fromJson({'version': 1, 'chunkSize': 0, 'padTo': 16}),
        throwsA(isA<VaultException>()),
      );
      expect(
        () => BlobFormat.fromJson({'version': 1, 'chunkSize': 64, 'padTo': 48}),
        throwsA(isA<VaultException>()),
      );
    });
  });
}
