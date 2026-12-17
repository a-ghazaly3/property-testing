import 'dart:convert';
import 'dart:typed_data';

import '../core/choice.dart';

/// The prefix of a reproduce string (spec §4.4).
const reproducePrefix = 'sheriff1:';

/// Encodes [choices] as a `sheriff1:` reproduce string.
///
/// Constraints are not stored. Replay clamps each value into the draw that
/// asks for it.
String encodeReproduce(List<Choice<Object>> choices) {
  final bytes = BytesBuilder(copy: false);
  for (final choice in choices) {
    switch (choice) {
      case IntegerChoice(:final value):
        bytes.addByte(0);
        _writeVarint(bytes, _zigzag(value));
      case BooleanChoice(:final value):
        bytes.addByte(value ? 2 : 1);
      case FloatChoice(:final value):
        bytes.addByte(3);
        final data = ByteData(8)..setFloat64(0, value, Endian.big);
        bytes.add(data.buffer.asUint8List());
    }
  }
  final encoded = base64Url.encode(bytes.toBytes());
  final padding = encoded.indexOf('=');
  final payload = padding == -1 ? encoded : encoded.substring(0, padding);
  return '$reproducePrefix$payload';
}

/// Decodes a `sheriff1:` reproduce string into choices with no constraints.
///
/// Integer bounds are missing. Floats allow NaN and infinity, so a stored
/// non-finite value survives until the replaying draw clamps it.
///
/// Throws an [ArgumentError] when [text] is not a reproduce string this
/// version can read. The message shows a string in the current format.
List<Choice<Object>> decodeReproduce(String text) {
  if (!text.startsWith(reproducePrefix)) {
    throw ArgumentError(
      "reproduce: '$text' is not a sheriff reproduce string.\n"
      "    reproduce: 'sheriff1:AA'",
    );
  }
  final payload = text.substring(reproducePrefix.length);
  final Uint8List bytes;
  try {
    bytes = base64Url.decode(_pad(payload));
  } on FormatException {
    throw ArgumentError(
      "reproduce: '$text' is not valid base64url.\n"
      "    reproduce: 'sheriff1:AA'",
    );
  }
  final choices = <Choice<Object>>[];
  var i = 0;
  try {
    while (i < bytes.length) {
      final tag = bytes[i++];
      switch (tag) {
        case 0:
          final (value, next) = _readZigzag(bytes, i);
          i = next;
          choices.add(IntegerChoice(value));
        case 1:
          choices.add(const BooleanChoice(false));
        case 2:
          choices.add(const BooleanChoice(true));
        case 3:
          if (i + 8 > bytes.length) {
            throw const FormatException('truncated float');
          }
          final data = ByteData.sublistView(bytes, i, i + 8);
          i += 8;
          choices.add(
            FloatChoice(
              data.getFloat64(0, Endian.big),
              allowNaN: true,
              allowInfinity: true,
            ),
          );
        default:
          throw FormatException('bad tag $tag');
      }
    }
  } on FormatException {
    throw ArgumentError(
      "reproduce: '$text' does not encode a choice list.\n"
      "    reproduce: 'sheriff1:AA'",
    );
  }
  return choices;
}

String _pad(String payload) {
  final mod = payload.length % 4;
  if (mod == 0) return payload;
  return payload.padRight(payload.length + 4 - mod, '=');
}

BigInt _zigzag(int value) {
  final n = BigInt.from(value);
  return (n << 1) ^ (n >> 63);
}

int _unzigzag(BigInt zigzag) {
  final n = (zigzag >> 1) ^ (-(zigzag & BigInt.one));
  return n.toInt();
}

void _writeVarint(BytesBuilder out, BigInt value) {
  var rest = value;
  while (rest > BigInt.from(0x7f)) {
    final byte = (rest & BigInt.from(0x7f)) | BigInt.from(0x80);
    out.addByte(byte.toInt());
    rest >>= 7;
  }
  out.addByte(rest.toInt());
}

(int, int) _readZigzag(Uint8List bytes, int start) {
  var result = BigInt.zero;
  var shift = 0;
  var i = start;
  while (true) {
    if (i >= bytes.length || shift > 70) {
      throw const FormatException('truncated integer');
    }
    final byte = bytes[i++];
    result |= BigInt.from(byte & 0x7f) << shift;
    if (byte & 0x80 == 0) return (_unzigzag(result), i);
    shift += 7;
  }
}
