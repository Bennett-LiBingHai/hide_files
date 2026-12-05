import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/vault_controller.dart';
import 'widgets/common.dart';

class LockScreen extends StatefulWidget {
  const LockScreen({super.key});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _password = TextEditingController();
  bool _obscure = true;
  String? _localError;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final controller = context.read<VaultController>();
    if (controller.busy) return;
    final password = _password.text;
    if (password.isEmpty) {
      setState(() => _localError = '请输入主密码');
      return;
    }
    setState(() => _localError = null);
    final ok = await controller.unlock(password);
    if (!mounted) return;
    if (ok) {
      _password.clear();
    } else {
      _password.clear();
      setState(() => _localError = controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    final theme = Theme.of(context);
    final busy = controller.busy;
    final error =
        _localError ?? (controller.busy ? null : controller.errorMessage);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(40),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Wordmark(),
                  const SizedBox(height: 56),
                  Text(
                    '保险库已锁定',
                    style: theme.textTheme.displaySmall?.copyWith(height: 1.1),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '输入主密码以查看加密文件。',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 32),
                  const Hairline(),
                  const SizedBox(height: 32),
                  TextField(
                    controller: _password,
                    enabled: !busy,
                    obscureText: _obscure,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) {
                      if (_localError != null) {
                        setState(() => _localError = null);
                      }
                      controller.clearError();
                    },
                    onSubmitted: (_) => _unlock(),
                    decoration: InputDecoration(
                      labelText: '主密码',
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
                  ),
                  if (error != null) FormErrorText(error),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: busy ? null : _unlock,
                      icon: busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.lock_open_outlined, size: 18),
                      label: const Text('解锁'),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    '主密码无法找回。若忘记密码，保险库中的数据将无法恢复。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.6,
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
