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
