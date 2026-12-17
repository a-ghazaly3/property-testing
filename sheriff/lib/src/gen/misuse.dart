/// Throws an [ArgumentError] that names the problem and shows the call to
/// write instead (spec §10.1).
///
/// [fix] is the corrected call, indented under the problem so a golden test
/// can match it.
Never misuse(String problem, String fix) =>
    throw ArgumentError('$problem\n    $fix');
