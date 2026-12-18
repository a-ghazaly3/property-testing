import 'dart:async';

import '../core/case.dart';
import '../core/test_case.dart';
import '../gen/generator.dart';
import '../gen/misuse.dart';
import '../random/prng.dart';
import '../gen/weights.dart';
import 'behaviour.dart';

/// The zone key under which a stateful case keeps its [PoolScope].
const poolScopeKey = #sheriff.poolScope;

/// What a pool needs to know about the stateful case it's used in: which
/// case it is, so a pool used in a new case starts empty, and which action
/// is drawing its arguments, for the empty-pool error.
final class PoolScope {
  /// The action whose `args` is running, or `null` between steps.
  String? action;
}

/// Values that one action produces for later actions to use, such as ids or
/// keys.
///
/// An action's `run` adds values. Later actions draw them in their `args`,
/// either keeping them in the pool with [draw] or taking them out with
/// [consume]. A pool is empty at the start of every case. List it in
/// [Behaviour.pools].
///
/// ```dart
/// final ids = Pool<int>('ids');
///
/// action('add',
///     args: (t) => t.draw(strings(maxLength: 5), label: 'name'),
///     run: (sut, name) {
///       final id = sut.add(name);
///       ids.add(id);
///       return id;
///     },
///     update: (model, name) => model.count++);
///
/// action('remove',
///     precondition: (_) => !ids.isEmpty,
///     args: (t) => t.draw(ids.consume(), label: 'id'),
///     run: (sut, id) => sut.remove(id),
///     update: (model, id) => model.count--);
/// ```
///
/// A draw picks one of the values the pool holds, as a recorded choice, so it
/// shrinks toward the value added first and replays from a reproduce string.
final class Pool<T> {
  /// An empty pool called [name]. The failure report and error messages use
  /// the name.
  Pool(this.name);

  /// The pool's name, as error messages give it.
  final String name;

  final List<T> _values = [];
  Object? _scope;

  /// Adds [value] to the pool. Call it from an action's `run`.
  void add(T value) {
    _enter();
    _values.add(value);
  }

  /// A generator that picks one of the pool's values and leaves it in the
  /// pool.
  ///
  /// Drawing from an empty pool is an error, so give the action a
  /// precondition such as `precondition: (_) => !ids.isEmpty`.
  Generator<T> draw() => _PoolDraw(this, consume: false);

  /// A generator that picks one of the pool's values and removes it from the
  /// pool.
  ///
  /// Use it for values that can be used only once, such as the id of an item
  /// that an action deletes. As with [draw], the action needs a precondition
  /// that the pool isn't empty.
  Generator<T> consume() => _PoolDraw(this, consume: true);

  /// Whether the pool has no values.
  bool get isEmpty {
    _enter();
    return _values.isEmpty;
  }

  /// Empties the pool when it's used in a different stateful case from the
  /// last time, so every case starts with an empty pool even when the pool
  /// isn't listed in [Behaviour.pools].
  void _enter() {
    final scope = Zone.current[poolScopeKey];
    if (scope == null || identical(scope, _scope)) return;
    _values.clear();
    _scope = scope;
  }
}

/// Empties [pool] for the case that [scope] belongs to.
///
/// The stateful runner calls it for every pool in [Behaviour.pools] before
/// the case's first step.
void resetPool(Pool<Object?> pool, PoolScope scope) {
  pool._values.clear();
  pool._scope = scope;
}

final class _PoolDraw<T> extends Generator<T> {
  _PoolDraw(this._pool, {required this.consume});

  final Pool<T> _pool;
  final bool consume;

  @override
  T generate(TestCase t) {
    final pool = _pool.._enter();
    final values = pool._values;
    if (values.isEmpty) {
      final scope = Zone.current[poolScopeKey];
      final action = scope is PoolScope ? scope.action : null;
      final method = consume ? 'consume' : 'draw';
      final variable = _variableName(pool.name);
      misuse(
        '${action == null ? 'A draw' : "Action '$action'"} drew from the '
            "pool '${pool.name}' with $method() while it was empty. A pool "
            'is empty at the start of every case, so give the action a '
            'precondition:',
        'precondition: (_) => !$variable.isEmpty',
      );
    }
    final index = ConcreteTestCase.of(t).drawInteger(
      min: 0,
      max: values.length - 1,
      choose: (Prng prng) => uniformBelow(prng, values.length),
    );
    return consume ? values.removeAt(index) : values[index];
  }

  @override
  String get bounds => "values in pool '${_pool.name}'";
}

/// [name] as a Dart variable name, for the fix in the empty-pool error.
String _variableName(String name) {
  final words = name
      .split(RegExp('[^A-Za-z0-9]+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) return 'pool';
  final buffer = StringBuffer(words.first.toLowerCase());
  for (final word in words.skip(1)) {
    buffer
      ..write(word[0].toUpperCase())
      ..write(word.substring(1).toLowerCase());
  }
  final text = buffer.toString();
  return RegExp('^[0-9]').hasMatch(text) ? 'pool$text' : text;
}
