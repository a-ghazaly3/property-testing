import '../gen/generator.dart';
import 'behaviour.dart';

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
final class Pool<T> {
  /// An empty pool called [name]. The failure report and error messages use
  /// the name.
  Pool(this.name);

  /// The pool's name, as error messages give it.
  final String name;

  /// Adds [value] to the pool. Call it from an action's `run`.
  void add(T value) => throw UnimplementedError('Pool.add');

  /// A generator that picks one of the pool's values and leaves it in the
  /// pool.
  ///
  /// Drawing from an empty pool is an error, so give the action a
  /// precondition such as `precondition: (_) => !ids.isEmpty`.
  Generator<T> draw() => throw UnimplementedError('Pool.draw');

  /// A generator that picks one of the pool's values and removes it from the
  /// pool.
  ///
  /// Use it for values that can be used only once, such as the id of an item
  /// that an action deletes. As with [draw], the action needs a precondition
  /// that the pool isn't empty.
  Generator<T> consume() => throw UnimplementedError('Pool.consume');

  /// Whether the pool has no values.
  bool get isEmpty => throw UnimplementedError('Pool.isEmpty');
}
