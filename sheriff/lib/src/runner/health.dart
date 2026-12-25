import '../core/case.dart';
import '../core/rejection.dart';

/// Whether rejected cases have passed the filter health check (spec §3.4).
///
/// The check fails when [invalid] exceeds `max(50, 10 × valid)`. Overruns
/// are counted separately, by [tooManyOverruns].
bool tooManyRejections({required int valid, required int invalid}) {
  final limit = valid * 10 < 50 ? 50 : valid * 10;
  return invalid > limit;
}

/// Whether overruns have passed the too-large health check (spec §3.4).
///
/// The check fails when [overruns] are more than 10% of [total] cases, once
/// at least 10 cases have run. The floor keeps one early overrun from failing
/// a property that then settles.
bool tooManyOverruns({required int total, required int overruns}) =>
    total >= 10 && overruns * 10 > total;

/// How many cases each source rejected, for the filter health check.
final class RejectionCounts {
  final Map<String, ({Rejection first, int count})> _bySource = {};

  /// Counts one case rejected by [rejection]. A `null` one isn't counted.
  void add(Rejection? rejection) {
    if (rejection == null) return;
    final previous = _bySource[rejection.source];
    _bySource[rejection.source] = (
      first: previous?.first ?? rejection,
      count: (previous?.count ?? 0) + 1,
    );
  }

  /// The source that rejected the most cases, with its count, or `null`
  /// when none was counted. A tie goes to the source seen first.
  ({Rejection rejection, int count})? get top {
    ({Rejection rejection, int count})? best;
    for (final entry in _bySource.values) {
      if (best == null || entry.count > best.count) {
        best = (rejection: entry.first, count: entry.count);
      }
    }
    return best;
  }
}

/// The filter health-check message (spec §3.4, §10.1).
///
/// It names the source in [rejections] that rejected the most cases, and
/// gives that source's advice, which ends with the fix as code. For `where`
/// and `assume`, that's a bounded generator.
String filterFailure({
  required int valid,
  required int invalid,
  RejectionCounts? rejections,
}) {
  final top = rejections?.top;
  return [
    'Too many cases were rejected: $invalid rejected, $valid valid.',
    if (top != null)
      'Most were rejected by ${top.rejection.source} '
          '(${top.count} of $invalid).',
    top?.rejection.advice ?? boundedGeneratorAdvice,
  ].join('\n');
}

/// The too-large health-check message (spec §3.4).
///
/// [label] is the largest draw in the cases that overran, or `null` when
/// there was none. [maxSteps] is set for a stateful property, which can also
/// make fewer choices by running fewer steps per case.
String overrunFailure({
  required int overruns,
  required int total,
  required String? label,
  int? maxSteps,
}) {
  final lines = [
    'Too many cases made more than $maxChoices choices: '
        '$overruns of $total overran.',
  ];
  if (label != null || maxSteps == null) {
    final name = label ?? 'draw';
    lines.add('The largest draw is labelled `$name`. Give that generator a '
        'bound, such as maxLength:\n'
        "    t.draw(lists(integers(), maxLength: 3), label: '$name');");
  }
  if (maxSteps != null) {
    final fewer = maxSteps > 1 ? maxSteps ~/ 2 : 1;
    lines.add('${label == null ? 'R' : 'Or r'}un fewer steps in each case '
        '(now $maxSteps):\n'
        '    Settings(maxSteps: $fewer)');
  }
  return lines.join('\n');
}

/// The unbounded health-check message, for a draw the exhaust phase can't
/// enumerate (spec §3.4).
///
/// [unbounded] lists each such draw's label and the bound to add. The
/// message names the first, and the others when there are more.
String unboundedFailure(List<({String label, String hint})> unbounded) {
  final seen = <String>{};
  final lines = [
    'exhaustive: checks every input within the generators\' bounds, and '
        'this property draws a value with no bound, so it can\'t be '
        'exhausted. Bound each draw, or remove exhaustive:',
    for (final draw in unbounded)
      if (seen.add('${draw.label}\u0000${draw.hint}'))
        '    label `${draw.label}`: ${draw.hint.startsWith('give') ? '${draw.hint} to enable exhaustive mode' : draw.hint}',
  ];
  return lines.join('\n');
}
