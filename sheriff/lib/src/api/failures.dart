import 'package:test_api/hooks.dart' show TestFailure;

import 'property.dart';
import 'settings.dart';

/// Thrown when a property fails: some case made its body throw, or made a
/// law return `false`.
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
/// - under [Exhaustive], a draw has no bounds: the message names its label
///   and the bound to add, such as `maxLength`.
///
/// It's a [TestFailure], so `package:test` reports the property as failed.
final class HealthCheckFailure extends TestFailure {
  /// A failure with [message], which says what's wrong and how to fix it.
  HealthCheckFailure(String super.message);
}
