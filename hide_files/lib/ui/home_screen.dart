import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../domain/models.dart';
import '../services/shell_picker.dart';
import '../state/vault_controller.dart';
import '../util/file_type_icon.dart';
import '../util/format.dart';
import 'settings_screen.dart';
import 'widgets/common.dart';
import 'widgets/dialogs.dart';
import 'widgets/folder_tree.dart';

const XTypeGroup _allFilesTypeGroup = XTypeGroup(
  label: '所有文件',
  extensions: <String>['*'],
);

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _dragging = false;
  String? _scheduledInfo;
  String? _scheduledError;
  VaultController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = context.read<VaultController>();
    if (!identical(controller, _controller)) {
      _controller?.removeListener(_syncSearchField);
      _controller = controller;
      controller.addListener(_syncSearchField);
    }
  }

  /// Keeps the search box in sync when the controller clears the query
  /// (folder navigation, lock, etc.) without touching it during build.
  void _syncSearchField() {
    final query = _controller?.searchQuery ?? '';
    if (_searchController.text != query) {
      _searchController.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_syncSearchField);
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    _consumeMessages(controller);

    final wide = MediaQuery.sizeOf(context).width >= 900;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 24,
        title: _Breadcrumbs(controller: controller),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Hairline(),
        ),
        actions: [
          IconButton(
            tooltip: '新建文件夹',
            icon: const Icon(Icons.create_new_folder_outlined, size: 20),
            onPressed: controller.busy ? null : () => _createFolder(controller),
          ),
          if (MediaQuery.sizeOf(context).width >= 1050)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 10),
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  minimumSize: const Size(0, 36),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: controller.busy
                    ? null
                    : () => _importFolder(controller),
                icon: const Icon(Icons.drive_folder_upload_outlined, size: 18),
                label: const Text('导入文件夹'),
              ),
            )
          else
            IconButton(
              tooltip: '导入文件夹',
              icon: const Icon(Icons.drive_folder_upload_outlined, size: 20),
              onPressed: controller.busy
                  ? null
                  : () => _importFolder(controller),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 10, 6, 10),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: controller.busy
                  ? null
                  : () => _importViaPicker(controller),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('导入'),
            ),
          ),
          IconButton(
            tooltip: '设置',
            icon: const Icon(Icons.settings_outlined, size: 20),
            onPressed: controller.busy
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsScreen(),
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: IconButton(
              tooltip: '锁定',
              icon: const Icon(Icons.lock_outline, size: 20),
              onPressed: controller.busy ? null : controller.lock,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          if (controller.busy)
            LinearProgressIndicator(value: controller.progress, minHeight: 2),
          Expanded(
            child: Row(
              children: [
                if (wide)
                  SizedBox(
                    width: 240,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(
                            color: theme.colorScheme.outlineVariant,
                            width: 0.6,
                          ),
                        ),
                      ),
                      child: const FolderTreePanel(),
                    ),
                  ),
                Expanded(child: _buildBrowser(context, controller)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBrowser(BuildContext context, VaultController controller) {
    final theme = Theme.of(context);
    return Column(
      children: [
        _Toolbar(searchController: _searchController, controller: controller),
        const Hairline(),
        Expanded(
          child: DropTarget(
            onDragEntered: (_) {
              if (!_dragging && !controller.busy) {
                setState(() => _dragging = true);
              }
            },
            onDragExited: (_) {
              if (_dragging) setState(() => _dragging = false);
            },
            onDragDone: (details) {
              if (_dragging) setState(() => _dragging = false);
              _importDropped(controller, [
                for (final item in details.files) item.path,
              ]);
            },
            child: Stack(
              children: [
                Positioned.fill(child: _buildEntryList(context, controller)),
                if (_dragging)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: theme.colorScheme.primary.withValues(
                          alpha: 0.04,
                        ),
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 20,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surface,
                              border: Border.all(
                                color: theme.colorScheme.primary,
                                width: 1,
                              ),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.file_download_outlined,
                                  size: 30,
                                  color: theme.colorScheme.primary,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  '松开以导入到「${controller.currentFolderName}」',
                                  style: theme.textTheme.titleSmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (controller.selection.isNotEmpty)
          _SelectionBar(
            controller: controller,
            onExport: (record) => _exportFile(controller, record),
            onMove: () =>
                _moveEntries(controller, Set.of(controller.selection)),
            onDelete: () =>
                _deleteEntries(controller, Set.of(controller.selection)),
          ),
      ],
    );
  }

  Widget _buildEntryList(BuildContext context, VaultController controller) {
    final folders = controller.visibleFolders;
    final files = controller.visibleFiles;
    final theme = Theme.of(context);

    if (folders.isEmpty && files.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              controller.isSearching
                  ? Icons.search_off_outlined
                  : Icons.folder_open_outlined,
              size: 40,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 18),
            Text(
              controller.isSearching ? '没有匹配的文件或文件夹' : '这个文件夹是空的',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              controller.isSearching ? '尝试更换关键词。' : '把文件或文件夹拖进窗口，或用右上角的「导入」按钮。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (!controller.isSearching) ...[
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: controller.busy
                    ? null
                    : () => _importViaPicker(controller),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('导入文件'),
              ),
            ],
          ],
        ),
      );
    }

    final itemCount = folders.length + files.length;
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: itemCount,
      itemBuilder: (context, i) {
        if (i < folders.length) {
          final folder = folders[i];
          final count =
              (controller.index?.childFolders(folder.id).length ?? 0) +
              (controller.index?.childFiles(folder.id).length ?? 0);
          return _EntryTile(
            icon: controller.currentFolderId == folder.id
                ? Icons.folder_open_outlined
                : Icons.folder_outlined,
            iconColor: theme.colorScheme.primary,
            title: folder.name,
            subtitle: controller.isSearching
                ? controller.index?.folderPathDisplay(folder.id) ?? ''
                : '',
            meta: '$count 项',
            selected: controller.isSelected(folder.id),
            onTap: () => controller.openFolder(folder.id),
            onToggle: () => controller.toggleSelection(folder.id),
            menuItems: _menuItems(isFolder: true),
            onMenuSelected: (action) => _handleAction(
              controller,
              id: folder.id,
              isFolder: true,
              action: action,
            ),
            onSecondaryTap: (position) => _showContextMenu(
              context,
              controller,
              position: position,
              id: folder.id,
              isFolder: true,
            ),
          );
        }

        final file = files[i - folders.length];
        final path = controller.index?.folderPathDisplay(file.parentId) ?? '';
        return _EntryTile(
          icon: fileTypeIcon(file.name),
          iconColor: theme.colorScheme.onSurfaceVariant,
          title: file.name,
          subtitle: controller.isSearching ? path : '',
          meta:
              '${formatBytes(file.size)} · ${formatDateShort(file.modifiedAt)}',
          selected: controller.isSelected(file.id),
          onTap: () => controller.openFile(file.id),
          onToggle: () => controller.toggleSelection(file.id),
          menuItems: _menuItems(isFolder: false),
          onMenuSelected: (action) => _handleAction(
            controller,
            id: file.id,
            isFolder: false,
            action: action,
          ),
          onSecondaryTap: (position) => _showContextMenu(
            context,
            controller,
            position: position,
            id: file.id,
            isFolder: false,
          ),
        );
      },
    );
  }

  // ------------------------------------------------------------------ actions

  Future<void> _createFolder(VaultController controller) async {
    final name = await showNameDialog(
      context,
      title: '新建文件夹',
      label: '文件夹名称',
      confirmLabel: '创建',
      helperText: '非法字符会被替换；重名会自动追加序号',
    );
    if (name == null || !mounted) return;
    await controller.createFolder(name);
  }

  Future<Directory> _createImportStagingDirectory() async {
    final root = Directory(p.join(Directory.systemTemp.path, 'HideFiles'));
    await root.create(recursive: true);
    final directory = Directory(
      p.join(root.path, 'import-${DateTime.now().microsecondsSinceEpoch}'),
    );
    await directory.create(recursive: true);
    return directory;
  }

  Future<void> _deleteStagingDirectory(Directory? directory) async {
    if (directory == null) return;
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // Leftovers are removed on the next startup.
    }
  }

  Future<void> _importViaPicker(VaultController controller) async {
    if (controller.busy) return;
    Directory? staging;
    try {
      staging = await _createImportStagingDirectory();
      final picked = await ShellPicker().pickFiles(staging.path);
      if (picked == null || !mounted) return;
      final staged = picked.staged;
      final options = await showImportOptionsDialog(
        context,
        fileCount: picked.paths.length,
        allowDeleteSource: !staged,
      );
      if (options == null || !mounted) return;
      await controller.importPaths(
        picked.paths,
        deleteSource: options.deleteSource && !staged,
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('无法打开文件选择器：$error')));
    } finally {
      await _deleteStagingDirectory(staging);
    }
  }

  Future<void> _importFolder(VaultController controller) async {
    if (controller.busy) return;
    Directory? staging;
    try {
      staging = await _createImportStagingDirectory();
      final picked = await ShellPicker().pickFolder(staging.path);
      if (picked == null || !mounted) return;
      final staged = picked.staged;
      final options = await showImportOptionsDialog(
        context,
        fileCount: 1,
        folderMode: true,
        allowDeleteSource: !staged,
      );
      if (options == null || !mounted) return;
      await controller.importPaths(
        picked.paths,
        deleteSource: options.deleteSource && !staged,
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('无法打开文件夹选择器：$error')));
    } finally {
      await _deleteStagingDirectory(staging);
    }
  }

  Future<void> _importDropped(
    VaultController controller,
    List<String> paths,
  ) async {
    if (paths.isEmpty || controller.busy) return;
    final valid = <String>[];
    for (final path in paths) {
      final stat = await FileStat.stat(path);
      if (stat.type == FileSystemEntityType.file ||
          stat.type == FileSystemEntityType.directory) {
        valid.add(path);
      }
    }
    if (valid.isNotEmpty) {
      await controller.importPaths(valid, deleteSource: false);
    }
  }

  Future<void> _exportFile(
    VaultController controller,
    FileRecord record,
  ) async {
    if (controller.busy) return;
    FileSaveLocation? location;
    try {
      location = await getSaveLocation(
        acceptedTypeGroups: const [_allFilesTypeGroup],
        suggestedName: record.name,
        confirmButtonText: '导出',
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('无法打开保存对话框：$error')));
      return;
    }
    if (location == null || !mounted) return;
    await controller.exportFile(record.id, location.path);
  }

  Future<void> _renameEntry(VaultController controller, String id) async {
    final index = controller.index;
    if (index == null || controller.busy) return;
    final folder = index.folderOrNull(id);
    final file = index.fileOrNull(id);
    final currentName = folder?.name ?? file?.name;
    if (currentName == null) return;
    final name = await showNameDialog(
      context,
      title: folder != null ? '重命名文件夹' : '重命名文件',
      label: '新名称',
      initialValue: currentName,
      confirmLabel: '重命名',
      helperText: '非法字符会被替换；重名会自动追加序号',
    );
    if (name == null || !mounted) return;
    await controller.renameEntry(id, name);
  }

  Future<void> _moveEntries(VaultController controller, Set<String> ids) async {
    if (controller.busy) return;
    final target = await showMoveDialog(
      context,
      controller: controller,
      ids: ids,
    );
    if (target == null || !mounted) return;
    await controller.moveEntries(ids, target);
  }

  Future<void> _deleteEntries(
    VaultController controller,
    Set<String> ids,
  ) async {
    final index = controller.index;
    if (index == null || controller.busy) return;
    final folderCount = ids
        .where((id) => index.folderOrNull(id) != null)
        .length;
    final fileCount = ids.where((id) => index.fileOrNull(id) != null).length;
    final confirmed = await showDeleteConfirmDialog(
      context,
      folderCount: folderCount,
      fileCount: fileCount,
    );
    if (!confirmed || !mounted) return;
    await controller.deleteEntries(ids);
  }

  Future<void> _handleAction(
    VaultController controller, {
    required String id,
    required bool isFolder,
    required String action,
  }) async {
    switch (action) {
      case 'open':
        if (isFolder) {
          controller.openFolder(id);
        } else {
          await controller.openFile(id);
        }
      case 'export':
        final file = controller.index?.fileOrNull(id);
        if (file != null) await _exportFile(controller, file);
      case 'rename':
        await _renameEntry(controller, id);
      case 'move':
        await _moveEntries(controller, {id});
      case 'delete':
        await _deleteEntries(controller, {id});
    }
  }

  Future<void> _showContextMenu(
    BuildContext context,
    VaultController controller, {
    required Offset position,
    required String id,
    required bool isFolder,
  }) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        overlay.size.width - position.dx,
        overlay.size.height - position.dy,
      ),
      items: _menuItems(isFolder: isFolder),
    );
    if (action != null && mounted) {
      await _handleAction(
        controller,
        id: id,
        isFolder: isFolder,
        action: action,
      );
    }
  }

  List<PopupMenuEntry<String>> _menuItems({required bool isFolder}) => [
    _menuEntry(
      'open',
      isFolder ? Icons.folder_open_outlined : Icons.open_in_new,
      isFolder ? '打开' : '打开（系统应用）',
    ),
    if (!isFolder) _menuEntry('export', Icons.save_alt, '导出…'),
    _menuEntry('rename', Icons.drive_file_rename_outline, '重命名'),
    _menuEntry('move', Icons.drive_file_move_outline, '移动到…'),
    const PopupMenuDivider(),
    _menuEntry('delete', Icons.delete_outline, '删除'),
  ];

  PopupMenuEntry<String> _menuEntry(
    String value,
    IconData icon,
    String label,
  ) => PopupMenuItem<String>(
    value: value,
    child: Row(
      children: [Icon(icon, size: 18), const SizedBox(width: 12), Text(label)],
    ),
  );

  // ----------------------------------------------------------------- messages

  void _consumeMessages(VaultController controller) {
    final info = controller.infoMessage;
    if (info == null) {
      _scheduledInfo = null;
    } else if (_scheduledInfo != info) {
      _scheduledInfo = info;
      _showSnack(controller, info, isError: false);
    }
    final error = controller.errorMessage;
    if (error == null) {
      _scheduledError = null;
    } else if (_scheduledError != error) {
      _scheduledError = error;
      _showSnack(controller, error, isError: true);
    }
  }

  void _showSnack(
    VaultController controller,
    String message, {
    required bool isError,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final colorScheme = Theme.of(context).colorScheme;
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            message,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: isError ? TextStyle(color: colorScheme.onError) : null,
          ),
          backgroundColor: isError ? colorScheme.error : null,
          duration: const Duration(seconds: 4),
        ),
      );
      if (isError) {
        controller.clearError();
      } else {
        controller.clearInfoMessage();
      }
    });
  }
}

