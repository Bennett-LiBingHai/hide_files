import 'dart:convert';
import 'dart:io';

import '../core/bytes.dart';
import '../core/constants.dart';
import '../domain/index_ops.dart';
import '../domain/models.dart';
import '../domain/names.dart';
import 'vault_service.dart';

/// Read-only HTTP API bound to 127.0.0.1.
///
/// Only exists while the vault is unlocked. Requires a bearer token derived
/// from the master key. No write endpoints are exposed.
class ExternalAccessServer {
  ExternalAccessServer({
    required this.service,
    required this.token,
    this.preferredPort = defaultPort,
  });

  static const int defaultPort = 51745;

  final VaultService service;
  final String token;
  final int preferredPort;

  HttpServer? _server;

  int? get port => _server?.port;
  bool get isRunning => _server != null;

  Future<void> start() async {
    if (_server != null) return;
    HttpServer server;
    try {
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        preferredPort,
        shared: false,
      );
    } on SocketException {
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
        shared: false,
      );
    }
    _server = server;
    server.listen(_handleRequest, onError: (Object _) {});
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    try {
      if (!_isAuthorized(request)) {
        await _sendJson(request, HttpStatus.unauthorized, {
          'error': 'unauthorized',
        });
        return;
      }
      if (!service.isUnlocked) {
        await _sendJson(request, HttpStatus.serviceUnavailable, {
          'error': 'vault_locked',
        });
        return;
      }
      if (request.method != 'GET' && request.method != 'HEAD') {
        await _sendJson(request, HttpStatus.methodNotAllowed, {
          'error': 'method_not_allowed',
        });
        return;
      }

      final segments = request.uri.pathSegments;
      if (segments.length == 2 &&
          segments[0] == 'v1' &&
          segments[1] == 'status') {
        await _sendJson(request, HttpStatus.ok, _statusBody());
        return;
      }
      if (segments.length == 2 &&
          segments[0] == 'v1' &&
          segments[1] == 'files') {
        await _sendFilesList(request);
        return;
      }
      if (segments.length == 3 &&
          segments[0] == 'v1' &&
          segments[1] == 'files') {
        await _sendFileMeta(request, segments[2]);
        return;
      }
      if (segments.length == 4 &&
          segments[0] == 'v1' &&
          segments[1] == 'files' &&
          segments[3] == 'content') {
        await _sendFileContent(request, segments[2]);
        return;
      }
      await _sendJson(request, HttpStatus.notFound, {'error': 'not_found'});
    } on Object {
      try {
        response.statusCode = HttpStatus.internalServerError;
        response.headers.contentType = ContentType.json;
        await response.close();
      } on Object {
        // Headers may already be sent; nothing else we can do.
      }
    }
  }

  bool _isAuthorized(HttpRequest request) {
    String? provided;
    final authorization = request.headers.value(
      HttpHeaders.authorizationHeader,
    );
    if (authorization != null &&
        authorization.toLowerCase().startsWith('bearer ')) {
      provided = authorization.substring(7).trim();
    }
    provided ??= request.headers.value('x-api-key');
    provided ??= request.uri.queryParameters['key'];
    if (provided == null || provided.isEmpty) return false;
    return constantTimeEquals(utf8Bytes(provided), utf8Bytes(token));
  }

  Map<String, Object?> _statusBody() {
    final index = service.index;
    return {
      'api': 'hidefiles',
      'apiVersion': 1,
      'unlocked': true,
      'rootId': VaultConstants.rootFolderId,
      'fileCount': index.files.length,
      'folderCount': index.folders.length,
      'port': port,
    };
  }

  Future<void> _sendFilesList(HttpRequest request) async {
    final index = service.index;
    final query = request.uri.queryParameters;
    final search = (query['search'] ?? '').trim();
    final parentId = query['parentId'] ?? VaultConstants.rootFolderId;

    final List<FolderRecord> folders;
    final List<FileRecord> files;
    if (search.isNotEmpty) {
      folders = searchFolders(index, search);
      files = searchFiles(index, search);
    } else {
      final parent = index.folderOrNull(parentId);
      if (parent == null) {
        await _sendJson(request, HttpStatus.notFound, {
          'error': 'folder_not_found',
        });
        return;
      }
      folders = index.childFolders(parentId);
      files = index.childFiles(parentId);
    }

    await _sendJson(request, HttpStatus.ok, {
      'rootId': VaultConstants.rootFolderId,
      'parentId': search.isEmpty ? parentId : null,
      'search': search.isEmpty ? null : search,
      'folders': [for (final folder in folders) _folderJson(index, folder)],
      'files': [for (final file in files) _fileJson(index, file)],
    });
  }

  Future<void> _sendFileMeta(HttpRequest request, String fileId) async {
    final index = service.index;
    final file = index.fileOrNull(fileId);
    if (file == null) {
      await _sendJson(request, HttpStatus.notFound, {
        'error': 'file_not_found',
      });
      return;
    }
    await _sendJson(request, HttpStatus.ok, _fileJson(index, file));
  }

  Future<void> _sendFileContent(HttpRequest request, String fileId) async {
    final index = service.index;
    final response = request.response;
    final file = index.fileOrNull(fileId);
    if (file == null) {
      await _sendJson(request, HttpStatus.notFound, {
        'error': 'file_not_found',
      });
      return;
    }

    final size = file.size;
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    final hasRange = rangeHeader != null && rangeHeader.trim().isNotEmpty;
    final range = hasRange ? _parseRange(rangeHeader, size) : null;
    if (hasRange && range == null) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      response.headers.set('Content-Range', 'bytes */$size');
      await response.close();
      return;
    }

    final start = range?.start ?? 0;
    final end = range?.end ?? size;
    final length = end - start;

    response.statusCode = range != null
        ? HttpStatus.partialContent
        : HttpStatus.ok;
    response.headers.contentType = ContentType.parse(
      _contentTypeFor(file.name),
    );
    response.headers.set('Accept-Ranges', 'bytes');
    response.headers.set('Cache-Control', 'no-store');
    response.headers.set('X-Content-Type-Options', 'nosniff');
    if (range != null) {
      response.headers.set('Content-Range', 'bytes $start-${end - 1}/$size');
    }
    response.contentLength = length;

    if (request.method == 'HEAD' || length == 0) {
      await response.close();
      return;
    }

    try {
      await for (final chunk in service.streamFileRange(fileId, start, end)) {
        response.add(chunk);
      }
      await response.close();
    } on Object {
      try {
        await response.close();
      } on Object {
        // Client disconnected mid-stream.
      }
    }
  }

  Map<String, Object?> _folderJson(VaultIndex index, FolderRecord folder) => {
    'id': folder.id,
    'type': 'folder',
    'name': folder.name,
    'parentId': folder.parentId,
    'path': index.folderPathDisplay(folder.id),
    'updatedAt': folder.updatedAt.toIso8601String(),
  };

  Map<String, Object?> _fileJson(VaultIndex index, FileRecord file) => {
    'id': file.id,
    'type': 'file',
    'name': file.name,
    'parentId': file.parentId,
    'size': file.size,
    'modifiedAt': file.modifiedAt.toIso8601String(),
    'path': index.folderPathDisplay(file.parentId),
  };

  Future<void> _sendJson(HttpRequest request, int status, Object body) async {
    final response = request.response;
    final bytes = utf8.encode(jsonEncode(body));
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.headers.set('Cache-Control', 'no-store');
    response.headers.set('X-Content-Type-Options', 'nosniff');
    response.contentLength = bytes.length;
    if (request.method != 'HEAD') {
      response.add(bytes);
    }
    await response.close();
  }

  _ByteRange? _parseRange(String header, int size) {
    final value = header.trim().toLowerCase();
    if (!value.startsWith('bytes=')) return null;
    final spec = value.substring(6).trim();
    if (spec.contains(',') || spec.isEmpty || size == 0) return null;
    final dash = spec.indexOf('-');
    if (dash < 0) return null;
    final startText = spec.substring(0, dash).trim();
    final endText = spec.substring(dash + 1).trim();

    if (startText.isEmpty) {
      final suffix = int.tryParse(endText);
      if (suffix == null || suffix <= 0) return null;
      final start = suffix >= size ? 0 : size - suffix;
      return _ByteRange(start, size);
    }

    final start = int.tryParse(startText);
    if (start == null || start < 0 || start >= size) return null;
    if (endText.isEmpty) return _ByteRange(start, size);
    final endInclusive = int.tryParse(endText);
    if (endInclusive == null || endInclusive < start) return null;
    final end = endInclusive + 1 >= size ? size : endInclusive + 1;
    return _ByteRange(start, end);
  }

  static String _contentTypeFor(String name) {
    return switch (extensionOf(name)) {
      '.mp4' || '.m4v' => 'video/mp4',
      '.mkv' => 'video/x-matroska',
      '.webm' => 'video/webm',
      '.mov' => 'video/quicktime',
      '.avi' => 'video/x-msvideo',
      '.mp3' => 'audio/mpeg',
      '.wav' => 'audio/wav',
      '.flac' => 'audio/flac',
      '.m4a' => 'audio/mp4',
      '.aac' => 'audio/aac',
      '.ogg' => 'audio/ogg',
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.gif' => 'image/gif',
      '.webp' => 'image/webp',
      '.bmp' => 'image/bmp',
      '.svg' => 'image/svg+xml',
      '.pdf' => 'application/pdf',
      '.txt' ||
      '.md' ||
      '.log' ||
      '.ini' ||
      '.cfg' => 'text/plain; charset=utf-8',
      '.json' => 'application/json; charset=utf-8',
      '.html' || '.htm' => 'text/html; charset=utf-8',
      _ => 'application/octet-stream',
    };
  }
}

class _ByteRange {
  const _ByteRange(this.start, this.end);

  /// Inclusive start offset.
  final int start;

  /// Exclusive end offset.
  final int end;
}
