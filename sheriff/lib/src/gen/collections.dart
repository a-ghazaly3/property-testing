import '../core/case.dart';
import '../core/rejection.dart';
import '../core/test_case.dart';
import 'distinct.dart';
import 'generator.dart';
import 'sizing.dart';

/// A generator of lists of [minLength] to [maxLength] elements, each drawn
/// from [of].
///
/// A missing [maxLength] means no limit. Random cases start with short lists
/// and grow longer as the run goes on.
///
/// - **Shrinks toward** shorter lists, then simpler elements.
/// - **Bounds** read like `lists up to 3`.
///
/// ```dart
/// final xs = t.draw(lists(integers(), maxLength: 10), label: 'xs');
/// ```
///
/// With [unique] `true`, no two elements are equal. With [uniqueBy], no two
/// elements have equal keys, and [unique] needn't be given. Each element is
/// drawn up to 3 times, as for [sets], and the list keeps the order of the
/// draws.
///
/// ```dart
/// final ids = t.draw(
///     lists(integers(min: 1, max: 99), maxLength: 5, unique: true),
///     label: 'ids');
/// ```
///
/// Throws an [ArgumentError] when [minLength] is negative or greater than
/// [maxLength].
Generator<List<T>> lists<T>(
  Generator<T> of, {
  int minLength = 0,
  int? maxLength,
  bool unique = false,
  Object? Function(T element)? uniqueBy,
}) {
  _checkCollectionLength('lists', minLength, maxLength);
  if (unique || uniqueBy != null) {
    return _UniqueLists(of, minLength, maxLength, uniqueBy ?? _itself);
  }
  return _Lists(of, minLength, maxLength);
}

Object? _itself(Object? element) => element;

/// A generator of sets of [minLength] to [maxLength] distinct elements, each
/// drawn from [of].
///
/// It shrinks as [lists] does. [of] must be able to produce
/// at least [minLength] distinct values. Each element is drawn up to 3
/// times. If every draw is already in the set, the case is rejected.
///
/// ```dart
/// final ids = t.draw(sets(integers(min: 1, max: 99), maxLength: 5),
///     label: 'ids');
/// ```
///
/// Throws an [ArgumentError] when [minLength] is negative or greater than
/// [maxLength].
Generator<Set<T>> sets<T>(
  Generator<T> of, {
  int minLength = 0,
  int? maxLength,
}) {
  _checkCollectionLength('sets', minLength, maxLength);
  return _Sets(of, minLength, maxLength);
}

/// A generator of maps of [minLength] to [maxLength] entries, with keys
/// drawn from [keys] and values from [values].
///
/// Keys are distinct. It shrinks as [lists] does. A duplicate key is drawn
/// again, up to 3 times, and then the case is rejected.
///
/// ```dart
/// final scores = t.draw(
///     maps(strings(maxLength: 3), integers(min: 0), maxLength: 4),
///     label: 'scores');
/// ```
///
/// Throws an [ArgumentError] when [minLength] is negative or greater than
/// [maxLength].
Generator<Map<K, V>> maps<K, V>(
  Generator<K> keys,
  Generator<V> values, {
  int minLength = 0,
  int? maxLength,
}) {
  _checkCollectionLength('maps', minLength, maxLength, of: 'keys, values');
  return _Maps(keys, values, minLength, maxLength);
}

void _checkCollectionLength(
  String name,
  int minLength,
  int? maxLength, {
  String of = 'of',
}) {
  checkLength(
    name: name,
    minLength: minLength,
    maxLength: maxLength,
    nonNegativeFix: '$name($of, minLength: 0)',
    swappedFix: maxLength == null
        ? '$name($of, minLength: 0)'
        : '$name($of, minLength: $maxLength, maxLength: $minLength)',
  );
}

final class _Lists<T> extends Generator<List<T>> {
  _Lists(this._of, this._minLength, this._maxLength);

  final Generator<T> _of;
  final int _minLength;
  final int? _maxLength;

  @override
  List<T> generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    if (_maxLength == null) c.noteUnboundedDraw('give `maxLength`');
    final out = <T>[];
    while (drawAnother(
      c,
      length: out.length,
      minLength: _minLength,
      maxLength: _maxLength,
    )) {
      out.add(t.draw(_of));
    }
    return out;
  }

  @override
  String get bounds => lengthBounds('lists', _minLength, _maxLength);
}

final class _UniqueLists<T> extends Generator<List<T>> {
  _UniqueLists(this._of, this._minLength, this._maxLength, this._key);

  final Generator<T> _of;
  final int _minLength;
  final int? _maxLength;
  final Object? Function(T element) _key;

