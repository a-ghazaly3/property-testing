import 'dart:async';

import 'action.dart';
import 'pool.dart';
import 'stateful.dart';

/// The behaviour a [stateful] test checks: a model of the system under test,
/// the actions to run on both, and the properties that must hold between
/// them.
///
/// [M] is the model: a small, obviously correct version of the state of the
/// system under test (the SUT), of type [S]. Each case creates a fresh SUT
/// through the [harness] and a fresh model with [initial], then runs a random
/// sequence of [actions] on both, checking every invariant in [properties]
/// after every step.
///
/// ```dart
/// final class StackBehaviour extends Behaviour<List<int>, Stack<int>> {
///   @override
///   Harness<Stack<int>> get harness => Harness(create: Stack.new);
///
///   @override
///   List<int> initial() => [];
///
///   @override
///   List<Action<List<int>, Stack<int>>> get actions => [
///         action('push',
///             args: (t) => t.draw(integers(), label: 'x'),
///             run: (sut, x) => sut.push(x),
///             update: (model, x) => model.add(x)),
///         action('pop',
///             precondition: (model) => model.isNotEmpty,
///             run: (sut, _) => sut.pop(),
///             update: (model, _) => model.removeLast()),
///         action('peek',
///             precondition: (model) => model.isNotEmpty,
///             run: (sut, _) => sut.peek(),
///             postcondition: (model, _, top) => expect(top, model.last)),
///       ];
///
///   @override
///   List<Invariant<List<int>, Stack<int>>> get properties => [
///         Invariant('sizes match',
///             (model, sut) => expect(sut.length, model.length)),
///       ];
/// }
///
/// void main() {
///   stateful('stack matches its model', StackBehaviour());
/// }
/// ```
abstract class Behaviour<M, S> {
  /// Lets subclasses have `const` constructors.
  const Behaviour();

  /// Creates and disposes of the system under test, once per case.
  Harness<S> get harness;

  /// A fresh model in its starting state, matching a freshly created SUT.
  ///
  /// sheriff calls it once per case, so the model may be mutable.
  M initial();

  /// The actions a case picks from at each step. Make each one with
  /// [action].
  List<Action<M, S>> get actions;

  /// The invariants that must hold between the model and the SUT, checked
  /// after every step.
  List<Invariant<M, S>> get properties;

  /// The pools the actions share values through, such as ids. Empty by
  /// default.
  ///
  /// List every [Pool] the actions use, so sheriff can empty them at the
  /// start of each case.
  List<Pool<Object?>> get pools => const [];

  /// Actions that run first in every case, in this order, before the random
  /// steps (kiri_check's `Initialize`). Empty by default.
  ///
  /// Each is a step like any other: its arguments are drawn, its
  /// postcondition and the invariants are checked, and it shows in the
  /// report. One whose precondition is false is skipped. They don't count
  /// toward `Settings.maxSteps`.
  List<Action<M, S>> get initialActions => const [];

  /// Actions that run last in every case, in this order, after the random
  /// steps (kiri_check's `Finalize`), as [initialActions] run first. Empty by
  /// default.
  List<Action<M, S>> get finalActions => const [];
}

/// Creates and disposes of the system under test (SUT) for a [Behaviour].
///
/// ```dart
/// Harness(create: Database.open, dispose: (db) => db.close())
/// ```
///
/// Both functions may be `async`.
final class Harness<S> {
  /// A harness that makes each case's SUT with [create], and disposes of it
  /// with [dispose] when the case ends, whether it passed or failed.
  Harness({required this.create, this.dispose});

  /// Creates a fresh SUT for one case.
  final FutureOr<S> Function() create;

  /// Disposes of the SUT at the end of a case. `null` when there's nothing
  /// to dispose of.
  final FutureOr<void> Function(S sut)? dispose;

  // Read inside the class, where `this` has the harness's own type
  // arguments. Reading `dispose` through a `Harness<Object?>` would fail
  // Dart's runtime type check.
  bool get _disposes => dispose != null;

  FutureOr<void> _disposeOf(Object? sut) => dispose?.call(sut as S);
}

/// Whether [harness] has a `dispose` function.
///
/// The stateful runner holds harnesses as `Harness<Object?>`. Harness is a
/// final class, so these helpers can call into it with its own types.
bool harnessDisposes(Harness<Object?> harness) => harness._disposes;

/// Disposes of [sut] with [harness]'s `dispose`, if it has one.
FutureOr<void> disposeWith(Harness<Object?> harness, Object? sut) =>
    harness._disposeOf(sut);

/// A property of a [Behaviour] that must hold between the model and the
/// system under test after every step.
///
/// [check] fails the way a test does, by throwing, usually through `expect`:
///
/// ```dart
/// Invariant('sizes match',
///     (model, sut) => expect(sut.length, model.length))
/// ```
///
/// It may be `async`. The failure report names the invariant that failed.
final class Invariant<M, S> {
  /// An invariant called [name] that [check] checks.
  Invariant(this.name, this.check);

  /// The name the failure report gives.
  final String name;

  /// Checks the invariant, throwing when it doesn't hold.
  final FutureOr<void> Function(M model, S sut) check;

  FutureOr<void> _checkOn(Object? model, Object? sut) =>
      check(model as M, sut as S);
}

/// Checks [invariant] on [model] and [sut], with the invariant's own type
/// arguments, as [disposeWith] does for a harness.
FutureOr<void> checkInvariant(
  Invariant<Object?, Object?> invariant,
  Object? model,
  Object? sut,
) =>
    invariant._checkOn(model, sut);
