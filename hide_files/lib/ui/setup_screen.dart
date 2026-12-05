import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../core/constants.dart';
import '../state/vault_controller.dart';
import 'widgets/common.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  bool _acknowledged = false;
  bool _showAcknowledgementError = false;
  String? _baseDir;
  bool _baseInitialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_baseInitialized) {
      _baseInitialized = true;
      _baseDir = context.read<VaultController>().defaultBaseDir;
    }
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _pickLocation() async {
    String? path;
    try {
      path = await getDirectoryPath(confirmButtonText: '选择存储位置');
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('无法打开文件夹选择器：$error')));
      return;
    }
    if (path == null || !mounted) return;
    final chosen = path;
    setState(() => _baseDir = p.normalize(chosen));
  }

  Future<void> _submit() async {
    final controller = context.read<VaultController>();
    if (controller.busy) return;
    setState(() => _showAcknowledgementError = !_acknowledged);
    if (!_formKey.currentState!.validate() || !_acknowledged) return;
    await controller.setupVault(_password.text, baseDir: _baseDir);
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
            padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1040),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 860;
                  final intro = _buildIntro(theme);
                  final form = _buildForm(theme, controller, busy);
                  if (!wide) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        intro,
                        const SizedBox(height: 36),
                        const Hairline(),
                        const SizedBox(height: 28),
                        form,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: intro),
                      const SizedBox(width: 64),
                      Expanded(flex: 6, child: form),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIntro(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Wordmark(),
        const SizedBox(height: 36),
        Text(
          '创建保险库',
          style: theme.textTheme.displaySmall?.copyWith(height: 1.1),
        ),
        const SizedBox(height: 16),
        Text(
          '文件内容与文件名都会以 AES-256 加密保存在本机，'
          '只有在本应用中输入主密码才能查看。',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.7,
          ),
        ),
        const SizedBox(height: 28),
        const SecurityNotes(
          notes: [
            '主密码忘记后无法找回，也没有恢复密钥或后门。',
            '隐藏目录属性只是伪装；加密才是真正的保护。',
            '使用系统程序「打开」文件时，会在临时目录产生明文副本。',
            '解锁期间主密钥驻留在内存中；离开电脑前请锁定。',
          ],
        ),
      ],
    );
  }

  Widget _buildForm(ThemeData theme, VaultController controller, bool busy) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionLabel('01', '主密码'),
          const SizedBox(height: 16),
          TextFormField(
            controller: _password,
            enabled: !busy,
            obscureText: _obscure,
            autofocus: true,
            textInputAction: TextInputAction.next,
            onChanged: (_) => controller.clearError(),
            decoration: InputDecoration(
              labelText: '主密码',
              helperText: '至少 ${VaultConstants.minPasswordLength} 个字符',
              prefixIcon: const Icon(Icons.key_outlined, size: 18),
              suffixIcon: IconButton(
                tooltip: _obscure ? '显示密码' : '隐藏密码',
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            validator: (value) {
              if (value == null ||
                  value.length < VaultConstants.minPasswordLength) {
                return '密码至少需要 ${VaultConstants.minPasswordLength} 个字符';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _confirm,
            enabled: !busy,
            obscureText: _obscure,
            textInputAction: TextInputAction.done,
            onChanged: (_) => controller.clearError(),
            onFieldSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              labelText: '确认主密码',
              prefixIcon: Icon(Icons.lock_outline, size: 18),
            ),
            validator: (value) => value != _password.text ? '两次输入的密码不一致' : null,
          ),
          const SizedBox(height: 24),
          const SectionLabel('02', '存储位置'),
          const SizedBox(height: 12),
          _buildLocationBlock(theme, controller, busy),
          const SizedBox(height: 24),
          const SectionLabel('03', '确认'),
          const SizedBox(height: 8),
          CheckboxListTile(
            value: _acknowledged,
            onChanged: busy
                ? null
                : (value) => setState(() {
                    _acknowledged = value ?? false;
                    if (_acknowledged) {
                      _showAcknowledgementError = false;
                    }
                  }),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              '我已了解：忘记主密码将永久无法恢复文件',
              style: theme.textTheme.bodySmall,
            ),
          ),
          if (_showAcknowledgementError)
            Text(
              '请先勾选确认，再创建保险库。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          if (controller.errorMessage != null)
            FormErrorText(controller.errorMessage!),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: busy ? null : _submit,
              icon: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add, size: 18),
              label: const Text('创建保险库'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocationBlock(
    ThemeData theme,
    VaultController controller,
    bool busy,
  ) {
    final base = _baseDir ?? controller.defaultBaseDir;
    final isDefault = p.equals(
      p.normalize(base),
      p.normalize(controller.defaultBaseDir),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: SelectableText(base, style: theme.textTheme.bodySmall),
              ),
              TextButton(
                onPressed: busy ? null : _pickLocation,
                child: const Text('更改…'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  '数据保存在该目录下的 vault 子文件夹中。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (!isDefault)
                TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(
                          () => _baseDir = controller.defaultBaseDir,
                        ),
                  child: const Text('恢复默认'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
