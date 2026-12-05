import 'dart:convert';

import '../core/constants.dart';
import '../core/errors.dart';
import '../crypto/blob_cipher.dart';
import 'names.dart';

final RegExp _hexIdPattern = RegExp(r'^[0-9a-f]{32}$');

Map<String, Object?> _asMap(Object? value, String what) {
  if (value is Map<String, Object?>) return value;
  throw corruptVaultException('$what 格式无效');
}

List<Object?> _asList(Object? value, String what) {
  if (value is List) return value;
  throw corruptVaultException('$what 格式无效');
}

String _asString(Object? value, String what) {
  if (value is String) return value;
  throw corruptVaultException('$what 字段无效');
}

int _asInt(Object? value, String what) {
  if (value is int) return value;
  throw corruptVaultException('$what 字段无效');
}

DateTime _asDate(Object? value, String what) {
  if (value is String) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) return parsed.toUtc();
  }
  throw corruptVaultException('$what 时间字段无效');
}

String _iso(DateTime value) => value.toUtc().toIso8601String();

class FolderRecord {
  FolderRecord({
    required this.id,
    required this.parentId,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String? parentId;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isRoot => id == VaultConstants.rootFolderId;

  FolderRecord copyWith({
    String? parentId,
    String? name,
    DateTime? updatedAt,
  }) => FolderRecord(
    id: id,
    parentId: parentId ?? this.parentId,
    name: name ?? this.name,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'parentId': parentId,
    'name': name,
    'createdAt': _iso(createdAt),
    'updatedAt': _iso(updatedAt),
  };

  factory FolderRecord.fromJson(Map<String, Object?> json) => FolderRecord(
    id: _asString(json['id'], '文件夹 ID'),
    parentId: json['parentId'] == null
        ? null
        : _asString(json['parentId'], '文件夹父级'),
    name: _asString(json['name'], '文件夹名称'),
    createdAt: _asDate(json['createdAt'], '文件夹'),
    updatedAt: _asDate(json['updatedAt'], '文件夹'),
  );
}

class FileRecord {
  FileRecord({
    required this.id,
    required this.parentId,
    required this.name,
    required this.size,
    required this.paddedSize,
    required this.createdAt,
    required this.importedAt,
    required this.modifiedAt,
  });

  final String id;
  final String parentId;
  final String name;
  final int size;
  final int paddedSize;
  final DateTime createdAt;
  final DateTime importedAt;
  final DateTime modifiedAt;

  String get extension => extensionOf(name);

  FileRecord copyWith({
    String? parentId,
    String? name,
    DateTime? createdAt,
    DateTime? importedAt,
    DateTime? modifiedAt,
  }) => FileRecord(
    id: id,
    parentId: parentId ?? this.parentId,
    name: name ?? this.name,
    size: size,
    paddedSize: paddedSize,
    createdAt: createdAt ?? this.createdAt,
    importedAt: importedAt ?? this.importedAt,
    modifiedAt: modifiedAt ?? this.modifiedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'parentId': parentId,
    'name': name,
    'size': size,
    'paddedSize': paddedSize,
    'createdAt': _iso(createdAt),
    'importedAt': _iso(importedAt),
    'modifiedAt': _iso(modifiedAt),
  };

  factory FileRecord.fromJson(Map<String, Object?> json) => FileRecord(
    id: _asString(json['id'], '文件 ID'),
    parentId: _asString(json['parentId'], '文件父级'),
    name: _asString(json['name'], '文件名称'),
    size: _asInt(json['size'], '文件大小'),
    paddedSize: _asInt(json['paddedSize'], '文件补齐大小'),
    createdAt: _asDate(json['createdAt'], '文件'),
    importedAt: _asDate(json['importedAt'], '文件'),
    modifiedAt: _asDate(json['modifiedAt'], '文件'),
  );
}

/// The complete plaintext metadata model. Only ever persisted encrypted.
class VaultIndex {
  VaultIndex({
    List<FolderRecord>? folders,
    List<FileRecord>? files,
    this.blobFormat = const BlobFormat(),
  }) : folders = folders ?? [VaultIndex.newRootFolder()],
       files = files ?? [];

  factory VaultIndex.empty() => VaultIndex();

  static FolderRecord newRootFolder([DateTime? now]) {
    final timestamp = (now ?? DateTime.now()).toUtc();
    return FolderRecord(
      id: VaultConstants.rootFolderId,
      parentId: null,
      name: '保险库',
      createdAt: timestamp,
      updatedAt: timestamp,
    );
  }

  final List<FolderRecord> folders;
  final List<FileRecord> files;
  final BlobFormat blobFormat;

  FolderRecord get rootFolder => folders.firstWhere((folder) => folder.isRoot);

  FolderRecord? folderOrNull(String? id) {
    if (id == null) return null;
    for (final folder in folders) {
      if (folder.id == id) return folder;
    }
    return null;
  }

  FolderRecord folderById(String id) {
    final folder = folderOrNull(id);
    if (folder == null) throw notFoundException('文件夹不存在');
    return folder;
  }

  FileRecord? fileOrNull(String id) {
    for (final file in files) {
      if (file.id == id) return file;
    }
    return null;
  }

  FileRecord fileById(String id) {
    final file = fileOrNull(id);
    if (file == null) throw notFoundException('文件不存在');
    return file;
  }

  List<FolderRecord> childFolders(String parentId) {
    final result =
        folders.where((folder) => folder.parentId == parentId).toList()..sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
    return result;
  }

  List<FileRecord> childFiles(String parentId) {
    final result = files.where((file) => file.parentId == parentId).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  Set<String> siblingNamesLower(String parentId) => {
    ...childFolders(parentId).map((folder) => folder.name.toLowerCase()),
    ...childFiles(parentId).map((file) => file.name.toLowerCase()),
  };

  /// Whether [candidateId] equals or is nested below [ancestorId].
  bool isFolderInSubtree(String candidateId, String ancestorId) {
    var current = folderOrNull(candidateId);
    var steps = 0;
    while (current != null) {
      if (current.id == ancestorId) return true;
      if (++steps > folders.length) return false;
      current = folderOrNull(current.parentId);
    }
    return false;
  }

  /// Root-to-folder chain, inclusive.
  List<FolderRecord> folderPath(String folderId) {
    final result = <FolderRecord>[];
    var current = folderOrNull(folderId);
    var steps = 0;
    while (current != null) {
      result.insert(0, current);
      if (current.isRoot) break;
      if (++steps > folders.length) {
        throw corruptVaultException('文件夹层级存在循环');
      }
      current = folderOrNull(current.parentId);
    }
    return result;
  }

  String folderPathDisplay(String folderId) =>
      folderPath(folderId).map((folder) => folder.name).join(' / ');

  /// Folder plus every nested folder and file ID below it.
  void collectSubtree(
    String folderId,
    Set<String> folderIds,
    Set<String> fileIds,
  ) {
    if (!folderIds.add(folderId)) return;
    for (final file in files) {
      if (file.parentId == folderId) fileIds.add(file.id);
    }
    for (final folder in folders) {
      if (folder.parentId == folderId) {
        collectSubtree(folder.id, folderIds, fileIds);
      }
    }
  }

  Map<String, Object?> toJson() => {
    'schemaVersion': 1,
    'rootFolderId': VaultConstants.rootFolderId,
    'blobFormat': blobFormat.toJson(),
    'folders': [for (final folder in folders) folder.toJson()],
    'files': [for (final file in files) file.toJson()],
  };

  factory VaultIndex.fromJson(Map<String, Object?> json) {
    if (json['schemaVersion'] != 1) {
      throw corruptVaultException('不支持的索引版本: ${json['schemaVersion']}');
    }
    if (json['rootFolderId'] != VaultConstants.rootFolderId) {
      throw corruptVaultException('保险库根目录无效');
    }
    final blobFormat = BlobFormat.fromJson(_asMap(json['blobFormat'], '分块参数'));
    final folders = [
      for (final item in _asList(json['folders'], '文件夹列表'))
        FolderRecord.fromJson(_asMap(item, '文件夹')),
    ];
    final files = [
      for (final item in _asList(json['files'], '文件列表'))
        FileRecord.fromJson(_asMap(item, '文件')),
    ];
    final index = VaultIndex(
      folders: folders,
      files: files,
      blobFormat: blobFormat,
    );
    index.validate();
    return index;
  }

  String encodeJson() => jsonEncode(toJson());

  static VaultIndex decodeJson(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (e) {
      throw corruptVaultException('索引 JSON 解析失败', e);
    }
    return VaultIndex.fromJson(_asMap(decoded, '索引'));
  }

  /// Structural validation for data loaded from disk.
  void validate() {
    if (folders.isEmpty) {
      throw corruptVaultException('索引中缺少根文件夹');
    }

    final folderIds = <String>{};
    var rootCount = 0;
    for (final folder in folders) {
      if (!folder.isRoot && !_hexIdPattern.hasMatch(folder.id)) {
        throw corruptVaultException('文件夹 ID 无效');
      }
      if (!folderIds.add(folder.id)) {
        throw corruptVaultException('文件夹 ID 重复');
      }
      if (!isValidEntryName(folder.name)) {
        throw corruptVaultException('文件夹名称无效');
      }
      if (folder.isRoot) {
        rootCount++;
        if (folder.parentId != null) {
          throw corruptVaultException('根文件夹不应有父级');
        }
      } else if (folder.parentId == null) {
        throw corruptVaultException('文件夹缺少父级');
      }
    }
    if (rootCount != 1) {
      throw corruptVaultException('根文件夹缺失或重复');
    }

    final fileIds = <String>{};
    for (final file in files) {
      if (!_hexIdPattern.hasMatch(file.id)) {
        throw corruptVaultException('文件 ID 无效');
      }
      if (!fileIds.add(file.id)) {
        throw corruptVaultException('文件 ID 重复');
      }
      if (folderIds.contains(file.id)) {
        throw corruptVaultException('文件与文件夹 ID 冲突');
      }
      if (!isValidEntryName(file.name)) {
        throw corruptVaultException('文件名称无效');
      }
      if (file.size < 0) {
        throw corruptVaultException('文件大小无效');
      }
      if (file.paddedSize != blobFormat.paddedSizeFor(file.size)) {
        throw corruptVaultException('文件补齐大小无效');
      }
    }

    final parentOf = {for (final folder in folders) folder.id: folder.parentId};
    for (final folder in folders) {
      if (folder.isRoot) continue;
      var current = folder.parentId;
      var steps = 0;
      var reachedRoot = false;
      while (current != null) {
        if (current == VaultConstants.rootFolderId) {
          reachedRoot = true;
          break;
        }
        if (!folderIds.contains(current)) {
          throw corruptVaultException('文件夹父级引用缺失');
        }
        if (++steps > folders.length) {
          throw corruptVaultException('文件夹层级存在循环');
        }
        current = parentOf[current];
      }
      if (!reachedRoot) {
        throw corruptVaultException('文件夹未连接到根目录');
      }
    }

    for (final file in files) {
      if (!folderIds.contains(file.parentId)) {
        throw corruptVaultException('文件父级引用缺失');
      }
    }

    final seen = <String>{};
    for (final folder in folders) {
      if (folder.isRoot) continue;
      if (!seen.add('${folder.parentId}|${folder.name.toLowerCase()}')) {
        throw corruptVaultException('同一目录下存在重名文件夹');
      }
    }
    for (final file in files) {
      if (!seen.add('${file.parentId}|${file.name.toLowerCase()}')) {
        throw corruptVaultException('同一目录下存在重名文件');
      }
    }
  }
}
