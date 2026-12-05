import 'dart:math';

import '../core/errors.dart';

const Set<String> _invalidNameChars = {
  '\\',
  '/',
  ':',
  '*',
  '?',
  '"',
  '<',
  '>',
  '|',
};

final RegExp _controlChars = RegExp(r'[\x00-\x1f\x7f]');

/// Names are virtual (never written to disk as-is) but we still keep them
/// exportable to a normal Windows filesystem.
bool isValidEntryName(String name) {
  if (name.isEmpty || name.length > 255) return false;
  if (name == '.' || name == '..') return false;
  if (_controlChars.hasMatch(name)) return false;
  if (name.trim() != name) return false;
  if (name.endsWith('.')) return false;
  for (final ch in _invalidNameChars) {
    if (name.contains(ch)) return false;
  }
  return true;
}

String sanitizeEntryName(String raw, {String fallback = '未命名'}) {
  var name = raw.trim();
  name = name.replaceAll(_controlChars, '');
  for (final ch in _invalidNameChars) {
    name = name.replaceAll(ch, '_');
  }
  while (name.endsWith('.')) {
    name = name.substring(0, name.length - 1);
  }
  name = name.trim();
  if (name.isEmpty) name = fallback;
  if (name.length > 255) {
    final ext = extensionOf(name);
    final keep = 255 - ext.length;
    name = keep > 0 ? '${name.substring(0, keep)}$ext' : name.substring(0, 255);
  }
  return name;
}

/// Includes the leading dot, or an empty string when absent.
String extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot).toLowerCase();
}

String baseNameOf(String name) {
  final ext = extensionOf(name);
  return ext.isEmpty ? name : name.substring(0, name.length - ext.length);
}

/// Generates `name (2).ext`, `name (3).ext`, ... until unique.
String uniqueSiblingName(String desired, Set<String> takenLower) {
  if (!takenLower.contains(desired.toLowerCase())) return desired;
  final ext = extensionOf(desired);
  final base = ext.isEmpty
      ? desired
      : desired.substring(0, desired.length - ext.length);
  for (var i = 2; i < 100000; i++) {
    final candidate = '$base ($i)$ext';
    if (!takenLower.contains(candidate.toLowerCase())) return candidate;
  }
  throw conflictException('无法生成不重复的文件名');
}

/// Truncates a name so `tempDir/name` stays under Windows' path limits.
String truncateForTempPath(String name, {int maxLength = 180}) {
  final cleaned = sanitizeEntryName(name);
  if (cleaned.length <= maxLength) return cleaned;
  final ext = extensionOf(cleaned);
  final keep = max(1, maxLength - ext.length);
  return '${cleaned.substring(0, keep)}$ext';
}
