import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const MethodChannel _channel = MethodChannel('hide_files/window');
String? _lastApplied;

/// Keeps the native Windows title bar in sync with the resolved app theme.
void syncWindowTheme(ThemeData theme) {
  final dark = theme.brightness == Brightness.dark;
  final caption = _colorRef(theme.colorScheme.surface);
  final text = _colorRef(theme.colorScheme.onSurface);
  final key = '$dark|$caption|$text';
  if (_lastApplied == key) return;
  _lastApplied = key;
  unawaited(
    _channel
        .invokeMethod<void>('applyTheme', {
          'dark': dark,
          'caption': caption,
          'text': text,
        })
        .catchError((Object _) {
          // Channel is absent in tests / non-Windows builds; retry later.
          _lastApplied = null;
        }),
  );
}

/// Converts a Flutter color to a Win32 COLORREF (`0x00BBGGRR`).
int _colorRef(Color color) {
  final argb = color.toARGB32();
  final r = (argb >> 16) & 0xff;
  final g = (argb >> 8) & 0xff;
  final b = argb & 0xff;
  return (b << 16) | (g << 8) | r;
}
