import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../state/vault_controller.dart';
import 'home_screen.dart';
import 'lock_screen.dart';
import 'missing_location_screen.dart';
import 'setup_screen.dart';
import 'widgets/common.dart';

/// Routes between setup / locked / unlocked and records user activity for the
/// idle auto-lock timer.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  VaultController? _controller;
  bool _keyHandlerAdded = false;
  AppLifecycleListener? _lifecycleListener;
  AppPhase? _lastPhase;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = context.read<VaultController>();
    if (!identical(controller, _controller)) {
      if (_controller != null && _keyHandlerAdded) {
        HardwareKeyboard.instance.removeHandler(_onKeyEvent);
        _keyHandlerAdded = false;
      }
      _controller = controller;
    }
    if (!_keyHandlerAdded) {
      HardwareKeyboard.instance.addHandler(_onKeyEvent);
      _keyHandlerAdded = true;
    }
    _lifecycleListener ??= AppLifecycleListener(
      onExitRequested: _onExitRequested,
    );
  }

  bool _onKeyEvent(KeyEvent event) {
    _controller?.recordActivity();
    return false;
  }

  /// Locks the vault (and therefore deletes temp plaintext) before exiting.
  /// Best effort: forced termination cannot be intercepted.
  Future<AppExitResponse> _onExitRequested() async {
    try {
      await _controller?.lock();
    } on Object {
      // Never block exit on cleanup failure.
    }
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    if (_keyHandlerAdded) {
      HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<VaultController>();
    if (_lastPhase != controller.phase) {
      final previous = _lastPhase;
      _lastPhase = controller.phase;
      if (previous == AppPhase.unlocked &&
          controller.phase != AppPhase.unlocked) {
        // Don't leave snackbars (which may mention file names) on the lock
        // screen.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
          }
        });
      }
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => controller.recordActivity(),
      child: switch (controller.phase) {
        AppPhase.loading => const _LoadingScreen(),
        AppPhase.setup => const SetupScreen(),
        AppPhase.locked => const LockScreen(),
        AppPhase.missingLocation => const MissingLocationScreen(),
        AppPhase.unlocked => Navigator(
          key: ValueKey('unlocked-${controller.sessionId}'),
          onGenerateRoute: (settings) => MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => const HomeScreen(),
          ),
        ),
      },
    );
  }
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Wordmark(),
            const SizedBox(height: 28),
            SizedBox(
              width: 120,
              child: LinearProgressIndicator(
                minHeight: 2,
                backgroundColor: theme.colorScheme.outlineVariant,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '正在载入…',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
