import 'generator.dart';

/// A generator that knows how many distinct values it can produce, at most.
///
/// Sets and maps read it to explain a health check: a set of 4 elements
/// can't be drawn from `booleans()`, and the message says so, with the
/// `maxLength` to give (spec §3.4).
abstract interface class CountsValues {
  /// The most distinct values this generator can produce, or `null` when
  /// it's unknown or more than [manyValues].
  int? get distinctValues;
}

/// The largest count [CountsValues.distinctValues] reports. Above it, a
/// generator counts as having many values.
const manyValues = 1 << 20;

/// The most distinct values [generator] can produce, or `null` when it's
/// unknown or more than [manyValues].
int? distinctValuesOf(Generator<Object?> generator) {
  final Object counted = generator;
  return counted is CountsValues ? counted.distinctValues : null;
}

/// [count], or `null` when it's more than [manyValues].
int? capped(int count) => count > manyValues || count < 0 ? null : count;
