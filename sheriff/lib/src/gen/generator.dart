import 'dart:async';

import 'package:meta/meta.dart';

import '../core/case.dart';
import '../core/random_values.dart';
import '../core/rejection.dart';
import '../core/test_case.dart';
import '../random/prng.dart';
import '../runner/runner.dart' show insideProperty;
import 'composite.dart';
import 'distinct.dart';
import 'misuse.dart';

/// A description of how to draw a value of type [T].
///
/// A generator holds no randomness of its own. A property draws from it with
/// [TestCase.draw], which records every choice the generator makes. That is
/// what lets sheriff shrink a failing value and replay it from a reproduce
/// string, whatever the generator.
///
/// ```dart
/// final evens = integers(min: 0, max: 50).map((n) => n * 2);
/// final x = t.draw(evens, label: 'x');
/// ```
///
/// Build new generators from the ones sheriff provides, with [map],
/// [flatMap], [where] and [composite]. To write a custom generator, use
/// [composite]: don't extend this class.
abstract class Generator<T> {
  /// Lets subclasses have `const` constructors.
  const Generator();

  /// Draws one value through [t].
  ///
  /// sheriff calls this from [TestCase.draw]. Draw from a generator with
  /// `t.draw(generator)`, never by calling `generate` directly, so the value
  /// gets a label in the failure report.
  @protected
  T generate(TestCase t);

  /// The values this generator covers, in words.
  ///
  /// For example `integers 1–5`, `lists up to 3`, `one of {1, 2, 4, 8}` or
  /// `every Weekday`. It's for the exhaustive verdict, which comes after
  /// v0.1, so nothing in v0.1 reports it.
  String get bounds;

  /// A generator that applies [convert] to each value drawn from this one.
  ///
  /// It shrinks as this generator does.
  ///
  /// ```dart
  /// final evens = integers(min: 0, max: 50).map((n) => n * 2);
  /// ```
  Generator<R> map<R>(R Function(T value) convert) => _Mapped(this, convert);

  /// A generator that draws a value from this one, then draws the result from
  /// the generator that [next] returns for it.
  ///
  /// Use it when the second draw depends on the first:
  ///
  /// ```dart
  /// final listAndIndex = integers(min: 1, max: 10).flatMap((n) =>
  ///     tuples2(lists(booleans(), minLength: n, maxLength: n),
  ///         integers(min: 0, max: n - 1)));
  /// ```
  Generator<R> flatMap<R>(Generator<R> Function(T value) next) =>
      _FlatMapped(this, next);

  /// A generator of the values from this one that pass [test].
  ///
  /// It draws up to 3 times. If no value passes, it rejects the case, like
  /// [TestCase.assume], and a rejected case doesn't count toward the runs.
  /// Prefer a bounded generator when one exists: `integers(min: 1)`, not
  /// `integers().where((n) => n > 0)`.
  ///
  /// ```dart
  /// final odd = integers(min: 0, max: 99).where((n) => n.isOdd);
  /// ```
  Generator<T> where(bool Function(T value) test) => _Where(this, test);

  bool _accepts(Object? value) => value is T;

  String get _typeName => '$T';

  /// Draws one value outside a property: to look at what this generator
  /// makes, or to build a fixture.
  ///
  /// ```dart
  /// print(lists(integers(min: 0, max: 9), maxLength: 4).example());
  /// ```
  ///
  /// A value from [example] isn't shrunk and can't be reproduced, so a test
  /// draws with `t.draw` inside a property instead. The same [seed] gives
  /// the same value. Without one, calls in a row give different values.
  ///
  /// Throws a [StateError] when `where` rejects 100 draws in a row, and a
  /// misuse error when called inside a property body.
  T example({int? seed}) {
    if (Zone.current[insideProperty] == true) {
      misuse(
        'example() was called inside a property. A value from example() '
            "isn't shrunk or reproduced: draw it from the case instead.",
        "t.draw(generator, label: 'value')",
      );
    }
    var next = seed ?? _freshSeed();
    for (var attempt = 0; attempt < 100; attempt++) {
      final t = ConcreteTestCase.generate(
        Prng(next),
        edgeBias: lateEdgeBias,
        collectionMean: 5,
      );
      try {
        final value = t.draw(this);
        t.finish();
        return value;
      } on StopCase {
        next++;
      }
    }
    throw StateError(
      'example() was rejected 100 times in a row by `where` on $bounds. '
      'Use a bounded generator in place of the where.',
    );
  }
}

var _examples = 0;

int _freshSeed() =>
    DateTime.now().microsecondsSinceEpoch + 0x9E3779B9 * _examples++;

final class _Mapped<T, R> extends Generator<R> implements CountsValues {
  _Mapped(this._source, this._convert);

  final Generator<T> _source;
  final R Function(T value) _convert;

  @override
  R generate(TestCase t) => _convert(_source.generate(t));

  @override
  String get bounds => _source.bounds;

  // A map can merge values, never split them.
  @override
  int? get distinctValues => distinctValuesOf(_source);
}

final class _FlatMapped<T, R> extends Generator<R> {
  _FlatMapped(this._source, this._next);

  final Generator<T> _source;
  final Generator<R> Function(T value) _next;

  @override
  R generate(TestCase t) => _next(_source.generate(t)).generate(t);

  @override
  String get bounds => 'flatMap(${_source.bounds})';
}

final class _Where<T> extends Generator<T> implements CountsValues {
  _Where(this._source, this._test);

  final Generator<T> _source;
  final bool Function(T value) _test;

  @override
  T generate(TestCase t) {
    for (var attempt = 0; attempt < 3; attempt++) {
      final value = _source.generate(t);
      if (_test(value)) return value;
    }
    final c = ConcreteTestCase.of(t);
    c.reject(Rejection.where(c.openLabel));
  }

  @override
  String get bounds => _source.bounds;

  @override
  int? get distinctValues => distinctValuesOf(_source);
}

/// Whether [value] is of the type [generator] makes, for an explicit
/// example's value (spec §2.3). The draw's own type argument can be wider,
/// as when the draw is the value of an arrow function.
bool generatorAccepts(Generator<Object?> generator, Object? value) =>
    generator._accepts(value);

/// The type [generator] makes, as 'a T', for misuse messages.
String generatorTypeName(Generator<Object?> generator) =>
    'a ${generator._typeName}';
