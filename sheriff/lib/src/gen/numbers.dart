import 'generator.dart';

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
Generator<int> integers({int? min, int? max}) =>
    throw UnimplementedError('integers');

/// A generator of `bool`s.
///
/// - **Shrinks toward** `false`.
/// - **Exhaustible**: both values.
///
/// ```dart
/// final enabled = t.draw(booleans(), label: 'enabled');
/// ```
Generator<bool> booleans() => throw UnimplementedError('booleans');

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
Generator<double> doubles(
        {double? min, double? max, bool? allowNaN, bool? allowInfinity}) =>
    throw UnimplementedError('doubles');
