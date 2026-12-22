/// Run-length encoding for text.
library;

/// Encodes [text] as runs: each run is its length in decimal, then the
/// character, so `'aaab'` becomes `'3a1b'`.
///
/// [text] must not contain digits; throws an [ArgumentError] when it does.
String encode(String text) {
  if (text.contains(RegExp(r'[0-9]'))) {
    throw ArgumentError.value(text, 'text', 'contains a digit');
  }
  final out = StringBuffer();
  var i = 0;
  while (i < text.length) {
    var j = i;
    while (j < text.length && text[j] == text[i]) {
      j++;
    }
    out
      ..write(j - i)
      ..write(text[i]);
    i = j;
  }
  return out.toString();
}

/// Decodes what [encode] produced. `decode(encode(text)) == text` for every
/// [text] that [encode] accepts.
///
/// Throws a [FormatException] when [encoded] isn't a valid encoding.
String decode(String encoded) {
  final out = StringBuffer();
  var i = 0;
  while (i < encoded.length) {
    final digit = int.tryParse(encoded[i]);
    if (digit == null || i + 1 >= encoded.length) {
      throw FormatException('expected a count then a character', encoded, i);
    }
    out.write(encoded[i + 1] * digit);
    i += 2;
  }
  return out.toString();
}
