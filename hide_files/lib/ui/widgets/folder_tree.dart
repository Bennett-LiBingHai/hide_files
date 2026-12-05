import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../domain/models.dart';
import '../../state/vault_controller.dart';
import 'common.dart';

/// Flat, indented folder index in the Swiss style: no cards, hairline rules,
/// a two-pixel accent bar on the current row.
class FolderTreePanel extends StatelessWidget {
  const FolderTreePanel({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final index = controller.index;
    if (index == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final nodes = <_FolderNode>[];
    void walk(String parentId, int depth) {
      if (depth > 64) return;
      for (final folder in index.childFolders(parentId)) {
        nodes.add(_FolderNode(folder, depth));
        walk(folder.id, depth + 1);
      }
    }

    walk(index.rootFolder.id, 0);

    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 16, 10),
          child: Text(
            '文件夹',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.only(left: 24, right: 16),
          child: Hairline(),
        ),
        const SizedBox(height: 6),
        _FolderTile(
          folder: index.rootFolder,
          depth: 0,
          selected: controller.currentFolderId == index.rootFolder.id,
          icon: controller.currentFolderId == index.rootFolder.id
              ? Icons.folder_open_outlined
              : Icons.folder_outlined,
        ),
        for (final node in nodes)
          _FolderTile(
            folder: node.folder,
            depth: node.depth + 1,
            selected: controller.currentFolderId == node.folder.id,
            icon: controller.currentFolderId == node.folder.id
                ? Icons.folder_open_outlined
                : Icons.folder_outlined,
          ),
      ],
    );
  }
}

class _FolderNode {
  const _FolderNode(this.folder, this.depth);

  final FolderRecord folder;
  final int depth;
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({
    required this.folder,
    required this.depth,
    required this.selected,
    required this.icon,
  });

  final FolderRecord folder;
  final int depth;
  final bool selected;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final controller = context.read<VaultController>();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return InkWell(
      onTap: () => controller.openFolder(folder.id),
      hoverColor: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      child: Container(
        height: 38,
        padding: EdgeInsets.only(left: 16 + depth * 14.0, right: 12),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: selected ? colorScheme.primary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: selected
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                folder.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? colorScheme.primary : colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