  @override
  List<T> generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    if (_maxLength == null) c.noteUnboundedDraw('give `maxLength`');
    final out = <T>[];
    final keys = <Object?>{};
    while (drawAnother(
      c,
      length: out.length,
      minLength: _minLength,
      maxLength: _maxLength,
    )) {
      var added = false;
      for (var attempt = 0; attempt < 3; attempt++) {
        final element = t.draw(_of);
        if (keys.add(_key(element))) {
          out.add(element);
          added = true;
          break;
        }
      }
      if (!added) {
        c.reject(
          _repeated(
            c.openLabel,
            kind: _Kind.lists,
            distinct: distinctValuesOf(_of),
            minLength: _minLength,
            maxLength: _maxLength,
            length: out.length,
          ),
        );
      }
    }
    return out;
  }

  @override
  String get bounds =>
      'unique ${lengthBounds('lists', _minLength, _maxLength)}';
}

final class _Sets<T> extends Generator<Set<T>> {
  _Sets(this._of, this._minLength, this._maxLength);

  final Generator<T> _of;
  final int _minLength;
  final int? _maxLength;

  @override
  Set<T> generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    if (_maxLength == null) c.noteUnboundedDraw('give `maxLength`');
    final out = <T>{};
    while (drawAnother(
      c,
      length: out.length,
      minLength: _minLength,
      maxLength: _maxLength,
    )) {
      var added = false;
      for (var attempt = 0; attempt < 3; attempt++) {
        if (out.add(t.draw(_of))) {
          added = true;
          break;
        }
      }
      if (!added) {
        c.reject(
          _repeated(
            c.openLabel,
            kind: _Kind.sets,
            distinct: distinctValuesOf(_of),
            minLength: _minLength,
            maxLength: _maxLength,
            length: out.length,
          ),
        );
      }
    }
    return out;
  }

  @override
  String get bounds => lengthBounds('sets', _minLength, _maxLength);
}

final class _Maps<K, V> extends Generator<Map<K, V>> {
  _Maps(this._keys, this._values, this._minLength, this._maxLength);

  final Generator<K> _keys;
  final Generator<V> _values;
  final int _minLength;
  final int? _maxLength;

  @override
  Map<K, V> generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    if (_maxLength == null) c.noteUnboundedDraw('give `maxLength`');
    final out = <K, V>{};
    while (drawAnother(
      c,
      length: out.length,
      minLength: _minLength,
      maxLength: _maxLength,
    )) {
      var added = false;
      for (var attempt = 0; attempt < 3; attempt++) {
        final key = t.draw(_keys);
        final value = t.draw(_values);
        if (!out.containsKey(key)) {
          out[key] = value;
          added = true;
          break;
        }
      }
      if (!added) {
        c.reject(
          _repeated(
            c.openLabel,
            kind: _Kind.maps,
            distinct: distinctValuesOf(_keys),
            minLength: _minLength,
            maxLength: _maxLength,
            length: out.length,
          ),
        );
      }
    }
    return out;
  }

  @override
  String get bounds => lengthBounds('maps', _minLength, _maxLength);
}

/// The collections that draw distinct elements or keys.
enum _Kind { lists, sets, maps }

/// Why a unique list, set or map labelled [label] rejected its case: 3 draws in a row
/// gave an element or key it already held, when it held [length] of them
/// (spec §3.4).
///
/// [distinct] is the most distinct elements or keys the generator can
/// produce, when known. When the length allows more than that, the message
/// says so, and gives the `maxLength` that fits.
Rejection _repeated(
  String label, {
  required _Kind kind,
  required int? distinct,
  required int minLength,
  required int? maxLength,
  required int length,
}) {
  final keyed = kind == _Kind.maps;
  final name = kind.name;
  final what = keyed ? 'keys' : 'elements';
  final item = keyed ? 'a key' : 'an element';
  final entries = keyed ? 'entries' : 'elements';
  final call = switch (kind) {
    _Kind.sets => 'sets(of',
    _Kind.maps => 'maps(keys, values',
    _Kind.lists => 'lists(of, unique: true',
  };
  final source = '`$name` on `$label`';
  final its = 'Its $what can take only $distinct distinct '
      '${distinct == 1 ? 'value' : 'values'}';
  if (distinct != null && minLength > distinct) {
    return Rejection(
      source,
      '$its, but minLength is $minLength, so every case is rejected. Make '
      'the length fit the $what:\n'
      '    $call, minLength: $distinct, maxLength: $distinct)',
    );
  }
  if (distinct != null && (maxLength == null || maxLength > distinct)) {
    final limit =
        maxLength == null ? 'it has no maxLength' : 'maxLength is $maxLength';
    final keep = minLength > 0 ? 'minLength: $minLength, ' : '';
    return Rejection(
      source,
      '$its, but $limit. Past $distinct $entries, it keeps drawing '
      '$what it already holds, and the case is rejected. Bound its length '
      'by the $what:\n'
      '    $call, ${keep}maxLength: $distinct)',
    );
  }
  final keep = minLength > length
      ? 'minLength: $length, '
      : minLength > 0
          ? 'minLength: $minLength, '
          : '';
  return Rejection(
    source,
    'It drew $item it already held 3 times in a row, at $length '
    '$entries, and the case was rejected. Give the $what more distinct '
    'values, or bound its length:\n'
    '    $call, ${keep}maxLength: $length)',
  );
}
