import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/vault_controller.dart';
import 'widgets/common.dart';

/// Shown when the configured vault location is unavailable (moved drive,
/// deleted folder, or a corrupted location pointer).
class MissingLocationScreen extends StatefulWidget {
  const MissingLocationScreen({super.key});

  @override
  State<MissingLocationScreen> createState() => _MissingLocationScreenState();
}

class _MissingLocationScreenState extends State<MissingLocationScreen> {
  Future<void> _pickLocation() async {
    final controller = context.read<VaultController>();
    String? path;
    try {
      path = await getDirectoryPath(confirmButtonText: '选择保险库所在文件夹');
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('无法打开文件夹选择器：$error')));
      return;
    }
    if (path == null || !mounted) return;
    await controller.relinkLocation(path);
  }

  Future<void> _confirmUseDefault(VaultController controller) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('使用默认位置？'),
        content: const Text(
          '将清除当前的位置配置并改回默认目录。\n\n'
          '如果默认目录中没有保险库，将进入创建新保险库的流程；'
          '位于缺失位置的数据不会被删除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('使用默认位置'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await controller.useDefaultLocation();
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final theme = Theme.of(context);
    final busy = controller.busy;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(40),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Wordmark(),
                  const SizedBox(height: 48),
                  Text(
                    '找不到保险库数据',
                    style: theme.textTheme.displaySmall?.copyWith(height: 1.1),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '配置的位置不可用：',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant,
                      ),
                    ),
                    child: SelectableText(
                      controller.missingLocationPath,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    '如果保险库位于移动硬盘或网络位置，请先连接后点击「重试当前位置」。'
                    '如果保险库已被移动到别处，请选择包含 vault 子文件夹的新位置。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.7,
                    ),
                  ),
                  if (controller.errorMessage != null)
                    FormErrorText(controller.errorMessage!),
                  const SizedBox(height: 28),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: busy ? null : _pickLocation,
                      icon: const Icon(Icons.folder_open_outlined, size: 18),
                      label: const Text('选择保险库所在文件夹'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () => controller.retryMissingLocation(),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('重试当前位置'),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: TextButton(
                      onPressed: busy
                          ? null
                          : () => _confirmUseDefault(controller),
                      child: const Text('使用默认位置重新开始'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
