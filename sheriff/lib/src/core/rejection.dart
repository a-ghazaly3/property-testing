/// What rejected a case, for the filter health check (spec §3.4).
///
/// A case is rejected by `assume`, by a `where` that gave up, or by a set or
/// map that kept drawing values it already held. The runner counts
/// rejections by [source], and when too many cases are rejected, its message
/// names the source that rejected the most and gives its [advice].
final class Rejection {
  /// A rejection by [source], fixed as [advice] says.
  const Rejection(this.source, this.advice);

  /// A rejection by `assume` called at [location], such as
  /// `shapes_test.dart:12`, or at an unknown place when it's `null`.
  Rejection.assume(String? location)
      : this(
          location == null ? '`assume`' : '`assume` at $location',
          boundedGeneratorAdvice,
        );

  /// A rejection by a `where` on the draw labelled [label].
  Rejection.where(String label)
      : this('`.where` on `$label`', boundedGeneratorAdvice);

  /// Names what rejected the case, such as "`assume` at shapes_test.dart:12"
  /// or "`.where` on `n`".
  final String source;

  /// What to do about it. The last line is the fix as code, indented by 4.
  final String advice;
}

/// The advice for a case rejected by `where` or `assume` (spec §10.1).
const boundedGeneratorAdvice =
    'Use a bounded generator, e.g. integers(min: 1), instead of .where or '
    'assume:\n'
    '    integers(min: 1)';

/// The file and line of the first stack frame in [trace] outside sheriff
/// and the Dart SDK, such as `shapes_test.dart:12`, or `null` when there's
/// none.
///
/// On the web, stack traces name compiled JavaScript, so this is usually
/// `null` there. It's only read to word a health-check message, never to
/// make a choice.
String? callerLocation(StackTrace trace) {
  for (final frame in trace.toString().split('\n')) {
    if (frame.contains('package:sheriff/') || _sdk.hasMatch(frame)) continue;
    final match = _location.firstMatch(frame);
    if (match != null) return '${match.group(1)}:${match.group(2)}';
  }
  return null;
}

// An SDK frame names a `dart:` library, as in `(dart:async/zone.dart:1525)`.
final _sdk = RegExp(r'(^|[\s(])dart:');
final _location = RegExp(r'([\w.\-]+\.dart)[ :](\d+)');