// -------------------------------------------------------------------- widgets

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.searchController, required this.controller});

  final TextEditingController searchController;
  final VaultController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 16, 8),
      child: Row(
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: TextField(
              controller: searchController,
              onChanged: controller.setSearchQuery,
              style: theme.textTheme.bodyMedium,
              decoration: InputDecoration(
                hintText: '搜索保险库',
                hintStyle: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                isDense: true,
                contentPadding: const EdgeInsets.only(bottom: 8),
                prefixIcon: const Icon(Icons.search, size: 18),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 26,
                  minHeight: 24,
                ),
                suffixIcon: controller.searchQuery.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除搜索',
                        icon: const Icon(Icons.close, size: 16),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                        onPressed: () {
                          searchController.clear();
                          controller.setSearchQuery('');
                        },
                      ),
                suffixIconConstraints: const BoxConstraints(
                  minWidth: 28,
                  minHeight: 24,
                ),
                border: UnderlineInputBorder(
                  borderSide: BorderSide(color: colorScheme.outlineVariant),
                ),
                enabledBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: colorScheme.outlineVariant),
                ),
                focusedBorder: UnderlineInputBorder(
                  borderSide: BorderSide(
                    color: colorScheme.primary,
                    width: 1.2,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 20),
          PopupMenuButton<EntrySortField>(
            tooltip: '排序',
            onSelected: controller.toggleSort,
            itemBuilder: (_) => [
              for (final field in EntrySortField.values)
                CheckedPopupMenuItem<EntrySortField>(
                  value: field,
                  checked: controller.sortField == field,
                  child: Text(_sortLabel(field)),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '按${_sortLabel(controller.sortField)}',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    controller.sortAscending
                        ? Icons.arrow_upward
                        : Icons.arrow_downward,
                    size: 14,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
          Text(
            '${controller.visibleFolders.length} 文件夹 · '
            '${controller.visibleFiles.length} 文件',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
            onPressed: controller.busy ? null : controller.selectAllVisible,
            child: const Text('全选'),
          ),
        ],
      ),
    );
  }

  static String _sortLabel(EntrySortField field) => switch (field) {
    EntrySortField.name => '名称',
    EntrySortField.size => '大小',
    EntrySortField.modified => '修改时间',
  };
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.controller,
    required this.onExport,
    required this.onMove,
    required this.onDelete,
  });

  final VaultController controller;
  final ValueChanged<FileRecord> onExport;
  final VoidCallback onMove;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final ids = controller.selection;
    final singleFile = ids.length == 1
        ? controller.index?.fileOrNull(ids.first)
        : null;
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: colorScheme.onPrimary,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    );
    return Material(
      color: colorScheme.primary,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          child: Row(
            children: [
              Text(
                '已选择 ${ids.length} 项',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colorScheme.onPrimary,
                ),
              ),
              const Spacer(),
              if (singleFile != null)
                TextButton.icon(
                  style: buttonStyle,
                  onPressed: () => onExport(singleFile),
                  icon: const Icon(Icons.save_alt, size: 16),
                  label: const Text('导出'),
                ),
              TextButton.icon(
                style: buttonStyle,
                onPressed: onMove,
                icon: const Icon(Icons.drive_file_move_outline, size: 16),
                label: const Text('移动'),
              ),
              TextButton.icon(
                style: buttonStyle,
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline, size: 16),
                label: const Text('删除'),
              ),
              const SizedBox(width: 4),
              TextButton(
                style: buttonStyle,
                onPressed: controller.clearSelection,
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Breadcrumbs extends StatelessWidget {
  const _Breadcrumbs({required this.controller});

  final VaultController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (controller.isSearching) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.search,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Text('搜索结果', style: theme.textTheme.titleMedium),
        ],
      );
    }
    final crumbs = controller.breadcrumbs;
    if (crumbs.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < crumbs.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  '/',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.outline,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            _Crumb(
              name: crumbs[i].name,
              isLast: i == crumbs.length - 1,
              onTap: () => controller.openFolder(crumbs[i].id),
            ),
          ],
        ],
      ),
    );
  }
}

