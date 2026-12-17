import 'generator.dart';

/// A generator of strings of [minLength] to [maxLength] characters, each
/// drawn from [alphabet].
///
/// [alphabet] lists the characters to use. The default is printable ASCII,
/// starting with `a`, plus a few awkward characters: `\u0000`, `\t`, `é`, and
/// an emoji made of a surrogate pair. Lengths count characters of the
/// alphabet, so a string holding the emoji has a `String.length` greater
/// than its length here. A missing [maxLength] means no limit.
///
/// - **Shrinks toward** shorter strings, then the alphabet's first
///   character.
/// - **Exhaustible** with [maxLength].
///
/// ```dart
/// final code = t.draw(strings(alphabet: 'ABC', maxLength: 4), label: 'code');
/// ```
///
/// Throws an [ArgumentError] when [minLength] is negative or greater than
/// [maxLength], or when [alphabet] is empty.
Generator<String> strings(
        {String? alphabet, int minLength = 0, int? maxLength}) =>
    throw UnimplementedError('strings');

/// A generator of single characters from [alphabet], as one-character
/// strings.
///
/// The default alphabet is the same as for [strings].
///
/// - **Shrinks toward** the alphabet's first character.
/// - **Exhaustible**: every character of the alphabet.
///
/// ```dart
/// final separator = t.draw(characters(alphabet: ',;|'), label: 'separator');
/// ```
///
/// Throws an [ArgumentError] when [alphabet] is empty.
Generator<String> characters({String? alphabet}) =>
    throw UnimplementedError('characters');
