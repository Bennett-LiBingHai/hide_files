import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../core/bytes.dart';
import '../core/constants.dart';
import '../core/errors.dart';
import 'aead.dart';

/// Chunk layout parameters persisted inside the encrypted index.
class BlobFormat {
  const BlobFormat({
    this.version = 1,
    this.chunkSize = VaultConstants.chunkSize,
    this.padTo = VaultConstants.padTo,
  });

  final int version;
  final int chunkSize;
  final int padTo;

  int paddedSizeFor(int size) {
    if (size == 0) return 0;
    return ((size + padTo - 1) ~/ padTo) * padTo;
  }

  int chunkCountFor(int size) {
    final padded = paddedSizeFor(size);
    if (padded == 0) return 0;
    return (padded + chunkSize - 1) ~/ chunkSize;
  }

  /// Exact byte length of the encrypted blob for a plaintext of [size].
  int blobLengthFor(int size) =>
      paddedSizeFor(size) +
      chunkCountFor(size) *
          (VaultConstants.nonceLength + VaultConstants.tagLength);

  Map<String, Object?> toJson() => {
    'version': version,
    'chunkSize': chunkSize,
    'padTo': padTo,
  };

  static BlobFormat fromJson(Map<String, Object?> json) {
    final version = json['version'];
    final chunkSize = json['chunkSize'];
    final padTo = json['padTo'];
    if (version is! int || chunkSize is! int || padTo is! int) {
      throw corruptVaultException('保险库分块参数无效');
    }
    if (chunkSize <= 0 ||
        chunkSize > VaultConstants.maxChunkSize ||
        padTo <= 0 ||
        padTo > chunkSize ||
        chunkSize % padTo != 0) {
      throw corruptVaultException('保险库分块参数无效');
    }
    return BlobFormat(version: version, chunkSize: chunkSize, padTo: padTo);
  }
}

List<int> blobChunkAad(String vaultId, String fileId, int chunkIndex) =>
    utf8Bytes('${VaultConstants.blobAadPrefix}$vaultId|$fileId|$chunkIndex');

/// Encrypts exactly [size] bytes from [source] into [target].
///
/// Plaintext is read in chunks, the final chunk is zero-padded to the padding
/// boundary, and every chunk is sealed independently with AES-256-GCM.
Future<void> encryptFileToBlob({
  required File source,
  required File target,
  required int size,
  required Uint8List masterKey,
  required String vaultId,
  required String fileId,
  BlobFormat format = const BlobFormat(),
  void Function(int processedBytes)? onProgress,
}) async {
  if (size < 0) {
    throw ArgumentError.value(size, 'size');
  }
  final secretKey = secretKeyFrom(masterKey);
  final paddedSize = format.paddedSizeFor(size);
  final expectedLength = format.blobLengthFor(size);

  final sourceRaf = await source.open(mode: FileMode.read);
  RandomAccessFile? targetRaf;
  try {
    targetRaf = await target.open(mode: FileMode.write);
    var remaining = size;
    var paddedRemaining = paddedSize;
    var chunkIndex = 0;
    var processed = 0;

    while (paddedRemaining > 0) {
      final plainLength = min(format.chunkSize, paddedRemaining);
      final chunk = Uint8List(plainLength);
      final toRead = min(plainLength, remaining);
      var filled = 0;
      while (filled < toRead) {
        final read = await sourceRaf.read(toRead - filled);
        if (read.isEmpty) {
          throw ioException('源文件在导入过程中被修改，导入已中止');
        }
        chunk.setRange(filled, filled + read.length, read);
        filled += read.length;
      }
      remaining -= toRead;
      paddedRemaining -= plainLength;

      final nonce = randomBytes(VaultConstants.nonceLength);
      final box = await encryptAead(
        secretKey: secretKey,
        plaintext: chunk,
        nonce: nonce,
        aad: blobChunkAad(vaultId, fileId, chunkIndex),
      );
      await targetRaf.writeFrom(nonce);
      await targetRaf.writeFrom(box.cipherText);
      await targetRaf.writeFrom(box.mac.bytes);

      processed += toRead;
      onProgress?.call(processed);
      chunkIndex++;
    }

    await targetRaf.flush();
    final written = await targetRaf.length();
    if (written != expectedLength) {
      throw ioException('写入保险库文件块失败（长度不一致）');
    }
  } finally {
    await sourceRaf.close();
    await targetRaf?.close();
  }
}

