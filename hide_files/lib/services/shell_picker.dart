import 'package:flutter/services.dart';

class ShellPickResult {
  const ShellPickResult({required this.paths, required this.staged});

  final List<String> paths;

  /// True when at least one item came from a portable device and was copied
  /// into the staging directory by the native shell picker.
  final bool staged;
}

/// Native Windows shell picker.
///
/// Filesystem items are returned with their real paths. MTP/portable-device
/// items have no Win32 path, so the picker copies them into a staging
/// directory first and returns those local copies.
class ShellPicker {
  static const MethodChannel _channel = MethodChannel('hide_files/shell');

  Future<ShellPickResult?> pickFolder(String stagingDirectory) async {
    final result = await _channel.invokeMethod<Object?>('pickFolder', {
      'stagingDir': stagingDirectory,
    });
    return _parseSingle(result);
  }

  Future<ShellPickResult?> pickFiles(String stagingDirectory) async {
    final result = await _channel.invokeMethod<Object?>('pickFiles', {
      'stagingDir': stagingDirectory,
    });
    if (result is! Map) return null;
    final rawPaths = result['paths'];
    if (rawPaths is! List) return null;
    final paths = <String>[
      for (final item in rawPaths)
        if (item is String && item.isNotEmpty) item,
    ];
    if (paths.isEmpty) return null;
    return ShellPickResult(paths: paths, staged: result['staged'] == true);
  }

  ShellPickResult? _parseSingle(Object? result) {
    if (result is! Map) return null;
    final path = result['path'];
    if (path is! String || path.isEmpty) return null;
    return ShellPickResult(paths: [path], staged: result['staged'] == true);
  }
}
