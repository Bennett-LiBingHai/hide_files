import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hide_files/app.dart';
import 'package:hide_files/core/bytes.dart';
import 'package:hide_files/crypto/kdf.dart';
import 'package:hide_files/services/vault_service.dart';
import 'package:hide_files/state/vault_controller.dart';
import 'package:hide_files/storage/vault_locator.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

class _Harness {
  _Harness(this.tempDir, this.controller);

  final Directory tempDir;
  final VaultController controller;

  VaultService get service => controller.service;

  /// Must be called inside [WidgetTester.runAsync]: dart:io futures never
  /// complete inside the fake-async zone of a widget test.
  static Future<_Harness> create({bool missingLocation = false}) async {
    final tempDir = await Directory.systemTemp.createTemp(
      'hide_files_widget_test',
    );
    final locator = VaultLocator(
      configPath: p.join(tempDir.path, 'locator', 'location.json'),
      defaultBaseDir: p.join(tempDir.path, 'data'),
    );
    if (missingLocation) {
      await locator.setBase(p.join(tempDir.path, 'missing-drive'));
    }
    final controller = VaultController(
      locator: locator,
      serviceFactory: (paths) => VaultService(
        paths: paths,
        kdfFactory: () => KdfParams(
          salt: randomBytes(16),
          memoryKiB: 1024,
          iterations: 1,
          parallelism: 1,
        ),
      ),
      autoLockTick: Duration.zero,
    );
    await controller.initialize();
    return _Harness(tempDir, controller);
  }

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: controller,
        child: const HideFilesApp(),
      ),
    );
    await settleFrames(tester);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    final service = this.service;
    controller.dispose();
    await tester.runAsync(() async {
      try {
        await service.lock();
      } on Object {
        // Already locked.
      }
      await tempDir.delete(recursive: true);
    });
  }
}

/// Pumps a handful of frames without pumpAndSettle, which never settles while
/// a text field cursor or progress indicator is animating.
Future<void> settleFrames(WidgetTester tester, [int frames = 6]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<_Harness> _createHarness(
  WidgetTester tester, {
  bool missingLocation = false,
}) async {
  final harness = await tester.runAsync(
    () => _Harness.create(missingLocation: missingLocation),
  );
  return harness!;
}

/// Runs a real vault operation (Argon2id + file IO) outside fake async.
Future<void> runVaultOp(
  WidgetTester tester,
  Future<Object?> Function() operation,
) async {
  await tester.runAsync(() async {
    await operation();
  });
  await settleFrames(tester);
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

void main() {
  testWidgets('setup screen validates password length', (tester) async {
    final harness = await _createHarness(tester);
    await harness.pump(tester);

    expect(find.text('创建保险库'), findsWidgets);
    expect(find.text('存储位置'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'short');
    await tester.enterText(find.byType(TextFormField).at(1), 'short');
    await tapVisible(tester, find.byType(Checkbox));
    await tapVisible(tester, find.widgetWithText(FilledButton, '创建保险库'));
    await settleFrames(tester);

    expect(find.text('密码至少需要 8 个字符'), findsOneWidget);
    expect(harness.controller.phase, AppPhase.setup);

    await harness.finish(tester);
  });

  testWidgets('creates a vault and shows the empty home screen', (
    tester,
  ) async {
    final harness = await _createHarness(tester);
    await harness.pump(tester);

    await runVaultOp(
      tester,
      () => harness.controller.setupVault('password123'),
    );

    expect(harness.controller.phase, AppPhase.unlocked);
    expect(find.widgetWithText(FilledButton, '导入'), findsOneWidget);
    expect(find.byTooltip('锁定'), findsOneWidget);
    expect(find.text('这个文件夹是空的'), findsOneWidget);

    await harness.finish(tester);
  });

  testWidgets('new folder dialog opens and cancels', (tester) async {
    final harness = await _createHarness(tester);
    await harness.pump(tester);
    await runVaultOp(
      tester,
      () => harness.controller.setupVault('password123'),
    );

    await tester.tap(find.byTooltip('新建文件夹'));
    await settleFrames(tester);
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      '私人资料',
    );
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await settleFrames(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(harness.controller.index!.folders, hasLength(1));

    await harness.finish(tester);
  });

  testWidgets('locks and drops all file data from the widget tree', (
    tester,
  ) async {
    final harness = await _createHarness(tester);
    await harness.pump(tester);
    await runVaultOp(
      tester,
      () => harness.controller.setupVault('password123'),
    );

    await runVaultOp(tester, () => harness.controller.createFolder('私人资料'));
    expect(find.text('私人资料'), findsWidgets);

    await runVaultOp(tester, () => harness.controller.lock());

    expect(harness.controller.phase, AppPhase.locked);
    expect(find.text('保险库已锁定'), findsOneWidget);
    expect(find.text('私人资料'), findsNothing);

    await harness.finish(tester);
  });

  testWidgets('missing location screen offers recovery', (tester) async {
    final harness = await _createHarness(tester, missingLocation: true);
    await harness.pump(tester);

    expect(harness.controller.phase, AppPhase.missingLocation);
    expect(find.text('找不到保险库数据'), findsOneWidget);
    expect(find.text('选择保险库所在文件夹'), findsOneWidget);
    expect(find.text('重试当前位置'), findsOneWidget);

    await harness.finish(tester);
  });

  testWidgets('large window shows a labeled folder import button', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1770, 1110);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final harness = await _createHarness(tester);
    await harness.pump(tester);
    await runVaultOp(
      tester,
      () => harness.controller.setupVault('password123'),
    );

    expect(find.widgetWithText(OutlinedButton, '导入文件夹'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '导入'), findsOneWidget);

    await harness.finish(tester);
  });

  testWidgets('theme mode can be switched manually', (tester) async {
    final harness = await _createHarness(tester);
    await harness.pump(tester);
    await runVaultOp(
      tester,
      () => harness.controller.setupVault('password123'),
    );

    await runVaultOp(
      tester,
      () => harness.controller.setThemeMode(ThemeMode.dark),
    );

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.dark);

    await harness.finish(tester);
  });

  testWidgets('unlock rejects a wrong password and accepts the right one', (
    tester,
  ) async {
    final harness = await _createHarness(tester);
    await harness.pump(tester);
    await runVaultOp(
      tester,
      () => harness.controller.setupVault('password123'),
    );
    await runVaultOp(tester, () => harness.controller.lock());

    await tester.enterText(find.byType(TextField).first, 'wrong-password');
    await runVaultOp(tester, () => harness.controller.unlock('wrong-password'));

    expect(find.text('密码错误'), findsOneWidget);
    expect(harness.controller.phase, AppPhase.locked);

    await tester.enterText(find.byType(TextField).first, 'password123');
    await runVaultOp(tester, () => harness.controller.unlock('password123'));

    expect(harness.controller.phase, AppPhase.unlocked);
    expect(find.widgetWithText(FilledButton, '导入'), findsOneWidget);

    await harness.finish(tester);
  });
}
