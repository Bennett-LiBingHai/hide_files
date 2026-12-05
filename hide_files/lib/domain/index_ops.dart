import '../core/constants.dart';
import 'models.dart';
import 'names.dart';

/// Returns a sibling-unique, sanitized name for [parentId].
String uniqueNameIn(
  VaultIndex index,
  String parentId,
  String desired, {
  String? excludingId,
}) {
  final taken = index.siblingNamesLower(parentId);
  if (excludingId != null) {
    final folder = index.folderOrNull(excludingId);
    if (folder != null) taken.remove(folder.name.toLowerCase());
    final file = index.fileOrNull(excludingId);
    if (file != null) taken.remove(file.name.toLowerCase());
  }
  return uniqueSiblingName(sanitizeEntryName(desired), taken);
}

/// Whether moving [folderId] under [newParentId] is legal.
bool canMoveFolder(VaultIndex index, String folderId, String newParentId) {
  final folder = index.folderOrNull(folderId);
  if (folder == null || folder.isRoot) return false;
  if (newParentId == folderId) return false;
  if (index.folderOrNull(newParentId) == null) return false;
  // Moving into own subtree would detach the vault subtree.
  return !index.isFolderInSubtree(newParentId, folderId);
}

/// Case-insensitive substring search across the whole vault.
List<FileRecord> searchFiles(VaultIndex index, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return const [];
  return index.files
      .where((file) => file.name.toLowerCase().contains(needle))
      .toList();
}

List<FolderRecord> searchFolders(VaultIndex index, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return const [];
  return index.folders
      .where(
        (folder) =>
            !folder.isRoot && folder.name.toLowerCase().contains(needle),
      )
      .toList();
}

bool isRootFolderId(String id) => id == VaultConstants.rootFolderId;
