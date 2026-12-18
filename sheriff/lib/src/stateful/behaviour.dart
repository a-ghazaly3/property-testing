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
/// final class CounterBehaviour extends Behaviour<CounterModel, Counter> {
///   @override
///   Harness<Counter> get harness =>
///       Harness(create: Counter.new, dispose: (c) => c.close());
///
///   @override
///   CounterModel initial() => CounterModel();
///
///   @override
///   List<Action<CounterModel, Counter>> get actions => [
///         action('increment',
///             args: (t) => t.draw(integers(min: 1, max: 10), label: 'by'),
///             run: (sut, by) => sut.add(by),
///             update: (model, by) => model.value += by),
///         action('reset',
///             run: (sut, _) => sut.reset(),
///             update: (model, _) => model.value = 0),
///       ];
///
///   @override
///   List<Invariant<CounterModel, Counter>> get properties => [
///         Invariant('value matches model',
///             (model, sut) => expect(sut.value, model.value)),
///       ];
/// }
///
/// void main() {
///   stateful('counter matches its model', CounterBehaviour());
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

  R _withTypes<R>(R Function<M2, S2>(Behaviour<M2, S2> behaviour) body) =>
      body<M, S>(this);
}

/// Calls [body] with [behaviour] and the type arguments it was made with.
///
/// The runner reads functions such as [Harness.dispose] and
/// [Invariant.check], whose parameters have the behaviour's types. Read
/// through a `Behaviour<Object?, Object?>`, those reads fail Dart's runtime
/// type check, so the runner works with the behaviour's own types.
R withBehaviourTypes<R>(
  Behaviour<Object?, Object?> behaviour,
  R Function<M, S>(Behaviour<M, S> behaviour) body,
) =>
    behaviour._withTypes(body);

/// Creates and disposes of the system under test (SUT) for a [Behaviour].
///
/// ```dart
/// Harness(create: Counter.new, dispose: (c) => c.close())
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
}

/// A property of a [Behaviour] that must hold between the model and the
/// system under test after every step.
///
/// [check] fails the way a test does, by throwing, usually through `expect`:
///
/// ```dart
/// Invariant('value matches model',
///     (model, sut) => expect(sut.value, model.value))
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
}
