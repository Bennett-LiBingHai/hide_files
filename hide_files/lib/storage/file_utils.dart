import 'dart:io';

import '../core/errors.dart';

/// Writes [bytes] and flushes them to disk before closing.
Future<void> writeBytesFlushed(File file, List<int> bytes) async {
  final raf = await file.open(mode: FileMode.write);
  try {
    await raf.writeFrom(bytes);
    await raf.flush();
  } finally {
    await raf.close();
  }
}

/// Renames [from] to [to], retrying transient Windows sharing violations.
Future<void> renameWithRetry(
  String from,
  String to, {
  int attempts = 12,
}) async {
  Object? lastError;
  var delayMs = 20;
  for (var attempt = 0; attempt < attempts; attempt++) {
    try {
      await File(from).rename(to);
      return;
    } on FileSystemException catch (e) {
      lastError = e;
      if (attempt == attempts - 1) break;
      await Future<void>.delayed(Duration(milliseconds: delayMs));
      delayMs = (delayMs * 2).clamp(20, 500);
    }
  }
  throw ioException('无法重命名文件', lastError);
}

Future<void> deleteFileQuietly(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  } on FileSystemException {
    // Best effort: orphan sweep at next startup handles leftovers.
  }
}

Future<void> deleteDirectoryQuietly(String path) async {
  try {
    final dir = Directory(path);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  } on FileSystemException {
    // Best effort.
  }
}
