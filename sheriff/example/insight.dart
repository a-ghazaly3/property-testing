// Insight: see what a property checked.
//
// Use these on any property, whatever its pattern, when you need to know
// whether the cases were the ones the law needs: `t.assume` skips cases the
// law doesn't cover, `t.note` adds a value to the failure report,
// `t.collect` and `t.classify` count what the cases looked like, and
// `t.cover` fails the run when too few cases were of a kind you need.
//
// They catch a property that passes for the wrong reason: one whose
// interesting cases (overlapping ranges here) almost never came up.
//
// Run it with `dart test example/insight.dart`. To see the counts of a
// passing run, add `settings: const Settings(verbosity: Verbosity.verbose)`.
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

// The code under test. In a real package it lives in lib/, and the test file
// imports it.

/// The days of one week from [start] up to, but not including, [end].
///
/// Days are numbered 0 (Monday) to 6 (Sunday), so `0 <= start <= end <= 7`.
final class DayRange {
  /// The days from [start] up to [end]. Throws a [RangeError] unless
  /// `0 <= start <= end <= 7`.
  DayRange(this.start, this.end) {
    RangeError.checkValueInInterval(end, 0, 7, 'end');
    RangeError.checkValueInInterval(start, 0, end, 'start');
  }

  /// The first day, or [end] when the range is empty.
  final int start;

  /// The day after the last.
  final int end;

  /// How many days the range holds.
  int get length => end - start;

  /// Whether [day] is in the range.
  bool contains(int day) => start <= day && day < end;

  /// Whether the two ranges share a day.
  bool overlaps(DayRange other) => intersection(other).length > 0;

  /// The days in both ranges: an empty range when they share none.
  DayRange intersection(DayRange other) {
    final from = start > other.start ? start : other.start;
    final to = end < other.end ? end : other.end;
    return from < to ? DayRange(from, to) : DayRange(from, from);
  }

  /// The shortest range that holds both.
  DayRange span(DayRange other) => DayRange(
        start < other.start ? start : other.start,
        end > other.end ? end : other.end,
      );

  @override
  String toString() => 'DayRange($start, $end)';
}

// "0 <= start <= end <= 7": draw start, then an end no earlier. One week is
// small enough that the whole documented range makes overlaps common.
final dayRanges = composite((t) {
  final start = t.draw(integers(min: 0, max: 7), label: 'start');
  final end = t.draw(integers(min: start, max: 7), label: 'end');
  return DayRange(start, end);
});

// The tests: one group per declaration under test.
void main() {
  group('DayRange', () {
    property('a day is in the intersection exactly when it is in both', (t) {
      final a = t.draw(dayRanges, label: 'a');
      final b = t.draw(dayRanges, label: 'b');
      final day = t.draw(integers(min: 0, max: 6), label: 'day');
      final both = a.intersection(b);
      t.note('intersection = $both'); // in the report only if this case fails
      t.collect(both.length, label: 'shared days'); // how the sizes spread
      t.classify(a.contains(day) && b.contains(day), 'day in both');
      // The law is dull when the ranges share no day. Ask that at least 5%
      // of cases overlap: runs give about 20%, so any seed passes, and a
      // generator that drew mostly empty ranges would fail here.
      t.cover(5, a.overlaps(b), 'ranges overlap');
      expect(both.contains(day), a.contains(day) && b.contains(day));
    });

    property('overlapping ranges span their lengths less what they share', (t) {
      final a = t.draw(dayRanges, label: 'a');
      final b = t.draw(dayRanges, label: 'b');
      // The law says nothing about ranges with a gap between them, so skip
      // those cases. assume fits a condition that ties several draws
      // together and holds in a fair share of cases: about one in five here,
      // and the health check fails past ten rejected cases per valid one.
      // When it seldom holds, build the cases with a generator instead.
      t.assume(a.overlaps(b));
      expect(a.span(b).length, a.length + b.length - a.intersection(b).length);
    });
  });
}
