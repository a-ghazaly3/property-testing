/// Property-based testing for Dart: you write the law, and sheriff checks the
/// code against it.
///
/// A property is a test that draws its inputs from generators and checks a
/// claim about the code on many cases. When a case fails, sheriff shrinks it
/// to a simpler one that fails the same way, and reports it with a string
/// that replays it.
///
/// ```dart
/// import 'package:sheriff/sheriff.dart';
/// import 'package:test/test.dart';
///
/// void main() {
///   property('reverse twice is identity', (t) {
///     final xs = t.draw(lists(integers()), label: 'xs');
///     expect(xs.reversed.toList().reversed.toList(), xs);
///   });
///
///   // Typed shorthand for the simple case.
///   forAll2('addition commutes', integers(), integers(), (a, b) {
///     expect(a + b, b + a);
///   });
/// }
/// ```
///
/// - Declare properties with [property] and [forAll1]–[forAll4].
/// - Draw inputs through a [TestCase] from a [Generator], such as
///   [integers], [lists] or [composite]. The test case also has
///   [TestCase.assume], and [TestCase.note], [TestCase.collect],
///   [TestCase.classify] and [TestCase.cover] to see what a run did.
/// - Check a system with state against a model with [stateful]: a
///   [Behaviour] made of a [Harness], actions made with [action],
///   [Invariant]s, and [Pool]s that pass values between steps.
/// - Tune a run with [Settings], or with the `SHERIFF_SEED` and
///   `SHERIFF_RUNS` environment variables. `SHERIFF_REPORT=json` prints one
///   `SHERIFF/1` JSON record per property, for tools such as deputy.
///
/// A failing property throws a [PropertyFailure], with the shrunk
/// counterexample and a reproduce string. A property whose inputs can't be
/// generated well, for example because `assume` rejects most cases, throws a
/// [HealthCheckFailure]. A passing property prints nothing.
///
/// A property that passes on random cases gets the **tested** verdict. Not in
/// v0.1: exhaustive mode and its verdict, laws, and proofs.
library;

// Imported only so the references in the doc comment above resolve.
import 'src/api/failures.dart';
import 'src/api/property.dart';
import 'src/api/settings.dart';
import 'src/core/test_case.dart';
import 'src/gen/collections.dart';
import 'src/gen/composite.dart';
import 'src/gen/generator.dart';
import 'src/gen/numbers.dart';
import 'src/stateful/action.dart';
import 'src/stateful/behaviour.dart';
import 'src/stateful/pool.dart';
import 'src/stateful/stateful.dart';

// Only what works is exported (D33). The rest of spec §2 is in lib/src as
// stubs, and joins these exports with the ticket that builds it:
// Exhaustive, `exhaustive:` and Phase.exhaust (A12); law1–law4 and the
// top-level assume (A13); `exhaustive:` on stateful (A14). test/api_shape_pending_test.dart
// keeps their shapes until then.
export 'src/api/failures.dart' show HealthCheckFailure, PropertyFailure;
export 'src/api/property.dart'
    show forAll1, forAll2, forAll3, forAll4, property;
export 'src/api/settings.dart' show Phase, Settings, Verbosity;
export 'src/core/test_case.dart' show TestCase;
export 'src/gen/collections.dart' show lists, maps, sets;
export 'src/gen/composite.dart' show composite;
export 'src/gen/generator.dart' show Generator;
export 'src/gen/numbers.dart' show booleans, doubles, integers;
export 'src/gen/recursion.dart' show deferred, recursive;
export 'src/gen/selection.dart' show enums, just, nullable, oneOf, sampled;
export 'src/gen/text.dart' show characters, strings;
export 'src/gen/tuples.dart'
    show tuples2, tuples3, tuples4, tuples5, tuples6, tuples7, tuples8;
export 'src/stateful/action.dart' show Action, action;
export 'src/stateful/behaviour.dart' show Behaviour, Harness, Invariant;
export 'src/stateful/pool.dart' show Pool;
export 'src/stateful/stateful.dart' show stateful;
