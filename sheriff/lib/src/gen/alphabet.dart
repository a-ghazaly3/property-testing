/// Named alphabets, to pass to `strings` and `characters` as `alphabet:`.
///
/// Each is a plain `String`, so alphabets join with `+`:
///
/// ```dart
/// final code = t.draw(
///     strings(alphabet: Alphabet.uppercase + Alphabet.digits, maxLength: 6),
///     label: 'code');
/// ```
///
/// A string shrinks toward its alphabet's first character: `a` for the
/// letter alphabets, `0` for the digit alphabets.
abstract final class Alphabet {
  /// `a` to `z`.
  static const lowercase = 'abcdefghijklmnopqrstuvwxyz';

  /// `A` to `Z`.
  static const uppercase = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';

  /// [lowercase], then [uppercase].
  static const letters = lowercase + uppercase;

  /// `0` to `9`.
  static const digits = '0123456789';

  /// [letters], then [digits].
  static const alphanumeric = letters + digits;

  /// [digits], then `a` to `f` and `A` to `F`.
  static const hexDigits = '${digits}abcdefABCDEF';

  /// `0` to `7`.
  static const octalDigits = '01234567';

  /// `0` and `1`.
  static const binaryDigits = '01';

  /// The ASCII punctuation and symbols: printable ASCII that isn't a letter,
  /// a digit or a space.
  static const symbols = r'''!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~''';

  /// A space and a tab.
  static const whitespace = ' \t';

  /// A line feed and a carriage return.
  static const newlines = '\n\r';

  /// U+0020 (space) to U+007E (`~`).
  static final printableAscii =
      String.fromCharCodes([for (var c = 0x20; c <= 0x7E; c++) c]);

  /// U+0000 to U+007F, control characters included.
  static final ascii =
      String.fromCharCodes([for (var c = 0x00; c <= 0x7F; c++) c]);
}
