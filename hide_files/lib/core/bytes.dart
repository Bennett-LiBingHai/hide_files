import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

final Random _secureRandom = Random.secure();

/// Cryptographically secure random bytes.
Uint8List randomBytes(int length) {
  if (length < 0) throw ArgumentError.value(length, 'length');
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = _secureRandom.nextInt(256);
  }
  return out;
}

/// A random 128-bit identifier rendered as 32 lowercase hex characters.
String randomHexId() => toHex(randomBytes(16));

const String _hexDigits = '0123456789abcdef';

String toHex(List<int> bytes) {
  final buffer = StringBuffer();
  for (final byte in bytes) {
    buffer
      ..write(_hexDigits[(byte >> 4) & 0x0f])
      ..write(_hexDigits[byte & 0x0f]);
  }
  return buffer.toString();
}

Uint8List fromHex(String hex) {
  if (hex.length.isOdd) {
    throw FormatException('Hex string has odd length', hex);
  }
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    final high = _hexDigits.indexOf(hex[i * 2].toLowerCase());
    final low = _hexDigits.indexOf(hex[i * 2 + 1].toLowerCase());
    if (high < 0 || low < 0) {
      throw FormatException('Invalid hex string', hex);
    }
    out[i] = (high << 4) | low;
  }
  return out;
}

String toBase64(List<int> bytes) => base64.encode(bytes);

Uint8List fromBase64(String value) => base64.decode(value);

Uint8List utf8Bytes(String value) => Uint8List.fromList(utf8.encode(value));

String utf8String(List<int> bytes) => utf8.decode(bytes);

Uint8List concatBytes(Iterable<List<int>> parts) {
  var total = 0;
  for (final part in parts) {
    total += part.length;
  }
  final out = Uint8List(total);
  var offset = 0;
  for (final part in parts) {
    out.setRange(offset, offset + part.length, part);
    offset += part.length;
  }
  return out;
}

/// Best-effort overwrite of a byte buffer (Dart cannot guarantee no copies).
void wipeBytes(Uint8List? bytes) {
  bytes?.fillRange(0, bytes.length, 0);
}

/// Length-independent comparison, used for secret material.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
