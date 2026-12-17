import 'generator.dart';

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
        Generator<T> base, Generator<T> Function(Generator<T> inner) extend,
        {int maxDepth = 5}) =>
    throw UnimplementedError('recursive');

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
    throw UnimplementedError('deferred');
