import 'package:meta/meta.dart';
import 'package:test_api/scaffolding.dart' show Timeout;

import '../api/property.dart';
import '../api/settings.dart';
import 'behaviour.dart';

/// Declares a stateful property: a test that runs random sequences of
/// actions on the system under test and on a model of it, and checks that
/// the two agree.
///
/// Each case creates a fresh system under test through the behaviour's
/// harness and a fresh model, then repeats up to [Settings.maxSteps] times:
/// pick an enabled action, draw its arguments, run it on the system under
/// test, update the model, check the action's postcondition, then check
/// every invariant in [Behaviour.properties]. The system under test is
/// disposed of when the case ends, whether it passed or failed.
///
/// A failing case is shrunk to a shorter sequence with simpler arguments,
/// and the failure report lists its steps:
///
/// ```text
/// Falsified after 12 cases, shrunk 40 times.
///   1. increment(by: 10)
///   2. reset()
///   invariant 'value matches model' failed
/// ```
///
/// ```dart
/// void main() {
///   stateful('counter matches its model', CounterBehaviour());
/// }
/// ```
///
/// With [exhaustive], every action sequence up to [Exhaustive.maxSteps]
/// steps is checked. The other named arguments are as for [property].
@isTest
void stateful<M, S>(String description, Behaviour<M, S> behaviour,
        {Settings? settings,
        Exhaustive? exhaustive,
        String? reproduce,
        String? testOn,
        Timeout? timeout,
        Object? skip,
        Object? tags,
        Map<String, dynamic>? onPlatform}) =>
    throw UnimplementedError('stateful');
