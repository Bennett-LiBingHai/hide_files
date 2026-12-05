import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:hide_files/core/bytes.dart';
import 'package:hide_files/core/constants.dart';
import 'package:hide_files/core/errors.dart';
import 'package:hide_files/crypto/kdf.dart';
import 'package:hide_files/domain/models.dart';
import 'package:hide_files/services/vault_service.dart';
import 'package:hide_files/state/vault_controller.dart';
import 'package:hide_files/storage/vault_locator.dart';
import 'package:hide_files/storage/vault_paths.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

KdfParams fastKdf() => KdfParams(
  salt: randomBytes(16),
  memoryKiB: 1024,
  iterations: 1,
  parallelism: 1,
  hashLength: 32,
);

VaultService createService(String baseDir) =>
    VaultService(paths: VaultPaths.atBase(baseDir), kdfFactory: fastKdf);

VaultController createController(
  String baseDir, {
  Duration autoLockTick = const Duration(hours: 1),
}) {
  return VaultController(
    locator: VaultLocator(
      configPath: p.join(baseDir, 'locator', 'location.json'),
      defaultBaseDir: baseDir,
    ),
    serviceFactory: (paths) => VaultService(paths: paths, kdfFactory: fastKdf),
    autoLockTick: autoLockTick,
  );
}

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

bool hasHiddenSystemAttributes(String path) {
  final pcw = path.toPcwstr();
  try {
    final attrs = GetFileAttributes(pcw).value;
    return attrs & FILE_ATTRIBUTE_HIDDEN != 0 &&
        attrs & FILE_ATTRIBUTE_SYSTEM != 0;
  } finally {
    free(pcw);
  }
}

