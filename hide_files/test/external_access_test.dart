import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hide_files/core/bytes.dart';
import 'package:hide_files/core/constants.dart';
import 'package:hide_files/crypto/kdf.dart';
import 'package:hide_files/services/external_access_server.dart';
import 'package:hide_files/services/vault_service.dart';
import 'package:hide_files/storage/vault_paths.dart';
import 'package:path/path.dart' as p;

KdfParams fastKdf() => KdfParams(
  salt: randomBytes(16),
  memoryKiB: 1024,
  iterations: 1,
  parallelism: 1,
  hashLength: 32,
);

void main() {
  const contentSize = 1500000;

  late Directory tempDir;
  late VaultService service;
  late ExternalAccessServer server;
  late HttpClient client;
  late String token;
  late String fileId;
  late Uint8List content;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('hide_files_api_test');
    service = VaultService(
      paths: VaultPaths.atBase(tempDir.path),
      kdfFactory: fastKdf,
    );
    await service.initialize();
    await service.createVault(password: 'password123');

    content = Uint8List.fromList(
      List.generate(contentSize, (i) => (i * 31 + 5) & 0xff),
    );
    final source = File(p.join(tempDir.path, 'movie.mp4'));
    await source.writeAsBytes(content);
    final outcome = await service.importFiles(
      sourcePaths: [source.path],
      parentId: VaultConstants.rootFolderId,
    );
    fileId = outcome.imported.single.id;

    token = service.externalAccessToken!;
    server = ExternalAccessServer(
      service: service,
      token: token,
      preferredPort: 0,
    );
    await server.start();
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await server.stop();
    try {
      await service.lock();
    } on Object {
      // Already locked.
    }
    await tempDir.delete(recursive: true);
  });

  Future<HttpClientResponse> request(
    String path, {
    String? authToken,
    String method = 'GET',
    Map<String, String> headers = const {},
  }) async {
    final request = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:${server.port}$path'),
    );
    if (authToken != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $authToken');
    }
    headers.forEach(request.headers.set);
    return request.close();
  }

  Future<Uint8List> readBody(HttpClientResponse response) async {
    final builder = BytesBuilder();
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  test('rejects missing and wrong tokens', () async {
    var response = await request('/v1/status');
    expect(response.statusCode, HttpStatus.unauthorized);
    await readBody(response);

    response = await request('/v1/status', authToken: 'not-the-key');
    expect(response.statusCode, HttpStatus.unauthorized);
    await readBody(response);
  });

  test('reports status and lists files with folder metadata', () async {
    final statusResponse = await request('/v1/status', authToken: token);
    expect(statusResponse.statusCode, HttpStatus.ok);
    final status = jsonDecode(
      utf8.decode(await readBody(statusResponse)),
    ) as Map<String, Object?>;
    expect(status['unlocked'], isTrue);
    expect(status['fileCount'], 1);

    final listResponse = await request(
      '/v1/files?parentId=${VaultConstants.rootFolderId}',
      authToken: token,
    );
    expect(listResponse.statusCode, HttpStatus.ok);
    final list = jsonDecode(
      utf8.decode(await readBody(listResponse)),
    ) as Map<String, Object?>;
    final files = list['files']! as List<Object?>;
    expect(files, hasLength(1));
    final file = files.single! as Map<String, Object?>;
    expect(file['id'], fileId);
    expect(file['name'], 'movie.mp4');
    expect(file['size'], contentSize);
    expect(file['type'], 'file');
  });

  test('accepts the key as a query parameter', () async {
    final response = await request('/v1/files?key=$token');
    expect(response.statusCode, HttpStatus.ok);
    await readBody(response);
  });

  test('serves file metadata', () async {
    final response = await request('/v1/files/$fileId', authToken: token);
    expect(response.statusCode, HttpStatus.ok);
    final body = jsonDecode(
      utf8.decode(await readBody(response)),
    ) as Map<String, Object?>;
    expect(body['name'], 'movie.mp4');
    expect(body['size'], contentSize);
  });

  test('streams the full file with a media content type', () async {
    final response = await request(
      '/v1/files/$fileId/content',
      authToken: token,
    );
    expect(response.statusCode, HttpStatus.ok);
    expect(response.headers.contentType?.mimeType, 'video/mp4');
    expect(response.headers.value('accept-ranges'), 'bytes');
    expect(await readBody(response), content);
  });

  test('supports byte ranges across chunk boundaries', () async {
    for (final range in [
      (100, 199),
      (1048500, 1048700),
      (contentSize - 1024, contentSize - 1),
    ]) {
      final response = await request(
        '/v1/files/$fileId/content',
        authToken: token,
        headers: {'Range': 'bytes=${range.$1}-${range.$2}'},
      );
      expect(response.statusCode, HttpStatus.partialContent);
      expect(
        response.headers.value('content-range'),
        'bytes ${range.$1}-${range.$2}/$contentSize',
      );
      expect(await readBody(response), content.sublist(range.$1, range.$2 + 1));
    }
  });

  test('supports open-ended and suffix ranges', () async {
    var response = await request(
      '/v1/files/$fileId/content',
      authToken: token,
      headers: {'Range': 'bytes=${contentSize - 10}-'},
    );
    expect(response.statusCode, HttpStatus.partialContent);
    expect(await readBody(response), content.sublist(contentSize - 10));

    response = await request(
      '/v1/files/$fileId/content',
      authToken: token,
      headers: {'Range': 'bytes=-1000'},
    );
    expect(response.statusCode, HttpStatus.partialContent);
    expect(await readBody(response), content.sublist(contentSize - 1000));
  });

  test('answers HEAD without a body', () async {
    final response = await request(
      '/v1/files/$fileId/content',
      authToken: token,
      method: 'HEAD',
    );
    expect(response.statusCode, HttpStatus.ok);
    expect(response.contentLength, contentSize);
    expect(await readBody(response), isEmpty);
  });

  test('returns 416 for an unsatisfiable range', () async {
    final response = await request(
      '/v1/files/$fileId/content',
      authToken: token,
      headers: {'Range': 'bytes=99999999-'},
    );
    expect(response.statusCode, HttpStatus.requestedRangeNotSatisfiable);
    expect(response.headers.value('content-range'), 'bytes */$contentSize');
    await readBody(response);
  });

  test('returns 404 for unknown files and folders', () async {
    var response = await request(
      '/v1/files/${'a' * 32}/content',
      authToken: token,
    );
    expect(response.statusCode, HttpStatus.notFound);
    await readBody(response);

    response = await request(
      '/v1/files?parentId=${'b' * 32}',
      authToken: token,
    );
    expect(response.statusCode, HttpStatus.notFound);
    await readBody(response);
  });

  test('rejects write methods', () async {
    final response = await request(
      '/v1/files/$fileId/content',
      authToken: token,
      method: 'POST',
    );
    expect(response.statusCode, HttpStatus.methodNotAllowed);
    await readBody(response);
  });

  test('fails closed when the vault is locked', () async {
    await service.lock();
    final response = await request('/v1/status', authToken: token);
    expect(response.statusCode, HttpStatus.serviceUnavailable);
    final body = jsonDecode(
      utf8.decode(await readBody(response)),
    ) as Map<String, Object?>;
    expect(body['error'], 'vault_locked');
  });
}
