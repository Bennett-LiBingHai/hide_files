import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../state/vault_controller.dart';
import '../storage/windows_native.dart';
import 'widgets/common.dart';
import 'widgets/dialogs.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static const List<int> _autoLockChoices = [0, 1, 5, 15, 30, 60];

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Hairline(),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 48),
            children: [
              const SectionLabel('01', '外观'),
              const SizedBox(height: 4),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.brightness_6_outlined, size: 20),
                title: const Text('主题'),
                subtitle: Text(_themeDescription(controller.themeMode)),
                trailing: DropdownButton<ThemeMode>(
                  value: controller.themeMode,
                  underline: const SizedBox.shrink(),
                  onChanged: controller.busy
                      ? null
                      : (value) async {
                          if (value == null) return;
                          final ok = await controller.setThemeMode(value);
                          if (!context.mounted) return;
                          if (ok) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('主题已更新')),
                            );
                          }
                        },
                  items: const [
                    DropdownMenuItem(
                      value: ThemeMode.system,
                      child: Text('跟随系统'),
                    ),
                    DropdownMenuItem(value: ThemeMode.light, child: Text('浅色')),
                    DropdownMenuItem(value: ThemeMode.dark, child: Text('深色')),
                  ],
                ),
              ),
              const Hairline(),
              const SizedBox(height: 36),
              const SectionLabel('02', '安全'),
              const SizedBox(height: 4),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.timer_outlined, size: 20),
                title: const Text('自动锁定'),
                subtitle: Text(
                  _autoLockDescription(controller.autoLockMinutes),
                ),
                trailing: DropdownButton<int>(
                  value: controller.autoLockMinutes,
                  underline: const SizedBox.shrink(),
                  onChanged: controller.busy
                      ? null
                      : (value) async {
                          if (value == null) return;
                          final ok = await controller.setAutoLockMinutes(value);
                          if (!context.mounted) return;
                          if (ok) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('自动锁定时间已更新')),
                            );
                          }
                        },
                  items: [
                    for (final minutes in _autoLockChoices)
                      DropdownMenuItem<int>(
                        value: minutes,
                        child: Text(_autoLockChoiceLabel(minutes)),
                      ),
                  ],
                ),
              ),
              const Hairline(),
              if (controller.autoLockMinutes == 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    '关闭自动锁定会延长主密钥驻留在内存中的时间，不建议在共用电脑上使用。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.key_outlined, size: 20),
                title: const Text('修改主密码'),
                subtitle: const Text('重新包裹主密钥，已加密的文件保持不变'),
                onTap: controller.busy
                    ? null
                    : () async {
                        final changed = await showChangePasswordDialog(context);
                        if (changed == true && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('主密码已修改')),
                          );
                        }
                      },
              ),
              const Hairline(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.cleaning_services_outlined, size: 20),
                title: const Text('清理临时文件'),
                subtitle: const Text('删除「打开」文件时产生的明文副本'),
                onTap: controller.busy
                    ? null
                    : () async {
                        final ok = await controller.cleanupTempFiles();
                        if (ok && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('临时文件已清理')),
                          );
                        }
                      },
              ),
              const Hairline(),
              const SizedBox(height: 36),
              const SectionLabel('03', '存储'),
              const SizedBox(height: 4),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_outlined, size: 20),
                title: const Text('数据目录'),
                subtitle: SelectableText(
                  controller.vaultDirectory,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                trailing: IconButton(
                  tooltip: '在资源管理器中打开',
                  icon: const Icon(Icons.open_in_new, size: 18),
                  onPressed: controller.busy
                      ? null
                      : () => _openDataFolder(context, controller),
                ),
              ),
              const Hairline(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.swap_horiz, size: 20),
                title: const Text('移动保险库…'),
                subtitle: const Text('把加密数据复制到新位置并切换，可选择保留旧副本'),
                onTap: controller.busy
                    ? null
                    : () => _moveVault(context, controller),
              ),
              const Hairline(),
              const SizedBox(height: 36),
              const SectionLabel('04', '外部访问'),
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('本地 HTTP 只读接口'),
                subtitle: const Text('仅监听 127.0.0.1；锁定或退出应用时自动停止'),
                value: controller.externalAccessEnabled,
                onChanged: controller.busy
                    ? null
                    : (value) async {
                        final ok = await controller.setExternalAccessEnabled(
                          value,
                        );
                        if (!context.mounted) return;
                        if (ok) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(value ? '外部访问已开启' : '外部访问已关闭'),
                            ),
                          );
                        }
                      },
              ),
              const Hairline(),
              if (controller.externalAccessEnabled) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.link, size: 20),
                  title: const Text('接口地址'),
                  subtitle: SelectableText(
                    controller.externalAccessBaseUrl ??
                        (controller.externalAccessError ?? '正在启动…'),
                  ),
                  trailing: controller.externalAccessBaseUrl == null
                      ? null
                      : IconButton(
                          tooltip: '复制地址',
                          icon: const Icon(Icons.copy, size: 18),
                          onPressed: () => _copy(
                            context,
                            controller.externalAccessBaseUrl!,
                            '接口地址',
                          ),
                        ),
                ),
                const Hairline(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.key_outlined, size: 20),
                  title: const Text('访问密钥'),
                  subtitle: SelectableText(
                    controller.externalAccessToken ?? '解锁后可用',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: '复制密钥',
                        icon: const Icon(Icons.copy, size: 18),
                        onPressed: controller.externalAccessToken == null
                            ? null
                            : () => _copy(
                                context,
                                controller.externalAccessToken!,
                                '访问密钥',
                              ),
                      ),
                      IconButton(
                        tooltip: '重新生成密钥',
                        icon: const Icon(Icons.refresh, size: 18),
                        onPressed: controller.busy
                            ? null
                            : () => _regenerateKey(context, controller),
                      ),
                    ],
                  ),
                ),
                const Hairline(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '请求需携带 Authorization: Bearer <密钥>（也可使用 ?key=<密钥>）。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'GET /v1/files?parentId=f_root&search=关键词',
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(
                        'GET /v1/files/<id>',
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(
                        'GET /v1/files/<id>/content · 支持 Range，可直接作为播放地址',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '任何拿到密钥的本机程序，在保险库解锁期间都能读取全部文件；'
                        '不要把密钥交给不可信的程序。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ],
                  ),
                ),
                const Hairline(),
              ],
              const SizedBox(height: 36),
              const SectionLabel('05', '安全说明'),
              const SizedBox(height: 16),
              const SecurityNotes(
                title: '请了解以下限制',
                notes: [
                  '隐藏目录属性只是伪装：在资源管理器开启「显示隐藏项目」后仍可看到数据目录，真正的保护是加密。',
                  '主密码无法找回，没有后门或恢复密钥。忘记密码等于永久失去文件。',
                  '修改密码不会重新加密文件；掌握旧密码和旧 vault.meta 副本的人仍可能解出当前数据。',
                  '使用系统默认程序「打开」文件时，会在 %TEMP% 生成明文副本；应用会在锁定和退出时尽力清理，但被其他程序占用时可能残留。',
                  '导出的文件是明文，之后不再受本应用保护。',
                  '解锁期间，主密钥与文件名索引驻留在进程内存中，具备同等权限的进程或恶意软件可能读取。',
                  '保险库的存在、文件数量与补齐后的大小仍可从磁盘观察到；文件名与目录结构已加密。',
                  'SSD、系统备份和卷影副本中的已删除数据可能残留；自动备份软件也可能复制保险库目录。',
                ],
              ),
              const SizedBox(height: 36),
              const SectionLabel('06', '关于'),
              const SizedBox(height: 4),
              const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.shield_outlined, size: 20),
                title: Text('Hide Files'),
                subtitle: Text('AES-256-GCM · Argon2id · 版本 1.0.0'),
              ),
              const Hairline(),
            ],
          ),
        ),
      ),
    );
  }

  void _openDataFolder(BuildContext context, VaultController controller) {
    if (!openWithDefaultApplication(controller.vaultDirectory)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法打开数据目录')));
    }
  }

  Future<void> _copy(BuildContext context, String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('$label 已复制')));
  }

  Future<void> _regenerateKey(
    BuildContext context,
    VaultController controller,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('重新生成访问密钥？'),
        content: const Text('旧密钥将立即失效，使用旧密钥的外部程序需要更新为新密钥。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('重新生成'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final ok = await controller.regenerateExternalAccessKey();
    if (ok && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('访问密钥已更新')));
    }
  }

  Future<void> _moveVault(
    BuildContext context,
    VaultController controller,
  ) async {
    String? picked;
    try {
      picked = await getDirectoryPath(confirmButtonText: '选择新的存储位置');
    } on Object catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('无法打开文件夹选择器：$error')));
      return;
    }
    if (picked == null || !context.mounted) return;
    final target = picked;
    final options = await showMoveVaultDialog(
      context,
      currentBaseDir: controller.currentBaseDir,
      targetBaseDir: target,
    );
    if (options == null || !context.mounted) return;
    final moved = await controller.moveVaultTo(
      newBaseDir: target,
      keepOldCopy: options.keepOldCopy,
    );
    if (moved && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保险库已移动到：${controller.vaultDirectory}')),
      );
    }
  }

  static String _themeDescription(ThemeMode mode) => switch (mode) {
    ThemeMode.dark => '当前：深色',
    ThemeMode.light => '当前：浅色',
    ThemeMode.system => '当前：跟随系统',
  };

  static String _autoLockChoiceLabel(int minutes) => switch (minutes) {
    0 => '从不',
    60 => '1 小时',
    _ => '$minutes 分钟',
  };

  static String _autoLockDescription(int minutes) =>
      minutes <= 0 ? '当前：从不自动锁定' : '无操作 $minutes 分钟后自动锁定';
}
