import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/bytes.dart';
import '../domain/names.dart';
import 'file_utils.dart';
import 'windows_native.dart';

/// Owns plaintext copies of files while they are opened by other applications.
///
/// Every session gets its own directory under `%TEMP%\HideFiles\<sessionId>`.
/// Cleanup is best effort: a viewer holding a file can block deletion, in which
/// case the leftover is removed on the next startup.
class TempManager {
  TempManager._(this.sessionDir);

  static const String _baseName = 'HideFiles';

  final Directory sessionDir;
  final Set<String> _createdFiles = {};

  static Future<TempManager> create() async {
    final base = Directory(p.join(Directory.systemTemp.path, _baseName));
    await base.create(recursive: true);
    applyHiddenSystemAttributes(base.path);
    final session = Directory(p.join(base.path, randomHexId()));
    await session.create(recursive: true);
    applyHiddenSystemAttributes(session.path);
    return TempManager._(session);
  }

  /// Reserves a unique path with the original file name inside the session.
  Future<String> reservePath(String originalName) async {
    final safe = truncateForTempPath(originalName);
    final dir = Directory(p.join(sessionDir.path, randomHexId()));
    await dir.create(recursive: true);
    final path = p.join(dir.path, safe);
    _createdFiles.add(path);
    return path;
  }

  void track(String path) => _createdFiles.add(path);

  Future<void> deleteAll() async {
    for (final path in _createdFiles.toList()) {
      await deleteFileQuietly(path);
    }
    await deleteDirectoryQuietly(sessionDir.path);
    _createdFiles.clear();
  }

  /// Removes temp sessions left behind by earlier crashes.
  static Future<void> cleanupStaleSessions() async {
    final base = Directory(p.join(Directory.systemTemp.path, _baseName));
    if (!await base.exists()) return;
    await for (final entity in base.list(followLinks: false)) {
      if (entity is Directory) {
        await deleteDirectoryQuietly(entity.path);
      }
    }
  }
}
