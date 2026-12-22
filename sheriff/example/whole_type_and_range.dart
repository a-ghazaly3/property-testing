// Pattern: the whole type and the documented range, as a pair.
//
// Use it wherever an int meets arithmetic. Write one property over the whole
// type, `integers()`, and one over the range the docs promise. The first
// reaches the extremes, where arithmetic overflows (Dart ints wrap on the VM
// and on mobile). The second spends every case where real values live, which
// whole-type draws reach only now and then.
//
// It catches overflow at the edges, clamping that comes too late, and
// mistakes inside the range that edge values never show.
//
// Run it with `dart test example/whole_type_and_range.dart`.
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

// The code under test. In a real package it lives in lib/, and the test file
// imports it.

/// The duty byte, 0 to 255, that sets a dimmer to [percent] brightness.
///
/// [percent] is 0 to 100. Any other value is clamped: below 0 is off, above
/// 100 is full brightness.
int dutyByte(int percent) => (percent.clamp(0, 100) * 255 + 50) ~/ 100;

/// The brightness percentage, 0 to 100, nearest to the duty byte [duty].
///
/// [duty] is 0 to 255.
int percentOf(int duty) {
  RangeError.checkValueInInterval(duty, 0, 255, 'duty');
  return (duty * 100 + 127) ~/ 255;
}

// The tests: one group per function under test.
void main() {
  group('dutyByte', () {
    // The whole type: the doc accepts any int and clamps it, so nothing
    // rules out the extremes. If the clamp came after `* 255`, the largest
    // ints would wrap to negative bytes, and this property would say so.
    forAll1('every int gives a byte from 0 to 255', integers(), (percent) {
      expect(dutyByte(percent), inInclusiveRange(0, 255));
    }, labels: ['percent']);

    forAll1('below 0 is off and above 100 is full', integers(), (percent) {
      if (percent < 0) expect(dutyByte(percent), 0);
      if (percent > 100) expect(dutyByte(percent), 255);
    }, labels: ['percent']);

    // The documented range: "percent is 0 to 100". A whole-type draw lands
    // here only now and then, so this property makes every case count.
    forAll2(
      'a brighter percentage never gives a smaller byte',
      integers(min: 0, max: 100),
      integers(min: 0, max: 100),
      (a, b) {
        final (dim, bright) = a <= b ? (a, b) : (b, a);
        expect(dutyByte(bright), greaterThanOrEqualTo(dutyByte(dim)));
      },
      labels: ['a', 'b'],
    );

    // Not this: forAll1(..., integers(min: -1000, max: 1000), ...) on the
    // first two laws, to keep `* 255` from overflowing. Narrowing a draw to
    // dodge overflow hides the bug the whole type is there to find. If the
    // whole-type property fails, that's a finding: report it.
  });

  group('percentOf', () {
    // "percent is 0 to 100": the round trip only promises to hold there.
    forAll1(
      'gives back the percentage a byte came from',
      integers(min: 0, max: 100),
      (percent) {
        expect(percentOf(dutyByte(percent)), percent);
      },
      labels: ['percent'],
    );
  });
}
