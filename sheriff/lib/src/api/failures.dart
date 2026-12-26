import 'package:test_api/hooks.dart' show TestFailure;

import 'property.dart';

/// Thrown when a property fails: some case made its body throw.
///
/// The [message] starts with the original error, then gives the report:
///
/// ```text
/// Falsified after 37 cases, shrunk 112 times.
///   xs = [0, -1]
/// Reproduce: add reproduce: 'sheriff1:AAEC…' to property('reverse twice is identity')
/// ```
///
/// The values are those of the shrunk counterexample. The stack trace is the
/// original error's. To replay the failing case, add the `reproduce:`
/// argument from the last line to the property, as in [property]'s
/// `reproduce` parameter.
///
/// It's a [TestFailure], so `package:test` reports the property as failed.
final class PropertyFailure extends TestFailure {
  /// A failure with [message]: the original error, then the report.
  PropertyFailure(String super.message);
}

/// Thrown when a property can't be checked properly: a health check found a
/// problem with how its inputs are generated, rather than with the code
/// under test.
///
/// The [message] says what's wrong and how to fix it, as code. For example:
///
/// - too many cases were rejected by `where` or `assume`: use a bounded
///   generator, such as `integers(min: 1)`, instead;
/// - too many cases made more choices than a case may make: the message
///   names the label of the largest draw;
/// - a `TestCase.cover` wasn't met: the message names its label, and how
///   many cases it held in.
///
/// It's a [TestFailure], so `package:test` reports the property as failed.
final class HealthCheckFailure extends TestFailure {
  /// A failure with [message], which says what's wrong and how to fix it.
  HealthCheckFailure(String super.message);
}

/// A case's body took longer than `Settings.deadline` (spec §2.3).
///
/// sheriff throws it from the case, so it's shrunk and reported like any
/// failure. Not exported: the report's message says what happened.
final class DeadlineExceeded extends TestFailure {
  /// A case that took [took], against a deadline of [deadline].
  DeadlineExceeded(Duration took, Duration deadline)
      : super('case took ${_ms(took)}, longer than the deadline of '
            '${_ms(deadline)}');
}

String _ms(Duration d) {
  final ms = d.inMicroseconds / 1000;
  return ms >= 10 ? '${ms.round()}ms' : '${ms.toStringAsFixed(1)}ms';
}
