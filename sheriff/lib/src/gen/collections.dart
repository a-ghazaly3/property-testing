import 'generator.dart';

/// A generator of lists of [minLength] to [maxLength] elements, each drawn
/// from [of].
///
/// A missing [maxLength] means no limit. Random cases start with short lists
/// and grow longer as the run goes on.
///
/// - **Shrinks toward** shorter lists, then simpler elements.
/// - **Exhaustible** with [maxLength], when [of] is exhaustible.
/// - **Bounds** read like `lists up to 3`.
///
/// ```dart
/// final xs = t.draw(lists(integers(), maxLength: 10), label: 'xs');
/// ```
///
/// Throws an [ArgumentError] when [minLength] is negative or greater than
/// [maxLength].
Generator<List<T>> lists<T>(Generator<T> of,
        {int minLength = 0, int? maxLength}) =>
    throw UnimplementedError('lists');

/// A generator of sets of [minLength] to [maxLength] distinct elements, each
/// drawn from [of].
///
/// It shrinks and is exhaustible as [lists] is. [of] must be able to produce
/// at least [minLength] distinct values.
///
/// ```dart
/// final ids = t.draw(sets(integers(min: 1, max: 99), maxLength: 5),
///     label: 'ids');
/// ```
///
/// Throws an [ArgumentError] when [minLength] is negative or greater than
/// [maxLength].
Generator<Set<T>> sets<T>(Generator<T> of,
        {int minLength = 0, int? maxLength}) =>
    throw UnimplementedError('sets');

/// A generator of maps of [minLength] to [maxLength] entries, with keys
/// drawn from [keys] and values from [values].
///
/// Keys are distinct. It shrinks and is exhaustible as [lists] is, when both
/// [keys] and [values] are exhaustible.
///
/// ```dart
/// final stock = t.draw(
///     maps(strings(maxLength: 3), integers(min: 0), maxLength: 4),
///     label: 'stock');
/// ```
///
/// Throws an [ArgumentError] when [minLength] is negative or greater than
/// [maxLength].
Generator<Map<K, V>> maps<K, V>(Generator<K> keys, Generator<V> values,
        {int minLength = 0, int? maxLength}) =>
    throw UnimplementedError('maps');
