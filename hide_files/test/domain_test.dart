import 'package:flutter_test/flutter_test.dart';
import 'package:hide_files/core/constants.dart';
import 'package:hide_files/domain/index_ops.dart';
import 'package:hide_files/domain/models.dart';
import 'package:hide_files/domain/names.dart';

void main() {
  group('names', () {
    test('validates entry names', () {
      expect(isValidEntryName('report.pdf'), isTrue);
      expect(isValidEntryName('私人 资料'), isTrue);
      expect(isValidEntryName(''), isFalse);
      expect(isValidEntryName(' '), isFalse);
      expect(isValidEntryName(' a'), isFalse);
      expect(isValidEntryName('a '), isFalse);
      expect(isValidEntryName('a\\b'), isFalse);
      expect(isValidEntryName('a:b'), isFalse);
      expect(isValidEntryName('a?b'), isFalse);
      expect(isValidEntryName('a.'), isFalse);
      expect(isValidEntryName('.'), isFalse);
      expect(isValidEntryName('..'), isFalse);
    });

    test('sanitizes invalid names', () {
      expect(sanitizeEntryName('  a/b:c*?  '), 'a_b_c__');
      expect(sanitizeEntryName('...'), '未命名');
      expect(sanitizeEntryName(''), '未命名');
      expect(sanitizeEntryName('trailing.'), 'trailing');
    });

    test('preserves extensions when truncating', () {
      final name = '${'a' * 300}.pdf';
      final truncated = truncateForTempPath(name);
      expect(truncated.length, lessThanOrEqualTo(180));
      expect(truncated.endsWith('.pdf'), isTrue);
    });

    test('unique names append a counter before the extension', () {
      expect(uniqueSiblingName('report.pdf', {}), 'report.pdf');
      expect(uniqueSiblingName('report.pdf', {'report.pdf'}), 'report (2).pdf');
      expect(
        uniqueSiblingName('report.pdf', {'report.pdf', 'report (2).pdf'}),
        'report (3).pdf',
      );
      expect(uniqueSiblingName('README', {'readme'}), 'README (2)');
    });

    test('extension parsing', () {
      expect(extensionOf('a.TXT'), '.txt');
      expect(extensionOf('archive.tar.gz'), '.gz');
      expect(extensionOf('noext'), '');
      expect(extensionOf('.hidden'), '');
      expect(baseNameOf('archive.tar.gz'), 'archive.tar');
    });
  });

  group('index ops', () {
    late VaultIndex index;
    late FolderRecord folder;
    late FolderRecord nested;

    setUp(() {
      index = VaultIndex.empty();
      final now = DateTime.now().toUtc();
      folder = FolderRecord(
        id: 'a' * 32,
        parentId: VaultConstants.rootFolderId,
        name: 'Outer',
        createdAt: now,
        updatedAt: now,
      );
      nested = FolderRecord(
        id: 'b' * 32,
        parentId: folder.id,
        name: 'Inner',
        createdAt: now,
        updatedAt: now,
      );
      index.folders
        ..add(folder)
        ..add(nested);
      index.files.add(
        FileRecord(
          id: 'c' * 32,
          parentId: folder.id,
          name: 'report.pdf',
          size: 10,
          paddedSize: index.blobFormat.paddedSizeFor(10),
          createdAt: now,
          importedAt: now,
          modifiedAt: now,
        ),
      );
      index.validate();
    });

    test('unique naming considers files and folders', () {
      expect(uniqueNameIn(index, folder.id, 'REPORT.pdf'), 'REPORT (2).pdf');
      expect(
        uniqueNameIn(index, folder.id, 'report.pdf', excludingId: 'c' * 32),
        'report.pdf',
      );
      expect(
        uniqueNameIn(index, VaultConstants.rootFolderId, 'Outer'),
        'Outer (2)',
      );
    });

    test('cycle detection for moves', () {
      expect(canMoveFolder(index, folder.id, nested.id), isFalse);
      expect(canMoveFolder(index, folder.id, folder.id), isFalse);
      expect(
        canMoveFolder(index, nested.id, VaultConstants.rootFolderId),
        isTrue,
      );
      expect(
        canMoveFolder(index, VaultConstants.rootFolderId, folder.id),
        isFalse,
      );
    });

    test('subtree and path helpers', () {
      final folderIds = <String>{};
      final fileIds = <String>{};
      index.collectSubtree(folder.id, folderIds, fileIds);
      expect(folderIds, {folder.id, nested.id});
      expect(fileIds, {'c' * 32});
      expect(index.isFolderInSubtree(nested.id, folder.id), isTrue);
      expect(index.isFolderInSubtree(folder.id, nested.id), isFalse);
      expect(index.folderPathDisplay(nested.id), '保险库 / Outer / Inner');
    });

    test('search is case-insensitive', () {
      expect(searchFiles(index, 'REPORT'), hasLength(1));
      expect(searchFolders(index, 'inn'), hasLength(1));
      expect(searchFiles(index, ''), isEmpty);
    });
  });
}