class _Crumb extends StatelessWidget {
  const _Crumb({required this.name, required this.isLast, required this.onTap});

  final String name;
  final bool isLast;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: isLast ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          name,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: isLast ? FontWeight.w700 : FontWeight.w400,
            color: isLast
                ? theme.colorScheme.onSurface
                : theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.meta,
    required this.selected,
    required this.onTap,
    required this.onToggle,
    required this.menuItems,
    required this.onMenuSelected,
    this.onSecondaryTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String meta;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onToggle;
  final List<PopupMenuEntry<String>> menuItems;
  final ValueChanged<String> onMenuSelected;
  final ValueChanged<Offset>? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Material(
      color: selected
          ? colorScheme.primary.withValues(alpha: 0.05)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        hoverColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        onSecondaryTapUp: onSecondaryTap == null
            ? null
            : (details) => onSecondaryTap!(details.globalPosition),
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: colorScheme.outlineVariant, width: 0.6),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Container(
                width: 2,
                height: 26,
                color: selected ? colorScheme.primary : Colors.transparent,
              ),
              const SizedBox(width: 10),
              Checkbox(value: selected, onChanged: (_) => onToggle()),
              const SizedBox(width: 10),
              Icon(icon, size: 20, color: iconColor),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (meta.isNotEmpty)
                Text(
                  meta,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              const SizedBox(width: 6),
              PopupMenuButton<String>(
                tooltip: '更多操作',
                onSelected: onMenuSelected,
                itemBuilder: (_) => menuItems,
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Icon(Icons.more_vert, size: 18),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
