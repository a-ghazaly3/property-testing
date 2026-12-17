import '../core/case.dart';
import '../core/test_case.dart';
import 'generator.dart';
import 'misuse.dart';

/// A generator of recursive values, such as trees or nested lists.
///
/// [base] draws the leaves. [extend] takes a generator of smaller values and
/// returns a generator of bigger ones built from them. Values nest at most
/// [maxDepth] levels deep.
///
/// - **Shrinks toward** the base case.
/// - **Not exhaustible.**
///
/// ```dart
/// // Nested lists of ints, like [1, [2, [3]]].
/// final nested = recursive<Object>(
///   integers(min: 0, max: 9),
///   (inner) => lists(inner, maxLength: 3),
///   maxDepth: 3,
/// );
/// ```
///
/// Throws an [ArgumentError] when [maxDepth] is negative.
Generator<T> recursive<T>(
  Generator<T> base,
  Generator<T> Function(Generator<T> inner) extend, {
  int maxDepth = 5,
}) {
  if (maxDepth < 0) {
    misuse(
      'recursive(..., maxDepth: $maxDepth): maxDepth is negative.',
      'recursive(base, extend, maxDepth: 0)',
    );
  }
  return _Recursive(base, extend, maxDepth);
}

/// A generator that stands for the one [generator] returns, created the
/// first time it's drawn from.
///
/// Use it for generators that refer to each other, where one has to be
/// used before it's defined.
///
/// - **Shrinks** as the generator it stands for.
/// - **Not exhaustible.**
///
/// ```dart
/// // A top-level variable, so it can refer to itself.
/// final Generator<Expr> expressions = oneOf([
///   integers(min: 0, max: 9).map(Literal.new),
///   tuples2(deferred(() => expressions), deferred(() => expressions))
///       .map((pair) => Sum(pair.$1, pair.$2)),
/// ]);
/// ```
Generator<T> deferred<T>(Generator<T> Function() generator) =>
    _Deferred(generator);

final class _Recursive<T> extends Generator<T> {
  _Recursive(this._base, this._extend, this._maxDepth, [this._depth = 0]);

  final Generator<T> _base;
  final Generator<T> Function(Generator<T> inner) _extend;
  final int _maxDepth;
  final int _depth;

  late final Generator<T> _deeper = _Recursive(
    _base,
    _extend,
    _maxDepth,
    _depth + 1,
  );

  @override
  T generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    c.noteUnboundedDraw('recursive generators are not exhaustible');
    if (_depth >= _maxDepth || !c.drawBoolean()) return t.draw(_base);
    return t.draw(_extend(_deeper));
  }

  @override
  String get bounds => 'recursive up to depth $_maxDepth';
}

final class _Deferred<T> extends Generator<T> {
  _Deferred(this._build);

  final Generator<T> Function() _build;
  Generator<T>? _resolved;

  @override
  T generate(TestCase t) {
    ConcreteTestCase.of(
      t,
    ).noteUnboundedDraw('deferred generators are not exhaustible');
    return t.draw(_resolved ??= _build());
  }

  @override
  String get bounds => 'deferred';
}
