import '../core/case.dart';
import '../core/test_case.dart';
import 'distinct.dart';
import 'generator.dart';
import 'misuse.dart';

/// A generator of `Duration`s from [min] to [max], both inclusive.
///
/// A missing bound means no limit on that side. Durations are drawn as a
/// whole number of microseconds, as `integers` draws an `int`, so random
/// cases favour zero, ±1 µs and the bounds. On the web (JS), unbounded draws
/// stay within ±2^53 µs, about 285 years.
///
/// - **Shrinks toward** zero, or the bound nearest zero.
/// - **Bounds** read like `durations 0:00:00.000000–1:00:00.000000`.
///
/// ```dart
/// final timeout = t.draw(
///     durations(min: Duration.zero, max: const Duration(minutes: 5)),
///     label: 'timeout');
/// ```
///
/// Throws an [ArgumentError] when [min] is greater than [max]. The message
/// gives the corrected call.
Generator<Duration> durations({Duration? min, Duration? max}) {
  if (min != null && max != null && min > max) {
    misuse(
      'durations(min: $min, max: $max): min is greater than max.',
      'durations(min: ${_code(max)}, max: ${_code(min)})',
    );
  }
  return _Durations(min, max);
}

String _code(Duration d) => 'Duration(microseconds: ${d.inMicroseconds})';

/// A generator of `DateTime`s from [min] to [max], both inclusive.
///
/// Bounds are compared as instants. The defaults are
/// 0001-01-01T00:00:00Z and 9999-12-31T23:59:59.999999Z. The value is
/// drawn field by field in UTC (year, month, day, hour, minute, second,
/// millisecond, microsecond), and each field favours its edges, so random
/// cases hit month ends, February 29, midnight and the last microsecond of a
/// day.
///
/// With [utc] `true` (the default) the result is in UTC. With `false` the
/// same instant comes back as local time: a seed gives the same instant on
/// every machine, but the local fields depend on its time zone. On the web,
/// `DateTime` has no microseconds, so that field is dropped.
///
/// - **Shrinks toward** 2000-01-01T00:00:00Z, or the bound nearest it.
/// - **Bounds** read like `dateTimes`, or
///   `dateTimes 2024-01-01T00:00:00.000Z–2024-12-31T23:59:59.999Z` when a
///   bound is given.
///
/// ```dart
/// final due = t.draw(
///     dateTimes(min: DateTime.utc(2024), max: DateTime.utc(2025)),
///     label: 'due');
/// ```
///
/// Throws an [ArgumentError] when [min] is after [max]. The message gives
/// the corrected call.
Generator<DateTime> dateTimes({DateTime? min, DateTime? max, bool utc = true}) {
  if (min != null && max != null && min.isAfter(max)) {
    misuse(
      'dateTimes(min: ${min.toIso8601String()}, max: ${max.toIso8601String()}): '
          'min is after max.',
      "dateTimes(min: DateTime.parse('${max.toIso8601String()}'), "
          "max: DateTime.parse('${min.toIso8601String()}'))",
    );
  }
  return _DateTimes(min, max, utc);
}

final class _Durations extends Generator<Duration> implements CountsValues {
  const _Durations(this.min, this.max);

  final Duration? min;
  final Duration? max;

  @override
  Duration generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    if (min == null || max == null) {
      c.noteUnboundedDraw('give `min` and `max`');
    }
    return Duration(
      microseconds: c.drawInteger(
        min: min?.inMicroseconds,
        max: max?.inMicroseconds,
      ),
    );
  }

  @override
  int? get distinctValues {
    final low = min;
    final high = max;
    if (low == null || high == null) return null;
    final span = high.inMicroseconds - low.inMicroseconds;
    return span < 0 || span >= manyValues ? null : span + 1;
  }

  @override
  String get bounds {
    if (min != null && max != null) return 'durations $min–$max';
    if (min != null) return 'durations from $min';
    if (max != null) return 'durations up to $max';
    return 'durations';
  }
}

final class _DateTimes extends Generator<DateTime> {
  _DateTimes(this.min, this.max, this.utc);

  final DateTime? min;
  final DateTime? max;
  final bool utc;

  /// The year a date shrinks toward, when the bounds allow it.
  static const _originYear = 2000;

  static final _defaultMin = DateTime.utc(1);
  static final _defaultMax = DateTime.utc(9999, 12, 31, 23, 59, 59, 999, 999);

  @override
  DateTime generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    final low = (min ?? _defaultMin).toUtc();
    final high = (max ?? _defaultMax).toUtc();

    // Each field stays inside the bounds while the fields before it equal
    // the bound's, so the value never leaves [low, high].
    var lowTight = true;
    var highTight = true;
    int field(int floor, int ceiling, int lowField, int highField) {
      final value = c.drawInteger(
        min: lowTight ? lowField : floor,
        max: highTight ? highField : ceiling,
      );
      lowTight = lowTight && value == lowField;
      highTight = highTight && value == highField;
      return value;
    }

    // The year is drawn as an offset from 2000, so it shrinks there.
    final year = _originYear +
        c.drawInteger(
          min: low.year - _originYear,
          max: high.year - _originYear,
        );
    lowTight = year == low.year;
    highTight = year == high.year;
    final month = field(1, 12, low.month, high.month);
    final day = field(1, _daysIn(year, month), low.day, high.day);
    final hour = field(0, 23, low.hour, high.hour);
    final minute = field(0, 59, low.minute, high.minute);
    final second = field(0, 59, low.second, high.second);
    final millisecond = field(0, 999, low.millisecond, high.millisecond);
    final microsecond = field(0, 999, low.microsecond, high.microsecond);
    // Added as a Duration: on the web it's below a millisecond and drops.
    final value = DateTime.utc(
      year,
      month,
      day,
      hour,
      minute,
      second,
      millisecond,
    ).add(Duration(microseconds: microsecond));
    return utc ? value : value.toLocal();
  }

  static int _daysIn(int year, int month) =>
      DateTime.utc(year, month + 1, 0).day;

  @override
  String get bounds {
    if (min == null && max == null) return 'dateTimes';
    final low = (min ?? _defaultMin).toUtc().toIso8601String();
    final high = (max ?? _defaultMax).toUtc().toIso8601String();
    return 'dateTimes $low–$high';
  }
}
