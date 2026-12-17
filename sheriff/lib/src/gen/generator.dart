import 'package:meta/meta.dart';

import '../core/test_case.dart';
import 'composite.dart';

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

  /// The values this generator covers, in words, for the exhaustive verdict.
  ///
  /// For example `integers 1–5`, `lists up to 3`, `one of {0, 1, 5, 99}` or
  /// `every Promo`. When a property is checked exhaustively, its report names
  /// these bounds for each label.
  String get bounds;

  /// A generator that applies [convert] to each value drawn from this one.
  ///
  /// It shrinks as this generator does, and is exhaustible when this one is.
  ///
  /// ```dart
  /// final evens = integers(min: 0, max: 50).map((n) => n * 2);
  /// ```
  Generator<R> map<R>(R Function(T value) convert) =>
      throw UnimplementedError('Generator.map');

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
      throw UnimplementedError('Generator.flatMap');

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
  Generator<T> where(bool Function(T value) test) =>
      throw UnimplementedError('Generator.where');
}
