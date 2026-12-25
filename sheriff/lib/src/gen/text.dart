import '../core/case.dart';
import '../core/test_case.dart';
import 'distinct.dart';
import 'generator.dart';
import 'misuse.dart';
import 'sizing.dart';
import 'unicode.dart';

/// The default alphabet for [strings] and [characters].
///
/// Printable ASCII, with `a` first, then `\u0000`, a tab, `é`, and an emoji
/// made of a surrogate pair. Shrinking moves toward `a`.
final List<String> defaultAlphabet = _defaultAlphabet();

List<String> _defaultAlphabet() {
  final chars = <String>['a'];
  for (var code = 0x20; code <= 0x7E; code++) {
    if (code == 0x61) continue;
    chars.add(String.fromCharCode(code));
  }
  chars
    ..add('\u0000')
    ..add('\t')
    ..add('é')
    ..add(String.fromCharCodes(const [0x1F600]));
  return List.unmodifiable(chars);
}

/// A generator of strings of [minLength] to [maxLength] characters, each
/// drawn from [alphabet].
///
/// [alphabet] lists the characters to use. The default is printable ASCII,
/// starting with `a`, plus a few awkward characters: `\u0000`, `\t`, `é`, and
/// an emoji made of a surrogate pair. Lengths count characters of the
/// alphabet, so a string holding the emoji has a `String.length` greater
/// than its length here. A missing [maxLength] means no limit.
///
/// With [unicode] `true`, each character is any Unicode scalar value
/// instead: ASCII, the rest of the Basic Multilingual Plane, and characters
/// outside it (surrogate pairs in a Dart `String`) all show up. Lengths then
/// count code points. Don't give an [alphabet] with it.
///
/// - **Shrinks toward** shorter strings, then the alphabet's first
///   character (`a` with [unicode]).
///
/// ```dart
/// final code = t.draw(strings(alphabet: 'ABC', maxLength: 4), label: 'code');
/// ```
///
/// Throws an [ArgumentError] when [minLength] is negative or greater than
/// [maxLength], when [alphabet] is empty, or when [alphabet] is given with
/// [unicode].
Generator<String> strings({
  String? alphabet,
  int minLength = 0,
  int? maxLength,
  bool unicode = false,
}) {
  _checkUnicode('strings', alphabet, unicode);
  checkLength(
    name: 'strings',
    minLength: minLength,
    maxLength: maxLength,
    nonNegativeFix: 'strings(minLength: 0)',
    swappedFix: maxLength == null
        ? 'strings(minLength: 0)'
        : 'strings(minLength: $maxLength, maxLength: $minLength)',
  );
  if (unicode) return _Strings(null, false, minLength, maxLength);
  final chars = _alphabet(alphabet, 'strings');
  return _Strings(chars, _isDefault(chars), minLength, maxLength);
}

/// A generator of single characters from [alphabet], as one-character
/// strings.
///
/// The default alphabet is the same as for [strings]. With [unicode] `true`,
/// the character is any Unicode scalar value, as in [strings].
///
/// - **Shrinks toward** the alphabet's first character (`a` with
///   [unicode]).
///
/// ```dart
/// final separator = t.draw(characters(alphabet: ',;|'), label: 'separator');
/// ```
///
/// Throws an [ArgumentError] when [alphabet] is empty, or when it's given
/// with [unicode].
Generator<String> characters({String? alphabet, bool unicode = false}) {
  _checkUnicode('characters', alphabet, unicode);
  if (unicode) return _Characters(null, false);
  final chars = _alphabet(alphabet, 'characters');
  return _Characters(chars, _isDefault(chars));
}

void _checkUnicode(String name, String? alphabet, bool unicode) {
  if (unicode && alphabet != null) {
    misuse(
      '$name(alphabet: ..., unicode: true): unicode draws from all of '
          'Unicode, so it takes no alphabet.',
      '$name(unicode: true)',
    );
  }
}

List<String> _alphabet(String? alphabet, String name) {
  if (alphabet == null) return defaultAlphabet;
  final chars = [
    for (final rune in alphabet.runes) String.fromCharCodes([rune]),
  ];
  if (chars.isEmpty) {
    misuse(
      '$name(alphabet: \'\'): alphabet is empty.',
      "$name(alphabet: 'abc')",
    );
  }
  return List.unmodifiable(chars);
}

bool _isDefault(List<String> chars) {
  if (identical(chars, defaultAlphabet)) return true;
  if (chars.length != defaultAlphabet.length) return false;
  for (var i = 0; i < chars.length; i++) {
    if (chars[i] != defaultAlphabet[i]) return false;
  }
  return true;
}

String _quotedAlphabet(List<String> chars) {
  final text = chars.join().replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  return '"$text"';
}

final class _Strings extends Generator<String> {
  _Strings(this._alphabet, this._default, this._minLength, this._maxLength);

  /// The alphabet, or `null` for any Unicode.
  final List<String>? _alphabet;
  final bool _default;
  final int _minLength;
  final int? _maxLength;

  @override
  String generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    if (_maxLength == null) c.noteUnboundedDraw('give `maxLength`');
    final buffer = StringBuffer();
    var length = 0;
    while (drawAnother(
      c,
      length: length,
      minLength: _minLength,
      maxLength: _maxLength,
    )) {
      final alphabet = _alphabet;
      if (alphabet == null) {
        buffer.write(drawUnicodeCharacter(c));
      } else {
        buffer.write(alphabet[c.drawInteger(min: 0, max: alphabet.length - 1)]);
      }
      length++;
    }
    return buffer.toString();
  }

  @override
  String get bounds {
    final lengths = lengthBounds('strings', _minLength, _maxLength);
    if (_default) return lengths;
    final alphabet = _alphabet;
    final what = alphabet == null ? 'unicode' : _quotedAlphabet(alphabet);
    if (_minLength == 0 && _maxLength == null) return 'strings $what';
    final rest = lengths.startsWith('strings')
        ? lengths.substring('strings'.length)
        : lengths;
    return 'strings $what$rest';
  }
}

final class _Characters extends Generator<String> implements CountsValues {
  _Characters(this._alphabet, this._default);

  /// The alphabet, or `null` for any Unicode.
  final List<String>? _alphabet;
  final bool _default;

  @override
  String generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    final alphabet = _alphabet;
    if (alphabet == null) return drawUnicodeCharacter(c);
    return alphabet[c.drawInteger(min: 0, max: alphabet.length - 1)];
  }

  @override
  int? get distinctValues => _alphabet?.toSet().length;

  @override
  String get bounds {
    final alphabet = _alphabet;
    if (alphabet == null) return 'characters unicode';
    return _default ? 'characters' : 'characters ${_quotedAlphabet(alphabet)}';
  }
}
