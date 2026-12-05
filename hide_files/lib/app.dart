import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'state/vault_controller.dart';
import 'ui/auth_gate.dart';
import 'ui/window_theme.dart';

/// International Klein Blue, the single accent of the Swiss style system.
const Color _inkBlue = Color(0xFF002FA7);
const Color _inkBlueDark = Color(0xFF7D9BFF);

ThemeData buildHideFilesTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final accent = isDark ? _inkBlueDark : _inkBlue;

  final baseScheme = ColorScheme.fromSeed(
    seedColor: _inkBlue,
    brightness: brightness,
  );

  final scheme = baseScheme.copyWith(
    primary: accent,
    onPrimary: isDark ? const Color(0xFF06122E) : Colors.white,
    secondary: isDark ? const Color(0xFFB9C4EA) : const Color(0xFF3B4B80),
    surface: isDark ? const Color(0xFF0D0E10) : const Color(0xFFFBFBF9),
    onSurface: isDark ? const Color(0xFFEDEDEA) : const Color(0xFF111111),
    onSurfaceVariant: isDark
        ? const Color(0xFF9A9CA3)
        : const Color(0xFF6B6B66),
    surfaceContainerLowest: isDark ? const Color(0xFF08090B) : Colors.white,
    surfaceContainerLow: isDark
        ? const Color(0xFF121316)
        : const Color(0xFFF6F6F3),
    surfaceContainerHighest: isDark
        ? const Color(0xFF1B1C20)
        : const Color(0xFFEFEFEA),
    outline: isDark ? const Color(0xFF4A4D55) : const Color(0xFFB9B9B2),
    outlineVariant: isDark ? const Color(0xFF26282D) : const Color(0xFFE3E3DC),
    error: isDark ? const Color(0xFFFFB4AB) : const Color(0xFFB3261E),
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
  );

  final textTheme = base.textTheme
      .apply(
        fontFamilyFallback: const [
          'Microsoft YaHei UI',
          'Microsoft YaHei',
          'Segoe UI',
        ],
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      )
      .copyWith(
        displaySmall: base.textTheme.displaySmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -1.2,
        ),
        headlineMedium: base.textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.8,
        ),
        headlineSmall: base.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
        ),
        titleSmall: base.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.5),
        bodySmall: base.textTheme.bodySmall?.copyWith(height: 1.5),
        labelLarge: base.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
        labelMedium: base.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: 1.1,
        ),
      );

  const buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(2)),
  );

  return base.copyWith(
    textTheme: textTheme,
    scaffoldBackgroundColor: scheme.surface,
    canvasColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 58,
      titleTextStyle: textTheme.titleMedium,
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 0.6,
      space: 0.6,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: false,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(2),
        borderSide: BorderSide(color: scheme.outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(2),
        borderSide: BorderSide(color: scheme.outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(2),
        borderSide: BorderSide(color: scheme.primary, width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(2),
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(2),
        borderSide: BorderSide(color: scheme.error, width: 1.4),
      ),
      labelStyle: TextStyle(color: scheme.onSurfaceVariant),
      helperStyle: textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
      errorStyle: textTheme.bodySmall?.copyWith(color: scheme.error),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: buttonShape,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        textStyle: textTheme.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: buttonShape,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        side: BorderSide(color: scheme.outline),
        textStyle: textTheme.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: buttonShape,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        textStyle: textTheme.labelLarge,
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        shape: buttonShape,
        visualDensity: VisualDensity.compact,
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
      side: BorderSide(color: scheme.outline, width: 1.2),
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? scheme.primary
            : Colors.transparent,
      ),
      visualDensity: VisualDensity.compact,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(4)),
      ),
      textStyle: textTheme.bodyMedium,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(6)),
      ),
      titleTextStyle: textTheme.titleLarge,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurface),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: isDark
          ? const Color(0xFFE8E8E4)
          : const Color(0xFF111111),
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        color: isDark ? const Color(0xFF111111) : Colors.white,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(2)),
      ),
      elevation: 4,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(6),
      radius: const Radius.circular(3),
      thumbColor: WidgetStatePropertyAll(
        isDark ? const Color(0xFF3A3D44) : const Color(0xFFC9C9C2),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFFE8E8E4) : const Color(0xFF111111),
        borderRadius: BorderRadius.circular(2),
      ),
      textStyle: textTheme.bodySmall?.copyWith(
        color: isDark ? const Color(0xFF111111) : Colors.white,
      ),
      waitDuration: const Duration(milliseconds: 500),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.outlineVariant,
      linearMinHeight: 2,
    ),
    splashFactory: InkSparkle.splashFactory,
  );
}

class HideFilesApp extends StatelessWidget {
  const HideFilesApp({super.key});

  @override
  Widget build(BuildContext context) {
    final themeMode = context.watch<VaultController>().themeMode;
    return MaterialApp(
      title: 'Hide Files',
      debugShowCheckedModeBanner: false,
      theme: buildHideFilesTheme(Brightness.light),
      darkTheme: buildHideFilesTheme(Brightness.dark),
      themeMode: themeMode,
      builder: (context, child) {
        final theme = Theme.of(context);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          syncWindowTheme(theme);
        });
        return child ?? const SizedBox.shrink();
      },
      home: const AuthGate(),
    );
  }
}
