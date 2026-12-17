import 'generator.dart';

/// A generator that always produces [value].
///
/// It makes no choices, so there's nothing to shrink. It's exhaustible: its
/// one value.
///
/// ```dart
/// final xs = t.draw(oneOf([just(<int>[]), lists(integers(), minLength: 1)]),
///     label: 'xs');
/// ```
Generator<T> just<T>(T value) => throw UnimplementedError('just');

/// A generator that picks one of [values].
///
/// [weights], when given, has one weight per value, and a value is picked in
/// proportion to its weight. Without it, every value is equally likely.
///
/// - **Shrinks toward** the first value, so list the simplest one first.
/// - **Exhaustible**: every value.
/// - **Bounds** read like `one of {0, 1, 5, 99}`.
///
/// ```dart
/// final price = t.draw(sampled([0, 1, 5, 99]), label: 'price');
/// ```
///
/// Throws an [ArgumentError] when [values] is empty, or when [weights] has a
/// different length from [values].
Generator<T> sampled<T>(List<T> values, {List<double>? weights}) =>
    throw UnimplementedError('sampled');

/// A generator that picks one of an enum's [values], usually `E.values`.
///
/// - **Shrinks toward** the first value.
/// - **Exhaustible**: every value.
/// - **Bounds** read like `every Promo`.
///
/// ```dart
/// final code = t.draw(enums(Promo.values), label: 'code');
/// ```
///
/// Throws an [ArgumentError] when [values] is empty.
Generator<E> enums<E extends Enum>(List<E> values) =>
    throw UnimplementedError('enums');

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
Generator<T> oneOf<T>(List<Generator<T>> generators, {List<double>? weights}) =>
    throw UnimplementedError('oneOf');

/// A generator that produces either `null` or a value drawn from
/// [generator].
///
/// - **Shrinks toward** `null`.
/// - **Exhaustible** when [generator] is.
///
/// ```dart
/// final nickname = t.draw(nullable(strings(maxLength: 8)), label: 'nickname');
/// ```
Generator<T?> nullable<T>(Generator<T> generator) =>
    throw UnimplementedError('nullable');
