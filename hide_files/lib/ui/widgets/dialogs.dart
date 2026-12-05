import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../domain/models.dart';
import '../../state/vault_controller.dart';

Future<String?> showNameDialog(
  BuildContext context, {
  required String title,
  String label = '名称',
  String initialValue = '',
  String confirmLabel = '确定',
  String? helperText,
}) {
  return showDialog<String>(
    context: context,
    useRootNavigator: false,
    builder: (_) => _NameDialog(
      title: title,
      label: label,
      initialValue: initialValue,
      confirmLabel: confirmLabel,
      helperText: helperText,
    ),
  );
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.label,
    required this.initialValue,
    required this.confirmLabel,
    this.helperText,
  });

  final String title;
  final String label;
  final String initialValue;
  final String confirmLabel;
  final String? helperText;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) {
      setState(() => _error = '名称不能为空');
      return;
    }
    if (value.length > 255) {
      setState(() => _error = '名称过长');
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 400,
        child: TextField(
          controller: _controller,
          autofocus: true,
          onSubmitted: (_) => _submit(),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(
            labelText: widget.label,
            helperText: widget.helperText,
            errorText: _error,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

Future<bool> showDeleteConfirmDialog(
  BuildContext context, {
  required int folderCount,
  required int fileCount,
}) async {
  final theme = Theme.of(context);
  final result = await showDialog<bool>(
    context: context,
    useRootNavigator: false,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(Icons.delete_forever_outlined, color: theme.colorScheme.error),
      title: const Text('确认删除？'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_deleteMessage(folderCount, fileCount)),
            const SizedBox(height: 12),
            Text(
              '删除的内容无法从保险库中恢复。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  return result ?? false;
}

String _deleteMessage(int folderCount, int fileCount) {
  final parts = <String>[];
  if (folderCount > 0) {
    parts.add('$folderCount 个文件夹（包含其中的全部内容）');
  }
  if (fileCount > 0) {
    parts.add('$fileCount 个文件');
  }
  if (parts.isEmpty) return '没有可删除的项目。';
  return '将删除 ${parts.join('和')}。';
}

Future<String?> showMoveDialog(
  BuildContext context, {
  required VaultController controller,
  required Set<String> ids,
}) {
  final index = controller.index;
  if (index == null) return Future.value(null);

  final disabled = <String>{};
  for (final id in ids) {
    if (index.folderOrNull(id) != null) {
      for (final folder in index.folders) {
        if (index.isFolderInSubtree(folder.id, id)) {
          disabled.add(folder.id);
        }
      }
    }
  }

  final folders = List<FolderRecord>.of(index.folders)
    ..sort(
      (a, b) => index
          .folderPathDisplay(a.id)
          .toLowerCase()
          .compareTo(index.folderPathDisplay(b.id).toLowerCase()),
    );

  return showDialog<String>(
    context: context,
    useRootNavigator: false,
    builder: (dialogContext) => AlertDialog(
      title: const Text('移动到…'),
      content: SizedBox(
        width: 460,
        height: 420,
        child: ListView.builder(
          itemCount: folders.length,
          itemBuilder: (context, i) {
            final folder = folders[i];
            final isDisabled = disabled.contains(folder.id);
            return ListTile(
              enabled: !isDisabled,
              leading: Icon(
                folder.isRoot
                    ? Icons.folder_special_outlined
                    : Icons.folder_outlined,
              ),
              title: Text(
                index.folderPathDisplay(folder.id),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: isDisabled ? const Text('不能移动到此处') : null,
              onTap: isDisabled
                  ? null
                  : () => Navigator.of(dialogContext).pop(folder.id),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('取消'),
        ),
      ],
    ),
  );
}

class ImportOptions {
  const ImportOptions({required this.deleteSource});

  final bool deleteSource;
}

Future<ImportOptions?> showImportOptionsDialog(
  BuildContext context, {
  required int fileCount,
  bool folderMode = false,
  bool allowDeleteSource = true,
}) {
  return showDialog<ImportOptions>(
    context: context,
    useRootNavigator: false,
    builder: (_) => _ImportOptionsDialog(
      fileCount: fileCount,
      folderMode: folderMode,
      allowDeleteSource: allowDeleteSource,
    ),
  );
}

class _ImportOptionsDialog extends StatefulWidget {
  const _ImportOptionsDialog({
    required this.fileCount,
    this.folderMode = false,
    this.allowDeleteSource = true,
  });

  final int fileCount;
  final bool folderMode;
  final bool allowDeleteSource;

  @override
  State<_ImportOptionsDialog> createState() => _ImportOptionsDialogState();
}

class _ImportOptionsDialogState extends State<_ImportOptionsDialog> {
  bool _deleteSource = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('导入文件'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.folderMode
                  ? '将把所选文件夹及其中的全部内容加密导入到当前文件夹。'
                  : '将把 ${widget.fileCount} 个文件加密导入到当前文件夹。',
            ),
            const SizedBox(height: 8),
            if (widget.allowDeleteSource)
              CheckboxListTile(
                value: _deleteSource,
                onChanged: (value) =>
                    setState(() => _deleteSource = value ?? false),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('导入后删除源文件'),
                subtitle: Text(
                  widget.folderMode
                      ? '成功导入的文件会被删除；空的源文件夹也会被清理'
                      : '源文件只会在保险库写入成功后删除',
                ),
              )
            else
              Text(
                '从便携设备选择的内容会先复制到本机临时目录，'
                '导入完成后自动清理；手机中的原件不会被删除。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            if (_deleteSource)
              Text(
                '删除源文件后无法通过此应用恢复原位置。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context)
                  .pop(ImportOptions(deleteSource: _deleteSource)),
          child: const Text('导入'),
        ),
      ],
    );
  }
}

Future<bool?> showChangePasswordDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    useRootNavigator: false,
    builder: (_) => const _ChangePasswordDialog(),
  );
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog();

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<VaultController>().clearError();
    });
  }

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final controller = context.read<VaultController>();
    if (_current.text.isEmpty) {
      setState(() => _validationError = '请输入当前密码');
      return;
    }
    if (_next.text.length < 8) {
      setState(() => _validationError = '新密码至少需要 8 个字符');
      return;
    }
    if (_next.text != _confirm.text) {
      setState(() => _validationError = '两次输入的新密码不一致');
      return;
    }
    setState(() => _validationError = null);
    final ok = await controller.changePassword(
      currentPassword: _current.text,
      newPassword: _next.text,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final theme = Theme.of(context);
    final busy = controller.busy;
    final error = _validationError ?? controller.errorMessage;
    return AlertDialog(
      title: const Text('修改主密码'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _current,
              obscureText: _obscure,
              enabled: !busy,
              decoration: const InputDecoration(labelText: '当前密码'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _next,
              obscureText: _obscure,
              enabled: !busy,
              onChanged: (_) => controller.clearError(),
              decoration: const InputDecoration(
                labelText: '新密码',
                helperText: '至少 8 个字符',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _confirm,
              obscureText: _obscure,
              enabled: !busy,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: '确认新密码',
                suffixIcon: IconButton(
                  tooltip: _obscure ? '显示密码' : '隐藏密码',
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '旧密码将立即失效。修改密码不会重新加密已有文件。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  error,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: busy ? null : _submit,
          child: busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('修改'),
        ),
      ],
    );
  }
}

class MoveVaultOptions {
  const MoveVaultOptions({required this.keepOldCopy});

  final bool keepOldCopy;
}

Future<MoveVaultOptions?> showMoveVaultDialog(
  BuildContext context, {
  required String currentBaseDir,
  required String targetBaseDir,
}) {
  return showDialog<MoveVaultOptions>(
    context: context,
    useRootNavigator: false,
    builder: (_) => _MoveVaultDialog(
      currentBaseDir: currentBaseDir,
      targetBaseDir: targetBaseDir,
    ),
  );
}

class _MoveVaultDialog extends StatefulWidget {
  const _MoveVaultDialog({
    required this.currentBaseDir,
    required this.targetBaseDir,
  });

  final String currentBaseDir;
  final String targetBaseDir;

  @override
  State<_MoveVaultDialog> createState() => _MoveVaultDialogState();
}

class _MoveVaultDialogState extends State<_MoveVaultDialog> {
  bool _keepOldCopy = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('移动保险库'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('当前位置', style: theme.textTheme.labelMedium),
            SelectableText(
              widget.currentBaseDir,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Text('新位置', style: theme.textTheme.labelMedium),
            SelectableText(
              widget.targetBaseDir,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Text(
              '加密数据会复制到新位置下的 vault 文件夹，校验可解密后才切换。'
              '移动过程中请勿关闭应用。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            CheckboxListTile(
              value: _keepOldCopy,
              onChanged: (value) =>
                  setState(() => _keepOldCopy = value ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('保留旧位置的副本（不删除）'),
            ),
            if (!_keepOldCopy)
              Text(
                '切换成功后，旧位置的 vault 文件夹会被删除。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context)
                  .pop(MoveVaultOptions(keepOldCopy: _keepOldCopy)),
          child: const Text('移动'),
        ),
      ],
    );
  }
}
