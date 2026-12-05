import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'state/vault_controller.dart';
import 'storage/vault_locator.dart';
import 'storage/windows_native.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (!acquireSingleInstance()) {
    runApp(
      const StartupMessageApp(
        title: 'Hide Files 已在运行',
        message: '同一时间只允许打开一个保险库实例。\n请切换到已打开的窗口。',
        icon: Icons.lock_clock_outlined,
      ),
    );
    return;
  }

  try {
    final controller = VaultController(locator: VaultLocator.windows());
    await controller.initialize();
    runApp(
      ChangeNotifierProvider.value(
        value: controller,
        child: const HideFilesApp(),
      ),
    );
  } on Object catch (error) {
    runApp(
      StartupMessageApp(
        title: '无法启动 Hide Files',
        message: describeError(error),
        icon: Icons.error_outline,
      ),
    );
  }
}

/// Minimal app shell used before the vault controller exists.
class StartupMessageApp extends StatelessWidget {
  const StartupMessageApp({
    super.key,
    required this.title,
    required this.message,
    this.icon = Icons.lock_outline,
  });

  final String title;
  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildHideFilesTheme(Brightness.light),
      darkTheme: buildHideFilesTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            body: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 56, color: theme.colorScheme.primary),
                      const SizedBox(height: 20),
                      Text(
                        title,
                        style: theme.textTheme.headlineSmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        message,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
