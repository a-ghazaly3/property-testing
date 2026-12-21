import '../core/case.dart';
import '../core/test_case.dart';
import 'distinct.dart';
import 'generator.dart';
import 'misuse.dart';

/// A generator of `int`s from [min] to [max], both inclusive.
///
/// A missing bound means no limit on that side. Random cases favour edge
/// values: the bounds and the values next to them, -1, 0, 1, and powers of
/// two. On the web (JS), unbounded draws stay within ±2^53, where JS numbers
/// are exact.
///
/// - **Shrinks toward** 0, or the bound nearest 0.
/// - **Exhaustible** when both bounds are given. A range of more than 64
///   values is checked through its representative set: `min`, `min + 1`, -1,
///   0, 1, `max - 1` and `max`, keeping those inside the range.
/// - **Bounds** read like `integers 1–5`.
///
/// ```dart
/// final quantity = t.draw(integers(min: 1, max: 5), label: 'quantity');
/// ```
///
/// Throws an [ArgumentError] when [min] is greater than [max]. The message
/// gives the corrected call.
Generator<int> integers({int? min, int? max}) {
  if (min != null && max != null && min > max) {
    misuse(
      'integers(min: $min, max: $max): min is greater than max.',
      'integers(min: $max, max: $min)',
    );
  }
  return _Integers(min, max);
}

/// A generator of `bool`s.
///
/// - **Shrinks toward** `false`.
/// - **Exhaustible**: both values.
///
/// ```dart
/// final enabled = t.draw(booleans(), label: 'enabled');
/// ```
Generator<bool> booleans() => const _Booleans();

/// A generator of `double`s from [min] to [max], both inclusive.
///
/// A missing bound means no limit on that side. [allowNaN] and
/// [allowInfinity] say whether NaN and the infinities can be drawn. When
/// left out, each is `true` if its matching bound is missing and `false`
/// otherwise: NaN only when neither bound is given, and an infinity only on
/// a side with no bound. Random cases favour edge values: 0.0, -0.0, ±1, the
/// bounds, `double.minPositive`, `double.maxFinite`, and NaN and ±∞ when
/// allowed.
///
/// - **Shrinks toward** 0.0, then whole numbers.
/// - **Not exhaustible.** A property that draws doubles can't get the
///   exhaustive verdict.
///
/// ```dart
/// final ratio = t.draw(doubles(min: 0, max: 1), label: 'ratio');
/// ```
///
/// Throws an [ArgumentError] when [min] is greater than [max].
Generator<double> doubles({
  double? min,
  double? max,
  bool? allowNaN,
  bool? allowInfinity,
}) {
  if ((min != null && min.isNaN) || (max != null && max.isNaN)) {
    misuse(
      'doubles(min: ${_show(min)}, max: ${_show(max)}): a bound is NaN.',
      'doubles(min: 0, max: 1)',
    );
  }
  if (min != null && max != null && min > max) {
    misuse(
      'doubles(min: ${_show(min)}, max: ${_show(max)}): '
          'min is greater than max.',
      'doubles(min: ${_show(max)}, max: ${_show(min)})',
    );
  }
  final nan = allowNaN ?? (min == null && max == null);
  final infinity = allowInfinity ?? (min == null || max == null);
  return _Doubles(min, max, nan, infinity);
}

final class _Integers extends Generator<int> implements CountsValues {
  const _Integers(this.min, this.max);

  final int? min;
  final int? max;

  @override
  int generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    if (min == null || max == null) {
      c.noteUnboundedDraw('give `min` and `max`');
    }
    return c.drawInteger(min: min, max: max);
  }

  @override
  int? get distinctValues {
    final low = min;
    final high = max;
    if (low == null || high == null) return null;
    // high - low wraps past 2^63 - 1, and then reads as negative.
    final span = high - low;
    return span < 0 || span >= manyValues ? null : span + 1;
  }

  @override
  String get bounds {
    if (min != null && max != null) return 'integers $min–$max';
    if (min != null) return 'integers from $min';
    if (max != null) return 'integers up to $max';
    return 'integers';
  }
}

final class _Booleans extends Generator<bool> implements CountsValues {
  const _Booleans();

  @override
  bool generate(TestCase t) => ConcreteTestCase.of(t).drawBoolean();

  @override
  int get distinctValues => 2;

  @override
  String get bounds => 'booleans';
}

final class _Doubles extends Generator<double> {
  const _Doubles(this.min, this.max, this.allowNaN, this.allowInfinity);

  final double? min;
  final double? max;
  final bool allowNaN;
  final bool allowInfinity;

  @override
  double generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    c.noteUnboundedDraw('doubles are not exhaustible');
    return c.drawFloat(
      min: min,
      max: max,
      allowNaN: allowNaN,
      allowInfinity: allowInfinity,
    );
  }

  @override
  String get bounds {
    if (min != null && max != null) {
      return 'doubles ${_show(min)}–${_show(max)}';
    }
    if (min != null) return 'doubles from ${_show(min)}';
    if (max != null) return 'doubles up to ${_show(max)}';
    return 'doubles';
  }
}

/// A double printed the same way on the VM, JS and wasm.
///
/// JS's `toString` drops the decimal point of a whole number, so `0.0`
/// would read `0`. Bounds text and misuse messages keep the `.0`.
String _show(double? value) {
  if (value == null) return 'null';
  if (value.isNaN) return 'NaN';
  if (value == double.infinity) return 'Infinity';
  if (value == double.negativeInfinity) return '-Infinity';
  final text = value.toString();
  if (text.contains('.') || text.contains('e') || text.contains('E')) {
    return text;
  }
  return '$text.0';
}
