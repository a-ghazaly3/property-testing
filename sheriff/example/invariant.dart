// Pattern: invariant.
//
// Use it for a pure function whose result always has some checkable shape,
// whatever the input: the parts add up to the total, the output is sorted,
// every line fits the width. State the shape, not how to compute the result.
//
// It catches results that are wrong in a way you can see without working out
// the right answer: an item lost or counted twice, a part off by more than
// the docs allow.
//
// Run it with `dart test example/invariant.dart`.
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

// The code under test. In a real package it lives in lib/, and the test file
// imports it.

/// Shares [total] items among [buckets] as evenly as possible. The first
/// `total % buckets` buckets get one item more than the rest.
///
/// [total] must be at least 0, and [buckets] from 1 to 1000.
List<int> distribute(int total, int buckets) {
  if (total < 0) throw RangeError.range(total, 0, null, 'total');
  RangeError.checkValueInInterval(buckets, 1, 1000, 'buckets');
  final share = total ~/ buckets;
  final extra = total % buckets;
  return [for (var i = 0; i < buckets; i++) i < extra ? share + 1 : share];
}

// The tests: one group per function under test.
void main() {
  group('distribute', () {
    // "total must be at least 0": no upper bound, so the largest int is in
    // range, and integers() draws it often. That's where sums overflow.
    final totals = integers(min: 0);
    // "buckets from 1 to 1000".
    final bucketCounts = integers(min: 1, max: 1000);

    forAll2(
      'the parts add up to the total',
      totals,
      bucketCounts,
      (total, buckets) {
        final parts = distribute(total, buckets);
        expect(parts.fold<int>(0, (sum, part) => sum + part), total);
      },
      labels: ['total', 'buckets'],
    );

    forAll2('there is one part per bucket', totals, bucketCounts, (
      total,
      buckets,
    ) {
      expect(distribute(total, buckets), hasLength(buckets));
    }, labels: ['total', 'buckets']);

    forAll2(
      'no two parts differ by more than one',
      totals,
      bucketCounts,
      (total, buckets) {
        final parts = distribute(total, buckets);
        final smallest = parts.reduce((a, b) => a < b ? a : b);
        final largest = parts.reduce((a, b) => a > b ? a : b);
        expect(largest - smallest, lessThanOrEqualTo(1));
      },
      labels: ['total', 'buckets'],
    );

    forAll2('the larger parts come first', totals, bucketCounts, (
      total,
      buckets,
    ) {
      final parts = distribute(total, buckets);
      for (var i = 1; i < parts.length; i++) {
        expect(parts[i], lessThanOrEqualTo(parts[i - 1]), reason: 'part $i');
      }
    }, labels: ['total', 'buckets']);

    // The doc rules out a negative total, so check what it does then. With
    // the laws above, every int is covered.
    forAll1('a negative total throws a RangeError', integers(max: -1), (
      total,
    ) {
      expect(() => distribute(total, 1), throwsRangeError);
    }, labels: ['total']);

    // Not this: expect(parts.first, total ~/ buckets + 1). That repeats the
    // implementation's formula, so it passes whenever the formula is wrong
    // in the same way. The laws above hold for any correct answer.
  });
}