/// Decrypts one blob into [target], restoring the original [size] bytes.
Future<void> decryptBlobToFile({
  required File blob,
  required File target,
  required int size,
  required Uint8List masterKey,
  required String vaultId,
  required String fileId,
  BlobFormat format = const BlobFormat(),
  void Function(int processedBytes)? onProgress,
}) async {
  final expectedLength = format.blobLengthFor(size);
  final actualLength = await blob.length();
  if (actualLength != expectedLength) {
    throw corruptVaultException('文件块长度无效，数据可能已损坏');
  }

  final secretKey = secretKeyFrom(masterKey);
  final sourceRaf = await blob.open(mode: FileMode.read);
  RandomAccessFile? targetRaf;
  try {
    targetRaf = await target.open(mode: FileMode.write);
    var remaining = size;
    var paddedRemaining = format.paddedSizeFor(size);
    var chunkIndex = 0;
    var processed = 0;

    while (paddedRemaining > 0) {
      final plainLength = min(format.chunkSize, paddedRemaining);
      final nonce = await _readExactly(
        sourceRaf,
        VaultConstants.nonceLength,
        corrupted: true,
      );
      final cipherText = await _readExactly(
        sourceRaf,
        plainLength,
        corrupted: true,
      );
      final mac = await _readExactly(
        sourceRaf,
        VaultConstants.tagLength,
        corrupted: true,
      );

      final Uint8List clear;
      try {
        clear = await decryptAead(
          secretKey: secretKey,
          cipherText: cipherText,
          nonce: nonce,
          mac: mac,
          aad: blobChunkAad(vaultId, fileId, chunkIndex),
        );
      } on SecretBoxAuthenticationError catch (e) {
        throw corruptVaultException('文件块校验失败，数据可能已损坏', e);
      }

      final outLength = min(plainLength, remaining);
      if (outLength > 0) {
        await targetRaf.writeFrom(
          outLength == clear.length
              ? clear
              : Uint8List.sublistView(clear, 0, outLength),
        );
      }
      remaining -= outLength;
      paddedRemaining -= plainLength;
      processed += outLength;
      onProgress?.call(processed);
      chunkIndex++;
    }

    await targetRaf.flush();
  } finally {
    await sourceRaf.close();
    await targetRaf?.close();
  }
}

/// Decrypts the plaintext range `[start, end)` and yields it incrementally.
///
/// Only the chunks intersecting the range are decrypted, so large media files
/// can be streamed with HTTP Range requests without reading the whole blob.
Stream<Uint8List> decryptBlobRange({
  required File blob,
  required int size,
  required Uint8List masterKey,
  required String vaultId,
  required String fileId,
  required int start,
  required int end,
  BlobFormat format = const BlobFormat(),
}) async* {
  if (start < 0 || end < start || end > size) {
    throw RangeError('无效的读取范围');
  }
  if (start == end) return;
  if (await blob.length() != format.blobLengthFor(size)) {
    throw corruptVaultException('文件块长度无效，数据可能已损坏');
  }

  final secretKey = secretKeyFrom(masterKey);
  final sourceRaf = await blob.open(mode: FileMode.read);
  try {
    final chunkCount = format.chunkCountFor(size);
    final lastChunkIndex = chunkCount - 1;
    const overhead = VaultConstants.nonceLength + VaultConstants.tagLength;
    final paddedSize = format.paddedSizeFor(size);
    final firstChunk = start ~/ format.chunkSize;
    final lastChunk = (end - 1) ~/ format.chunkSize;

    for (var chunkIndex = firstChunk; chunkIndex <= lastChunk; chunkIndex++) {
      final chunkStart = chunkIndex * format.chunkSize;
      final plainLength = chunkIndex == lastChunkIndex
          ? paddedSize - chunkStart
          : format.chunkSize;
      // Every chunk before the last one is full size, so its offset is exact.
      final offset = chunkIndex * (format.chunkSize + overhead);
      await sourceRaf.setPosition(offset);
      final nonce = await _readExactly(
        sourceRaf,
        VaultConstants.nonceLength,
        corrupted: true,
      );
      final cipherText = await _readExactly(
        sourceRaf,
        plainLength,
        corrupted: true,
      );
      final mac = await _readExactly(
        sourceRaf,
        VaultConstants.tagLength,
        corrupted: true,
      );

      final Uint8List clear;
      try {
        clear = await decryptAead(
          secretKey: secretKey,
          cipherText: cipherText,
          nonce: nonce,
          mac: mac,
          aad: blobChunkAad(vaultId, fileId, chunkIndex),
        );
      } on SecretBoxAuthenticationError catch (e) {
        throw corruptVaultException('文件块校验失败，数据可能已损坏', e);
      }

      final sliceStart = max(start, chunkStart) - chunkStart;
      final sliceEnd = min(end, chunkStart + plainLength) - chunkStart;
      final clampedEnd = min(sliceEnd, size - chunkStart);
      if (clampedEnd > sliceStart) {
        yield Uint8List.fromList(clear.sublist(sliceStart, clampedEnd));
      }
    }
  } finally {
    await sourceRaf.close();
  }
}

Future<Uint8List> _readExactly(
  RandomAccessFile raf,
  int length, {
  required bool corrupted,
}) async {
  final buffer = Uint8List(length);
  var filled = 0;
  while (filled < length) {
    final read = await raf.read(length - filled);
    if (read.isEmpty) {
      if (corrupted) {
        throw corruptVaultException('文件块数据不完整，数据可能已损坏');
      }
      throw ioException('读取文件块失败');
    }
    buffer.setRange(filled, filled + read.length, read);
    filled += read.length;
  }
  return buffer;
}
