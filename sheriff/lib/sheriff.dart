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
/// - Declare properties with [property], [forAll1]–[forAll4] and
///   [law1]–[law4], and stateful properties with [stateful] and a
///   [Behaviour].
/// - Draw inputs through a [TestCase] from a [Generator], such as
///   [integers], [lists] or [composite].
/// - Tune a run with [Settings], and check every input within bounds with
///   [Exhaustive].
///
/// A property that passes on random cases gets the **tested** verdict. One
/// that passes on every input within its generators' bounds, under
/// [Exhaustive], gets the **exhaustive** verdict.
library;

// Imported only so the references in the doc comment above resolve.
import 'src/api/property.dart';
import 'src/api/settings.dart';
import 'src/core/test_case.dart';
import 'src/gen/collections.dart';
import 'src/gen/composite.dart';
import 'src/gen/generator.dart';
import 'src/gen/numbers.dart';
import 'src/stateful/behaviour.dart';
import 'src/stateful/stateful.dart';

export 'src/api/failures.dart' show HealthCheckFailure, PropertyFailure;
export 'src/api/property.dart'
    show
        assume,
        forAll1,
        forAll2,
        forAll3,
        forAll4,
        law1,
        law2,
        law3,
        law4,
        property;
export 'src/api/settings.dart' show Exhaustive, Phase, Settings, Verbosity;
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
