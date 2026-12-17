import 'dart:async';

import '../core/test_case.dart';
import 'behaviour.dart';
import 'pool.dart';

/// One kind of step in a [Behaviour]: something to do to the system under
/// test and, in the same way, to the model.
///
/// Make actions with [action]. There's nothing to construct, extend or call
/// on an action: sheriff runs it.
abstract final class Action<M, S> {
  /// The action's name, as the failure report lists it in each step, for
  /// example `increment(by: 10)`.
  String get name;
}

/// Makes an [Action] for a [Behaviour] with model [M] and system under test
/// (SUT) [S]. [A] is the type of the action's arguments.
///
/// One step that picks this action runs like this:
///
/// 1. [precondition] decides whether the action is enabled for the current
///    model. Without one, the action is always enabled.
/// 2. [args] draws the arguments through the step's [TestCase]. Label each
///    draw: the label names the argument in the failure report. Without
///    [args], the action takes no arguments, and the other functions get
///    `null`.
/// 3. [run] runs the action on the SUT. It may be `async`. What it returns
///    is the result that [postcondition] checks. Values that later actions
///    need, such as ids, go into a [Pool] from here.
/// 4. [update] makes the same change to the model.
/// 5. [postcondition] checks the result against the updated model, failing
///    the way a test does, by throwing.
///
/// Then every invariant of the behaviour is checked.
///
/// ```dart
/// action('increment',
///     args: (t) => t.draw(integers(min: 1, max: 10), label: 'by'),
///     run: (sut, by) => sut.add(by),
///     update: (model, by) => model.value += by)
/// ```
///
/// An action that draws from a pool needs a precondition that the pool isn't
/// empty:
///
/// ```dart
/// action('remove',
///     precondition: (_) => !ids.isEmpty,
///     args: (t) => t.draw(ids.consume(), label: 'id'),
///     run: (sut, id) => sut.remove(id),
///     update: (model, id) => model.count--)
/// ```
///
/// It's a function, not an `Action` constructor, so that Dart infers [A]
/// from [args]: inside a `List<Action<M, S>>`, the argument types of a
/// constructor call would be inferred from the list instead.
Action<M, S> action<M, S, A>(
  String name, {
  bool Function(M model)? precondition,
  A Function(TestCase t)? args,
  required FutureOr<Object?> Function(S sut, A args) run,
  void Function(M model, A args)? update,
  void Function(M model, A args, Object? result)? postcondition,
}) =>
    throw UnimplementedError('action');
