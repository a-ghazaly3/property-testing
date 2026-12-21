import '../core/case.dart';
import '../core/test_case.dart';
import '../random/prng.dart';
import 'distinct.dart';
import 'generator.dart';
import 'misuse.dart';
import 'weights.dart';

/// A generator that always produces [value].
///
/// It makes no choices, so there's nothing to shrink. It's exhaustible: its
/// one value.
///
/// ```dart
/// final xs = t.draw(oneOf([just(<int>[]), lists(integers(), minLength: 1)]),
///     label: 'xs');
/// ```
Generator<T> just<T>(T value) => _Just(value);

/// A generator that picks one of [values].
///
/// [weights], when given, has one weight per value, and a value is picked in
/// proportion to its weight. Without it, every value is equally likely.
///
/// - **Shrinks toward** the first value, so list the simplest one first.
/// - **Exhaustible**: every value.
/// - **Bounds** read like `one of {1, 2, 4, 8}`.
///
/// ```dart
/// final size = t.draw(sampled([1, 2, 4, 8]), label: 'size');
/// ```
///
/// Throws an [ArgumentError] when [values] is empty, or when [weights] has a
/// different length from [values].
Generator<T> sampled<T>(List<T> values, {List<double>? weights}) {
  if (values.isEmpty) {
    misuse('sampled([]) has no values to pick from.', 'sampled([0, 1])');
  }
  checkWeights('sampled', values.length, weights);
  return _Sampled(
    List<T>.of(values),
    weights == null ? null : List<double>.of(weights),
  );
}

/// A generator that picks one of an enum's [values], usually `E.values`.
///
/// - **Shrinks toward** the first value.
/// - **Exhaustible**: every value.
/// - **Bounds** read like `every Weekday`.
///
/// ```dart
/// final day = t.draw(enums(Weekday.values), label: 'day');
/// ```
///
/// Throws an [ArgumentError] when [values] is empty.
Generator<E> enums<E extends Enum>(List<E> values) {
  if (values.isEmpty) {
    misuse('enums([]) has no values to pick from.', 'enums(Weekday.values)');
  }
  return _Enums(List<E>.of(values));
}

/// A generator that picks one of [generators], then draws from it.
///
/// [weights], when given, has one weight per generator, and a generator is
/// picked in proportion to its weight. Without it, every generator is
/// equally likely.
///
/// - **Shrinks toward** the first generator, so list the simplest one first.
/// - **Exhaustible** when every generator is.
///
/// ```dart
/// final n = t.draw(oneOf([integers(min: 0, max: 9), just(-1)]), label: 'n');
/// ```
///
/// Throws an [ArgumentError] when [generators] is empty, or when [weights]
/// has a different length from [generators].
Generator<T> oneOf<T>(List<Generator<T>> generators, {List<double>? weights}) {
  if (generators.isEmpty) {
    misuse(
      'oneOf([]) has no generators to pick from.',
      'oneOf([integers(min: 0, max: 1)])',
    );
  }
  checkWeights('oneOf', generators.length, weights);
  return _OneOf(
    List<Generator<T>>.of(generators),
    weights == null ? null : List<double>.of(weights),
  );
}

/// A generator that produces either `null` or a value drawn from
/// [generator].
///
/// - **Shrinks toward** `null`.
/// - **Exhaustible** when [generator] is.
///
/// ```dart
/// final nickname = t.draw(nullable(strings(maxLength: 8)), label: 'nickname');
/// ```
Generator<T?> nullable<T>(Generator<T> generator) => _Nullable(generator);

int _pickIndex(Prng prng, int count, List<double>? weights) =>
    weights == null ? uniformBelow(prng, count) : weightedIndex(prng, weights);

final class _Just<T> extends Generator<T> implements CountsValues {
  const _Just(this._value);

  final T _value;

  @override
  T generate(TestCase t) => _value;

  @override
  String get bounds => 'just $_value';

  @override
  int get distinctValues => 1;
}

final class _Sampled<T> extends Generator<T> implements CountsValues {
  _Sampled(this._values, this._weights);

  final List<T> _values;
  final List<double>? _weights;

  @override
  T generate(TestCase t) {
    final index = ConcreteTestCase.of(t).drawInteger(
      min: 0,
      max: _values.length - 1,
      choose: (prng) => _pickIndex(prng, _values.length, _weights),
    );
    return _values[index];
  }

  @override
  String get bounds => 'one of {${_values.join(', ')}}';

  @override
  int get distinctValues => _values.toSet().length;
}

final class _Enums<E extends Enum> extends Generator<E>
    implements CountsValues {
  _Enums(this._values);

  final List<E> _values;

  @override
  E generate(TestCase t) {
    final index = ConcreteTestCase.of(t).drawInteger(
      min: 0,
      max: _values.length - 1,
      choose: (prng) => uniformBelow(prng, _values.length),
    );
    return _values[index];
  }

  @override
  String get bounds => 'every ${_values.first.runtimeType}';

  @override
  int get distinctValues => _values.toSet().length;
}

final class _OneOf<T> extends Generator<T> implements CountsValues {
  _OneOf(this._generators, this._weights);

  final List<Generator<T>> _generators;
  final List<double>? _weights;

  @override
  T generate(TestCase t) {
    final index = ConcreteTestCase.of(t).drawInteger(
      min: 0,
      max: _generators.length - 1,
      choose: (prng) => _pickIndex(prng, _generators.length, _weights),
    );
    return t.draw(_generators[index]);
  }

  @override
  String get bounds =>
      'one of (${_generators.map((g) => g.bounds).join(', ')})';

  @override
  int? get distinctValues {
    var total = 0;
    for (final generator in _generators) {
      final count = distinctValuesOf(generator);
      if (count == null) return null;
      total += count;
    }
    return capped(total);
  }
}

final class _Nullable<T> extends Generator<T?> implements CountsValues {
  _Nullable(this._generator);

  final Generator<T> _generator;

  @override
  T? generate(TestCase t) {
    // The simplest boolean is false, and nullable shrinks toward null.
    if (!ConcreteTestCase.of(t).drawBoolean()) return null;
    return t.draw(_generator);
  }

  @override
  String get bounds => 'null or ${_generator.bounds}';

  @override
  int? get distinctValues {
    final count = distinctValuesOf(_generator);
    return count == null ? null : capped(count + 1);
  }
}