void main() {
  late Directory tempDir;
  late String sourceDir;
  late VaultService service;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('hide_files_service_test');
    sourceDir = p.join(tempDir.path, 'sources');
    await Directory(sourceDir).create(recursive: true);
    service = createService(tempDir.path);
    await service.initialize();
  });

  tearDown(() async {
    try {
      await service.lock();
    } on Object {
      // Already locked.
    }
    await tempDir.delete(recursive: true);
  });

  Future<File> writeSource(String name, List<int> content) async {
    final file = File(p.join(sourceDir, name));
    await file.writeAsBytes(content);
    return file;
  }

  group('vault lifecycle', () {
    test('create, persist and unlock', () async {
      await service.createVault(password: 'correct horse');
      expect(service.isUnlocked, isTrue);
      expect(File(service.paths.metaPath).existsSync(), isTrue);
      expect(File(service.paths.indexPath).existsSync(), isTrue);
      expect(service.index.rootFolder.name, '保险库');

      final reopened = createService(tempDir.path);
      await reopened.initialize();
      expect(reopened.isUnlocked, isFalse);
      expect(reopened.meta, isNotNull);

      await expectLater(
        reopened.unlock('wrong password'),
        throwsA(
          isA<VaultException>().having(
            (e) => e.error,
            'error',
            VaultError.wrongPassword,
          ),
        ),
      );
      expect(reopened.isUnlocked, isFalse);

      await reopened.unlock('correct horse');
      expect(reopened.isUnlocked, isTrue);
      await reopened.lock();
      expect(reopened.isUnlocked, isFalse);
    });

    test('rejects short passwords and duplicate setup', () async {
      await expectLater(
        service.createVault(password: 'short'),
        throwsA(isA<VaultException>()),
      );
      await service.createVault(password: 'password123');
      await expectLater(
        createService(tempDir.path).createVault(password: 'password123'),
        throwsA(isA<VaultException>()),
      );
    });

    test(
      'password change revokes the old password without re-encrypting',
      () async {
        await service.createVault(password: 'password123');
        final source = await writeSource('doc.txt', utf8Bytes('hello vault'));
        await service.importFiles(
          sourcePaths: [source.path],
          parentId: VaultConstants.rootFolderId,
        );

        await service.changePassword(
          currentPassword: 'password123',
          newPassword: 'new-password-456',
        );
        await service.lock();

        final reopened = createService(tempDir.path);
        await reopened.initialize();
        await expectLater(
          reopened.unlock('password123'),
          throwsA(
            isA<VaultException>().having(
              (e) => e.error,
              'error',
              VaultError.wrongPassword,
            ),
          ),
        );
        await reopened.unlock('new-password-456');
        expect(reopened.index.files, hasLength(1));

        final exported = p.join(tempDir.path, 'export', 'doc.txt');
        await Directory(p.dirname(exported)).create(recursive: true);
        await reopened.exportFile(
          fileId: reopened.index.files.single.id,
          targetPath: exported,
        );
        expect(await File(exported).readAsBytes(), utf8Bytes('hello vault'));
        await reopened.lock();
      },
    );

    test('rejects a wrong current password when changing', () async {
      await service.createVault(password: 'password123');
      await expectLater(
        service.changePassword(
          currentPassword: 'not-the-password',
          newPassword: 'another-password',
        ),
        throwsA(isA<VaultException>()),
      );
    });
  });

  group('index recovery', () {
    test('recovers from an interrupted save via index.bin.bak', () async {
      await service.createVault(password: 'password123');
      final source = await writeSource('keep.txt', utf8Bytes('keep me'));
      await service.importFiles(
        sourcePaths: [source.path],
        parentId: VaultConstants.rootFolderId,
      );

      // Simulate a crash after the old index was moved to the backup.
      await File(service.paths.indexPath).rename(service.paths.indexBackupPath);
      await service.lock();

      final reopened = createService(tempDir.path);
      await reopened.initialize();
      await reopened.unlock('password123');
      expect(reopened.index.files, hasLength(1));
      expect(reopened.index.files.single.name, 'keep.txt');
      expect(File(service.paths.indexPath).existsSync(), isTrue);
      expect(File(service.paths.indexBackupPath).existsSync(), isFalse);
      await reopened.lock();
    });

    test('reports corruption when both copies are invalid', () async {
      await service.createVault(password: 'password123');
      await service.lock();
      final indexFile = File(service.paths.indexPath);
      final bytes = await indexFile.readAsBytes();
      bytes[bytes.length - 1] ^= 0xff;
      await indexFile.writeAsBytes(bytes);

      final reopened = createService(tempDir.path);
      await reopened.initialize();
      await expectLater(
        reopened.unlock('password123'),
        throwsA(
          isA<VaultException>().having(
            (e) => e.error,
            'error',
            VaultError.corrupt,
          ),
        ),
      );
    });
  });

  group('files', () {
    test('import, export and delete roundtrip', () async {
      await service.createVault(password: 'password123');
      final content = utf8Bytes('TOP-SECRET-CONTENT-${'A' * 200000}');
      final source = await writeSource('secret-doc.txt', content);
      final folder = await service.createFolder(
        parentId: VaultConstants.rootFolderId,
        name: 'Docs',
      );

      final outcome = await service.importFiles(
        sourcePaths: [source.path],
        parentId: folder.id,
      );
      expect(outcome.failures, isEmpty);
      expect(outcome.imported, hasLength(1));
      final record = outcome.imported.single;
      expect(record.name, 'secret-doc.txt');
      expect(record.parentId, folder.id);
      expect(record.size, content.length);
      expect(
        record.paddedSize,
        service.index.blobFormat.paddedSizeFor(content.length),
      );
      expect(
        File(service.paths.blobPath(record.id)).lengthSync(),
        service.index.blobFormat.blobLengthFor(content.length),
      );

      final exported = p.join(tempDir.path, 'export', 'secret-doc.txt');
      await Directory(p.dirname(exported)).create(recursive: true);
      await service.exportFile(fileId: record.id, targetPath: exported);
      expect(await File(exported).readAsBytes(), content);

      await service.deleteFiles([record.id]);
      expect(service.index.files, isEmpty);
      expect(File(service.paths.blobPath(record.id)).existsSync(), isFalse);
    });

    test('delete-source only happens after the index is committed', () async {
      await service.createVault(password: 'password123');
      final source = await writeSource('move-me.txt', utf8Bytes('data'));
      final outcome = await service.importFiles(
        sourcePaths: [source.path],
        parentId: VaultConstants.rootFolderId,
        deleteSource: true,
      );
      expect(outcome.imported, hasLength(1));
      expect(outcome.deleteFailures, isEmpty);
      expect(await source.exists(), isFalse);
      expect(service.index.files, hasLength(1));
    });

    test('auto-renames sibling conflicts', () async {
      await service.createVault(password: 'password123');
      final a = await writeSource('report.txt', utf8Bytes('one'));
      final b = File(p.join(sourceDir, 'sub', 'report.txt'));
      await b.parent.create();
      await b.writeAsBytes(utf8Bytes('two'));

      final outcome = await service.importFiles(
        sourcePaths: [a.path, b.path],
        parentId: VaultConstants.rootFolderId,
      );
      final names = outcome.imported.map((file) => file.name).toList();
      expect(names, containsAll(['report.txt', 'report (2).txt']));
    });

    test('missing sources are reported without aborting the batch', () async {
      await service.createVault(password: 'password123');
      final good = await writeSource('good.txt', utf8Bytes('ok'));
      final outcome = await service.importFiles(
        sourcePaths: [p.join(sourceDir, 'missing.txt'), good.path],
        parentId: VaultConstants.rootFolderId,
      );
      expect(outcome.failures, hasLength(1));
      expect(outcome.imported, hasLength(1));
      expect(service.index.files, hasLength(1));
    });

    test('refuses to export into the vault directory', () async {
      await service.createVault(password: 'password123');
      final source = await writeSource('x.txt', utf8Bytes('x'));
      final outcome = await service.importFiles(
        sourcePaths: [source.path],
        parentId: VaultConstants.rootFolderId,
      );
      await expectLater(
        service.exportFile(
          fileId: outcome.imported.single.id,
          targetPath: p.join(service.paths.vaultDir, 'leak.txt'),
        ),
        throwsA(isA<VaultException>()),
      );
    });

    test('decrypts a copy into the temp session for opening', () async {
      await service.createVault(password: 'password123');
      final source = await writeSource('open.txt', utf8Bytes('open me'));
      final outcome = await service.importFiles(
        sourcePaths: [source.path],
        parentId: VaultConstants.rootFolderId,
      );
      final temp = await service.prepareOpenInTemp(outcome.imported.single.id);
      expect(await temp.readAsBytes(), utf8Bytes('open me'));
      expect(await temp.exists(), isTrue);
    });
  });

  group('directory import', () {
    test('imports nested directories, empty folders and files', () async {
      await service.createVault(password: 'password123');
      final tree = Directory(p.join(tempDir.path, 'sourceTree'));
      await Directory(p.join(tree.path, 'folderA', 'nested'))
          .create(recursive: true);
      await Directory(p.join(tree.path, 'folderA', 'empty')).create();
      await File(p.join(tree.path, 'root.txt')).writeAsString('root');
      await File(p.join(tree.path, 'folderA', 'a.txt')).writeAsString('A');
      await File(p.join(tree.path, 'folderA', 'nested', 'b.txt'))
          .writeAsString('BB');

      final outcome = await service.importEntries(
        sourcePaths: [tree.path],
        parentId: VaultConstants.rootFolderId,
      );
      expect(outcome.failures, isEmpty);
      expect(outcome.importedFolders, 4);
      expect(outcome.imported, hasLength(3));

      final index = service.index;
      final top = index
          .childFolders(VaultConstants.rootFolderId)
          .firstWhere((folder) => folder.name == 'sourceTree');
      final folderA = index
          .childFolders(top.id)
          .firstWhere((folder) => folder.name == 'folderA');
      expect(
        index.childFolders(folderA.id).map((folder) => folder.name),
        containsAll(['empty', 'nested']),
      );
      expect(index.childFiles(top.id).single.name, 'root.txt');
      expect(index.childFiles(folderA.id).single.name, 'a.txt');

      final nested = index
          .childFolders(folderA.id)
          .firstWhere((folder) => folder.name == 'nested');
      final nestedFile = index.childFiles(nested.id).single;
      final exported = p.join(tempDir.path, 'export', 'b.txt');
      await Directory(p.dirname(exported)).create(recursive: true);
      await service.exportFile(fileId: nestedFile.id, targetPath: exported);
      expect(await File(exported).readAsString(), 'BB');
    });

    test(
      'auto-renames conflicting folders and can delete the source',
      () async {
        await service.createVault(password: 'password123');
        await service.createFolder(
          parentId: VaultConstants.rootFolderId,
          name: 'sourceTree',
        );
        final tree = Directory(p.join(tempDir.path, 'sourceTree'));
        await tree.create(recursive: true);
        await File(p.join(tree.path, 'one.txt')).writeAsString('1');

        final outcome = await service.importEntries(
          sourcePaths: [tree.path],
          parentId: VaultConstants.rootFolderId,
          deleteSource: true,
        );
        expect(outcome.failures, isEmpty);
        expect(outcome.importedFolders, 1);
        expect(outcome.imported, hasLength(1));
        expect(outcome.deleteFailures, isEmpty);

        final names = service.index
            .childFolders(VaultConstants.rootFolderId)
            .map((folder) => folder.name)
            .toList();
        expect(names, containsAll(['sourceTree', 'sourceTree (2)']));
        expect(await tree.exists(), isFalse);
      },
    );

    test('rejects importing the vault directory itself', () async {
      await service.createVault(password: 'password123');
      final outcome = await service.importEntries(
        sourcePaths: [service.paths.vaultDir],
        parentId: VaultConstants.rootFolderId,
      );
      expect(outcome.imported, isEmpty);
      expect(outcome.importedFolders, 0);
      expect(outcome.failures, isNotEmpty);
    });

    test('rejects empty, relative and shell-namespace paths', () async {
      await service.createVault(password: 'password123');
      final outcome = await service.importEntries(
        sourcePaths: [
          '',
          'relative/folder',
          '::{20D04FE0-3AEA-1069-A2D8-08002B30309D}\\Phone',
        ],
        parentId: VaultConstants.rootFolderId,
      );
      expect(outcome.imported, isEmpty);
      expect(outcome.importedFolders, 0);
      expect(outcome.failures, hasLength(3));
    });
  });

  group('folders', () {
    test('create with unique names and rename', () async {
      await service.createVault(password: 'password123');
      final first = await service.createFolder(
        parentId: VaultConstants.rootFolderId,
        name: 'Docs',
      );
      final second = await service.createFolder(
        parentId: VaultConstants.rootFolderId,
        name: 'docs',
      );
      expect(first.name, 'Docs');
      expect(second.name, 'docs (2)');

      await service.renameFolder(second.id, 'docs');
      expect(service.index.folderById(second.id).name, 'docs (2)');
    });

    test('move prevents cycles', () async {
      await service.createVault(password: 'password123');
      final parent = await service.createFolder(
        parentId: VaultConstants.rootFolderId,
        name: 'Parent',
      );
      final child = await service.createFolder(
        parentId: parent.id,
        name: 'Child',
      );
      await expectLater(
        service.moveFolder(parent.id, child.id),
        throwsA(isA<VaultException>()),
      );
      await service.moveFolder(child.id, VaultConstants.rootFolderId);
      expect(
        service.index.folderById(child.id).parentId,
        VaultConstants.rootFolderId,
      );
    });

    test('delete removes nested files and blobs', () async {
      await service.createVault(password: 'password123');
      final folder = await service.createFolder(
        parentId: VaultConstants.rootFolderId,
        name: 'Outer',
      );
      final nested = await service.createFolder(
        parentId: folder.id,
        name: 'Inner',
      );
      final source = await writeSource('nested.txt', utf8Bytes('nested'));
      final outcome = await service.importFiles(
        sourcePaths: [source.path],
        parentId: nested.id,
      );
      final blob = service.paths.blobPath(outcome.imported.single.id);

      await service.deleteFolder(folder.id);
      expect(service.index.folderOrNull(folder.id), isNull);
      expect(service.index.folderOrNull(nested.id), isNull);
      expect(service.index.files, isEmpty);
      expect(File(blob).existsSync(), isFalse);
    });
  });

  group('hardening', () {
    test('no plaintext file names or contents live on disk', () async {
      await service.createVault(password: 'password123');
      final marker = utf8Bytes('ULTRA-SECRET-MARKER-9f2c');
      final source = await writeSource('hidden-plan.docx', marker);
      final outcome = await service.importFiles(
        sourcePaths: [source.path],
        parentId: VaultConstants.rootFolderId,
      );
      final record = outcome.imported.single;

      final metaBytes = await File(service.paths.metaPath).readAsBytes();
      final indexBytes = await File(service.paths.indexPath).readAsBytes();
      final blobBytes = await File(service.paths.blobPath(record.id))
          .readAsBytes();

      expect(containsBytes(metaBytes, utf8Bytes('hidden-plan')), isFalse);
      expect(containsBytes(indexBytes, utf8Bytes('hidden-plan')), isFalse);
      expect(containsBytes(indexBytes, marker), isFalse);
      expect(containsBytes(blobBytes, marker), isFalse);
      expect(containsBytes(blobBytes, utf8Bytes('docx')), isFalse);
    });

    test('hidden/system attributes are applied on Windows', () async {
      if (!Platform.isWindows) return;
      await service.createVault(password: 'password123');
      final source = await writeSource('attr.txt', utf8Bytes('attr'));
      final outcome = await service.importFiles(
        sourcePaths: [source.path],
        parentId: VaultConstants.rootFolderId,
      );

      for (final pathToCheck in [
        service.paths.baseDir,
        service.paths.vaultDir,
        service.paths.blobsDir,
        service.paths.blobPath(outcome.imported.single.id),
      ]) {
        expect(
          hasHiddenSystemAttributes(pathToCheck),
          isTrue,
          reason: 'expected hidden/system attributes on $pathToCheck',
        );
      }
    });

    test('orphan blobs are removed after unlock', () async {
      await service.createVault(password: 'password123');
      final orphan = File(p.join(service.paths.blobsDir, 'a' * 32));
      await orphan.writeAsBytes(Uint8List.fromList([1, 2, 3]));
      await service.lock();

      final reopened = createService(tempDir.path);
      await reopened.initialize();
      await reopened.unlock('password123');
      expect(await orphan.exists(), isFalse);
      await reopened.lock();
    });

    test('auto-lock minutes persist across unlock', () async {
      await service.createVault(password: 'password123');
      await service.setAutoLockMinutes(15);
      expect(service.meta!.autoLockMinutes, 15);
      await service.lock();

      final reopened = createService(tempDir.path);
      await reopened.initialize();
      expect(reopened.meta!.autoLockMinutes, 15);
      await reopened.unlock('password123');
      expect(reopened.meta!.autoLockMinutes, 15);
      await reopened.lock();
    });

    test(
      'external access key is stable, rotatable and never persisted',
      () async {
        await service.createVault(password: 'password123');
        final firstToken = service.externalAccessToken;
        expect(firstToken, isNotNull);
        expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(firstToken!), isTrue);

        await service.setExternalAccessEnabled(true);
        expect(service.externalAccessEnabled, isTrue);
        await service.regenerateExternalAccessKey();
        expect(service.externalAccessEpoch, 1);
        final rotated = service.externalAccessToken;
        expect(rotated, isNot(firstToken));

        await service.lock();
        expect(service.externalAccessToken, isNull);

        final reopened = createService(tempDir.path);
        await reopened.initialize();
        expect(reopened.meta!.externalAccessEnabled, isTrue);
        expect(reopened.meta!.externalAccessEpoch, 1);
        await reopened.unlock('password123');
        expect(reopened.externalAccessToken, rotated);
        await reopened.lock();
      },
    );
  });

  group('controller', () {
    test('setup, lock and auto-lock deferral', () async {
      final controller = createController(
        tempDir.path,
        autoLockTick: const Duration(hours: 1),
      );
      await controller.initialize();
      expect(controller.phase, AppPhase.setup);

      final created = await controller.setupVault('password123');
      expect(created, isTrue);
      expect(controller.phase, AppPhase.unlocked);
      expect(controller.sessionId, 1);

      // Idle deadline passed, but an operation is in flight.
      controller.busy = true;
      controller.debugSetLastActivity(
        DateTime.now().subtract(const Duration(minutes: 30)),
      );
      controller.debugCheckAutoLock();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(controller.phase, AppPhase.unlocked);

      // Operation finished: the overdue lock fires immediately.
      controller.busy = false;
      controller.debugCheckAutoLock();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(controller.phase, AppPhase.locked);
      expect(controller.selection, isEmpty);
      controller.dispose();
    });

    test('search, sort and navigation', () async {
      final controller = createController(
        tempDir.path,
        autoLockTick: const Duration(hours: 1),
      );
      await controller.initialize();
      await controller.setupVault('password123');

      final sourceA = await writeSource('alpha.txt', utf8Bytes('a'));
      final sourceB = await writeSource('beta.doc', utf8Bytes('bb'));
      await controller.service.importFiles(
        sourcePaths: [sourceB.path, sourceA.path],
        parentId: VaultConstants.rootFolderId,
      );
      await controller.createFolder('Projects');

      expect(
        controller.visibleFolders.map((f) => f.name),
        contains('Projects'),
      );
      expect(controller.visibleFiles, hasLength(2));

      controller.toggleSort(EntrySortField.size);
      expect(controller.visibleFiles.first.name, 'alpha.txt');

      controller.setSearchQuery('beta');
      expect(controller.visibleFiles, hasLength(1));
      expect(controller.visibleFiles.single.name, 'beta.doc');

      controller.setSearchQuery('');
      controller.openFolder(controller.visibleFolders.single.id);
      expect(controller.currentFolderId, isNot(VaultConstants.rootFolderId));
      expect(controller.breadcrumbs.length, 2);
      controller.goUp();
      expect(controller.currentFolderId, VaultConstants.rootFolderId);
      await controller.service.lock();
      controller.dispose();
    });

    test('external server runs only while unlocked', () async {
      final controller = createController(
        tempDir.path,
        autoLockTick: const Duration(hours: 1),
      );
      await controller.initialize();
      await controller.setupVault('password123');
      expect(await controller.setExternalAccessEnabled(true), isTrue);
      expect(controller.externalPort, isNotNull);
      expect(controller.externalAccessBaseUrl, contains('127.0.0.1'));
      expect(controller.externalAccessToken, isNotNull);

      await controller.lock();
      expect(controller.externalPort, isNull);
      controller.dispose();
    });

    test('controller imports a dropped directory', () async {
      final controller = createController(
        tempDir.path,
        autoLockTick: const Duration(hours: 1),
      );
      await controller.initialize();
      await controller.setupVault('password123');

      final tree = Directory(p.join(tempDir.path, 'dropMe'));
      await Directory(p.join(tree.path, 'inner')).create(recursive: true);
      await File(p.join(tree.path, 'inner', 'note.txt')).writeAsString('hi');

      await controller.importPaths([tree.path], deleteSource: false);
      final index = controller.index!;
      expect(index.folders.any((folder) => folder.name == 'dropMe'), isTrue);
      expect(index.files, hasLength(1));
      expect(index.files.single.name, 'note.txt');

      await controller.service.lock();
      controller.dispose();
    });
  });

  group('custom locations', () {
    VaultController controllerWithConfig(String configPath) => VaultController(
      locator: VaultLocator(
        configPath: configPath,
        defaultBaseDir: p.join(tempDir.path, 'defaultData'),
      ),
      serviceFactory: (paths) =>
          VaultService(paths: paths, kdfFactory: fastKdf),
      autoLockTick: const Duration(hours: 1),
    );

    test('locator defaults, persists and clears', () async {
      final locator = VaultLocator(
        configPath: p.join(tempDir.path, 'loc', 'location.json'),
        defaultBaseDir: p.join(tempDir.path, 'defaultData'),
      );
      await locator.load();
      expect(locator.hasConfig, isFalse);
      expect(locator.baseDir, p.join(tempDir.path, 'defaultData'));

      final custom = p.join(tempDir.path, 'custom');
      await locator.setBase(custom);
      expect(locator.hasConfig, isTrue);

      final reloaded = VaultLocator(
        configPath: locator.configPath,
        defaultBaseDir: locator.defaultBaseDir,
      );
      await reloaded.load();
      expect(reloaded.baseDir, p.normalize(custom));

      await reloaded.clear();
      final cleared = VaultLocator(
        configPath: locator.configPath,
        defaultBaseDir: locator.defaultBaseDir,
      );
      await cleared.load();
      expect(cleared.hasConfig, isFalse);
    });

    test('normalizePickedBase accepts the vault directory itself', () async {
      final service = createService(p.join(tempDir.path, 'picked'));
      await service.initialize();
      await service.createVault(password: 'password123');
      final base = service.paths.baseDir;
      expect(VaultLocator.normalizePickedBase(service.paths.vaultDir), base);
      expect(VaultLocator.normalizePickedBase(base), base);
      await service.lock();
    });

    test('setup at a custom location persists and reopens', () async {
      final configPath = p.join(tempDir.path, 'loc', 'location.json');
      final custom = p.join(tempDir.path, 'customData');
      final controller = controllerWithConfig(configPath);
      await controller.initialize();
      expect(controller.phase, AppPhase.setup);

      final ok = await controller.setupVault('password123', baseDir: custom);
      expect(ok, isTrue);
      expect(controller.currentBaseDir, p.normalize(custom));
      expect(File(p.join(custom, 'vault', 'vault.meta')).existsSync(), isTrue);
      expect(File(configPath).existsSync(), isTrue);
      await controller.service.lock();
      controller.dispose();

      final reopened = controllerWithConfig(configPath);
      await reopened.initialize();
      expect(reopened.phase, AppPhase.locked);
      expect(reopened.currentBaseDir, p.normalize(custom));
      await reopened.unlock('password123');
      expect(reopened.phase, AppPhase.unlocked);
      await reopened.service.lock();
      reopened.dispose();
    });

    test('missing configured location enters recovery state', () async {
      final configPath = p.join(tempDir.path, 'loc', 'location.json');
      final missing = p.join(tempDir.path, 'missingDrive');
      final seed = VaultLocator(
        configPath: configPath,
        defaultBaseDir: p.join(tempDir.path, 'defaultData'),
      );
      await seed.setBase(missing);

      final controller = controllerWithConfig(configPath);
      await controller.initialize();
      expect(controller.phase, AppPhase.missingLocation);
      expect(controller.missingLocationPath, p.normalize(missing));
      expect(controller.errorMessage, isNotNull);

      final switched = await controller.useDefaultLocation();
      expect(switched, isTrue);
      expect(controller.phase, AppPhase.setup);
      controller.dispose();
    });

    test('relink finds a vault that was moved manually', () async {
      final configPath = p.join(tempDir.path, 'loc', 'location.json');
      final original = p.join(tempDir.path, 'original');
      final controller = controllerWithConfig(configPath);
      await controller.initialize();
      await controller.setupVault('password123', baseDir: original);
      await controller.service.lock();
      controller.dispose();

      final moved = p.join(tempDir.path, 'moved');
      await Directory(original).rename(moved);

      final next = controllerWithConfig(configPath);
      await next.initialize();
      expect(next.phase, AppPhase.missingLocation);
      final relinked = await next.relinkLocation(moved);
      expect(relinked, isTrue);
      expect(next.phase, AppPhase.locked);
      await next.unlock('password123');
      expect(next.phase, AppPhase.unlocked);
      await next.service.lock();
      next.dispose();
    });

    test('move copies data, switches and removes the old copy', () async {
      final base = p.join(tempDir.path, 'base');
      final controller = createController(base);
      await controller.initialize();
      await controller.setupVault('password123');
      final source = await writeSource('move-me.txt', utf8Bytes('move data'));
      await controller.service.importFiles(
        sourcePaths: [source.path],
        parentId: VaultConstants.rootFolderId,
      );

      final target = p.join(tempDir.path, 'newLocation');
      final moved = await controller.moveVaultTo(
        newBaseDir: target,
        keepOldCopy: false,
      );
      expect(moved, isTrue);
      expect(controller.currentBaseDir, p.normalize(target));
      expect(Directory(p.join(base, 'vault')).existsSync(), isFalse);
      expect(File(p.join(target, 'vault', 'vault.meta')).existsSync(), isTrue);
      expect(controller.index!.files, hasLength(1));

      final exported = p.join(tempDir.path, 'export', 'move-me.txt');
      await Directory(p.dirname(exported)).create(recursive: true);
      await controller.service.exportFile(
        fileId: controller.index!.files.single.id,
        targetPath: exported,
      );
      expect(await File(exported).readAsBytes(), utf8Bytes('move data'));
      await controller.service.lock();
      controller.dispose();
    });

    test('move can keep the old copy', () async {
      final base = p.join(tempDir.path, 'base');
      final controller = createController(base);
      await controller.initialize();
      await controller.setupVault('password123');
      final target = p.join(tempDir.path, 'kept');
      expect(
        await controller.moveVaultTo(newBaseDir: target, keepOldCopy: true),
        isTrue,
      );
      expect(Directory(p.join(base, 'vault')).existsSync(), isTrue);
      expect(File(p.join(target, 'vault', 'vault.meta')).existsSync(), isTrue);
      await controller.service.lock();
      controller.dispose();
    });

    test('theme mode persists and applies before unlock', () async {
      final controller = createController(tempDir.path);
      await controller.initialize();
      await controller.setupVault('password123');
      expect(controller.themeMode, ThemeMode.system);

      expect(await controller.setThemeMode(ThemeMode.dark), isTrue);
      expect(controller.themeMode, ThemeMode.dark);
      expect(controller.service.meta!.themeMode, 'dark');
      await controller.service.lock();
      controller.dispose();

      final reopened = createController(tempDir.path);
      await reopened.initialize();
      expect(reopened.phase, AppPhase.locked);
      expect(reopened.themeMode, ThemeMode.dark);
      await reopened.unlock('password123');
      expect(reopened.themeMode, ThemeMode.dark);
      await reopened.service.lock();
      reopened.dispose();
    });

    test('move rejects invalid targets and locked state', () async {
      final base = p.join(tempDir.path, 'base');
      final controller = createController(base);
      await controller.initialize();
      await controller.setupVault('password123');

      expect(
        await controller.moveVaultTo(
          newBaseDir: p.join(base, 'child'),
          keepOldCopy: false,
        ),
        isFalse,
      );
      expect(controller.errorMessage, isNotNull);

      final occupied = p.join(tempDir.path, 'occupied');
      await Directory(p.join(occupied, 'vault')).create(recursive: true);
      expect(
        await controller.moveVaultTo(newBaseDir: occupied, keepOldCopy: false),
        isFalse,
      );

      await controller.service.lock();
      controller.dispose();

      final lockedController = createController(base);
      await lockedController.initialize();
      expect(lockedController.phase, AppPhase.locked);
      expect(
        await lockedController.moveVaultTo(
          newBaseDir: p.join(tempDir.path, 'x'),
          keepOldCopy: false,
        ),
        isFalse,
      );
      lockedController.dispose();
    });
  });

  group('models', () {
    test('index JSON roundtrip', () {
      final index = VaultIndex.empty();
      final restored = VaultIndex.decodeJson(index.encodeJson());
      expect(restored.rootFolder.name, '保险库');
      expect(restored.folders, hasLength(1));
      expect(restored.files, isEmpty);
    });

    test('rejects malformed indexes', () {
      final json = VaultIndex.empty().toJson();
      json['folders'] = <Object?>[];
      expect(() => VaultIndex.fromJson(json), throwsA(isA<VaultException>()));
    });

    test('rejects duplicate sibling names', () {
      final index = VaultIndex.empty();
      final now = DateTime.now().toUtc();
      index.folders.add(
        FolderRecord(
          id: 'a' * 32,
          parentId: VaultConstants.rootFolderId,
          name: 'Same',
          createdAt: now,
          updatedAt: now,
        ),
      );
      index.folders.add(
        FolderRecord(
          id: 'b' * 32,
          parentId: VaultConstants.rootFolderId,
          name: 'same',
          createdAt: now,
          updatedAt: now,
        ),
      );
      expect(() => index.validate(), throwsA(isA<VaultException>()));
    });

    test('folder cycles are rejected', () {
      final index = VaultIndex.empty();
      final now = DateTime.now().toUtc();
      index.folders
        ..add(
          FolderRecord(
            id: 'a' * 32,
            parentId: 'b' * 32,
            name: 'A',
            createdAt: now,
            updatedAt: now,
          ),
        )
        ..add(
          FolderRecord(
            id: 'b' * 32,
            parentId: 'a' * 32,
            name: 'B',
            createdAt: now,
            updatedAt: now,
          ),
        );
      expect(() => index.validate(), throwsA(isA<VaultException>()));
    });
  });
}
