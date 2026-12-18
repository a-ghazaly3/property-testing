import '../core/case.dart';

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

/// The filter health-check message (spec §3.4, §10.1).
///
/// It tells the user to use a bounded generator instead of `.where` or
/// `assume`.
String filterFailure({required int valid, required int invalid}) =>
    'Too many cases were rejected by where or assume: '
    '$invalid rejected, $valid valid.\n'
    'Use a bounded generator, e.g. integers(min: 1), instead of '
    '.where or assume:\n'
    '    integers(min: 1)';

/// The too-large health-check message (spec §3.4).
///
/// [label] is the largest span in the cases that overran.
String overrunFailure({
  required int overruns,
  required int total,
  required String? label,
}) {
  final name = label ?? 'draw';
  return 'Too many cases made more than $maxChoices choices: '
      '$overruns of $total overran.\n'
      'The largest draw is labelled `$name`. Give that generator a bound, '
      'such as maxLength:\n'
      "    t.draw(lists(integers(), maxLength: 3), label: '$name');";
}
