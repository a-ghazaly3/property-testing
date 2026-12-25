import '../core/case.dart';
import '../core/test_case.dart';
import 'distinct.dart';
import 'generator.dart';
import 'misuse.dart';

/// The largest Unicode code point.
const int maxCodePoint = 0x10FFFF;

const int _surrogateStart = 0xD800;
const int _surrogateEnd = 0xDFFF;
const int _surrogateCount = _surrogateEnd - _surrogateStart + 1;

/// A generator of Unicode scalar values from [min] to [max], both
/// inclusive: code points as `int`s, never a surrogate (U+D800–U+DFFF).
///
/// Turn one into a string with `String.fromCharCode`. For whole strings of
/// any Unicode, use `strings(unicode: true)`.
///
/// - **Shrinks toward** [min].
/// - **Bounds** read like `runes`, or `runes U+0041–U+005A` when a bound
///   is given.
///
/// ```dart
/// final letter = t.draw(runes(min: 0x41, max: 0x5A), label: 'letter');
/// ```
///
/// Throws an [ArgumentError] when a bound is outside 0 to 0x10FFFF, when
/// [min] is greater than [max], or when the range holds only surrogates.
Generator<int> runes({int min = 0, int max = maxCodePoint}) {
  if (min < 0 || max > maxCodePoint) {
    misuse(
      'runes(min: ${_hex(min)}, max: ${_hex(max)}): a code point is from 0 '
          'to 0x10FFFF.',
      'runes(min: ${_hex(min.clamp(0, maxCodePoint))}, '
          'max: ${_hex(max.clamp(0, maxCodePoint))})',
    );
  }
  if (min > max) {
    misuse(
      'runes(min: ${_hex(min)}, max: ${_hex(max)}): min is greater than max.',
      'runes(min: ${_hex(max)}, max: ${_hex(min)})',
    );
  }
  final scalars = ScalarRange(min, max);
  if (scalars.count == 0) {
    misuse(
      'runes(min: ${_hex(min)}, max: ${_hex(max)}): every code point in the '
          'range is a surrogate, and a surrogate is not a scalar value.',
      'runes(min: 0xE000, max: 0xFFFF)',
    );
  }
  return _Runes(min, max, scalars);
}

String _hex(int value) => '0x${value.toRadixString(16).toUpperCase()}';

String _uPlus(int value) =>
    'U+${value.toRadixString(16).toUpperCase().padLeft(4, '0')}';

/// The scalar values from a `min` to a `max` code point, surrogates left
/// out, indexed from 0.
final class ScalarRange {
  /// The scalar values from [min] to [max].
  ScalarRange(int min, int max)
      : _start = min >= _surrogateStart && min <= _surrogateEnd
            ? _surrogateEnd + 1
            : min,
        _end = max >= _surrogateStart && max <= _surrogateEnd
            ? _surrogateStart - 1
            : max;

  final int _start;
  final int _end;

  bool get _spansSurrogates => _start < _surrogateStart && _end > _surrogateEnd;

  /// How many scalar values the range holds.
  int get count {
    if (_start > _end) return 0;
    return _end - _start + 1 - (_spansSurrogates ? _surrogateCount : 0);
  }

  /// The scalar value at [index], from 0 to [count] − 1.
  int at(int index) {
    final codePoint = _start + index;
    return _start < _surrogateStart && codePoint >= _surrogateStart
        ? codePoint + _surrogateCount
        : codePoint;
  }
}

final class _Runes extends Generator<int> implements CountsValues {
  _Runes(this._min, this._max, this._scalars);

  final int _min;
  final int _max;
  final ScalarRange _scalars;

  @override
  int generate(TestCase t) => _scalars.at(
        ConcreteTestCase.of(t).drawInteger(min: 0, max: _scalars.count - 1),
      );

  @override
  int? get distinctValues => capped(_scalars.count);

  @override
  String get bounds => _min == 0 && _max == maxCodePoint
      ? 'runes'
      : 'runes ${_uPlus(_min)}–${_uPlus(_max)}';
}

final _ascii = ScalarRange(0, 0x7F);
final _bmp = ScalarRange(0, 0xFFFF);
final _all = ScalarRange(0, maxCodePoint);

/// Draws one character of any Unicode, for `strings(unicode: true)` and
/// `characters(unicode: true)` (spec §2.4).
///
/// A class first, then a code point in it: ASCII, the Basic Multilingual
/// Plane, or all of Unicode. ASCII starts at `a`, so a character shrinks
/// toward `a`.
String drawUnicodeCharacter(ConcreteTestCase c) {
  final scalars = switch (c.drawInteger(min: 0, max: 2)) {
    0 => _ascii,
    1 => _bmp,
    _ => _all,
  };
  final index = c.drawInteger(min: 0, max: scalars.count - 1);
  final codePoint =
      identical(scalars, _ascii) ? (index + 0x61) % 0x80 : scalars.at(index);
  return String.fromCharCode(codePoint);
}
