/// A compact binary format for lists of integers.
///
/// Each value takes one to ten bytes, and values near zero take the fewest.
/// A value is first zigzag-mapped onto the unsigned range, so that 0, -1, 1,
/// -2, 2, … become 0, 1, 2, 3, 4, …. It's then written seven bits per byte,
/// lowest bits first, with the top bit set on every byte but the value's
/// last.
library;

import 'dart:typed_data';

/// Encodes [values] in the compact format.
Uint8List encode(List<int> values) {
  final bytes = <int>[];
  for (final value in values) {
    var n = (value << 1) ^ (value >> 63);
    while ((n & ~0x7F) != 0) {
      bytes.add((n & 0x7F) | 0x80);
      n >>>= 7;
    }
    bytes.add(n);
  }
  return Uint8List.fromList(bytes);
}

/// Decodes [bytes] written by [encode].
///
/// Throws a [FormatException] when [bytes] end in the middle of a value, or
/// hold a value longer than ten bytes.
List<int> decode(Uint8List bytes) {
  final values = <int>[];
  var n = 0;
  var shift = 0;
  for (var i = 0; i < bytes.length; i++) {
    final byte = bytes[i];
    n |= (byte & 0x7F) << shift;
    if ((byte & 0x80) != 0) {
      shift += 7;
      if (shift > 63) {
        throw FormatException('A value is longer than ten bytes', bytes, i);
      }
      continue;
    }
    values.add(n >>> 1);
    n = 0;
    shift = 0;
  }
  if (shift != 0) {
    throw FormatException('The bytes end in the middle of a value', bytes);
  }
  return values;
}
