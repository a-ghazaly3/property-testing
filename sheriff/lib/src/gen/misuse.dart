/// An [ArgumentError] for a call that sheriff can correct (spec §10.1).
///
/// The runner lets it out of a property, so a bad generator call or a
/// nested property fails the test as this error. A throw from the code
/// under test is still reported as a failing case.
final class MisuseError extends ArgumentError {
  /// An error carrying [message].
  MisuseError(super.message);
}

/// Throws a [MisuseError] that names the problem and shows the call to
/// write instead (spec §10.1).
///
/// [fix] is the corrected call, indented under the problem so a golden test
/// can match it.
Never misuse(String problem, String fix) =>
    throw MisuseError('$problem\n    $fix');

/// [value] as the VM writes a double, such as `2.0` or `-1.5`, on every
/// platform, so a message reads the same on the web. `null` is `null`.
String showDouble(double? value) {
  if (value == null) return 'null';
  if (value.isNaN) return 'NaN';
  if (value == double.infinity) return 'Infinity';
  if (value == double.negativeInfinity) return '-Infinity';
  final text = value.toString();
  if (text.contains('.') || text.contains('e') || text.contains('E')) {
    return text;
  }
  return '$text.0';
}
