// The choice kinds, their constraints and the simplicity order (spec §3.2).
import 'package:sheriff/src/core/choice.dart';
import 'package:test/test.dart';

/// [values] sorted by [compare], simplest first.
List<T> sortedBy<T>(List<T> values, int Function(T a, T b) compare) =>
    [...values]..sort(compare);

/// Whether this runs on JS, checked at run time, apart from [intsAreDoubles].
final bool onJs = (0.5 + 0.5) is int;

void main() {
  test('the platform limits match the platform', () {
    expect(intsAreDoubles, onJs);
    if (onJs) {
      expect(maxDrawableInt, 9007199254740991);
      expect(minDrawableInt, -9007199254740991);
    } else {
      // 2^63 − 1 and −2^63, the 64-bit int limits.
      expect(maxDrawableInt, 0x7FFFFFFF * 0x100000000 + 0xFFFFFFFF);
      expect(minDrawableInt, -maxDrawableInt - 1);
    }
  });

  group('integers', () {
    test('order 0, 1, -1, 2, -2, …', () {
      expect(sortedBy([3, -3, 2, -2, 1, -1, 0], IntegerChoice.compareValues),
          [0, 1, -1, 2, -2, 3, -3]);
    });

    test('order the int limits by magnitude, then sign', () {
      expect(
          sortedBy([minDrawableInt, maxDrawableInt, -1, 1000],
              IntegerChoice.compareValues),
          [-1, 1000, maxDrawableInt, minDrawableInt]);
      expect(IntegerChoice.compareValues(minDrawableInt, minDrawableInt), 0);
    });

    test('the simplest value is 0 clamped into the range', () {
      expect(const IntegerChoice(7).simplest, 0);
      expect(const IntegerChoice(7, min: -3, max: 3).simplest, 0);
      expect(const IntegerChoice(7, min: 5, max: 10).simplest, 5);
      expect(const IntegerChoice(-7, min: -10, max: -5).simplest, -5);
      expect(const IntegerChoice(7, min: 5).simplest, 5);
      expect(const IntegerChoice(-7, max: -5).simplest, -5);
      expect(const IntegerChoice(5, min: 5, max: 10).isSimplest, isTrue);
      expect(const IntegerChoice(6, min: 5, max: 10).isSimplest, isFalse);
    });

    test('clamp into the range, and to the platform limits when unbounded', () {
      const bounded = IntegerChoice(0, min: 0, max: 10);
      expect(bounded.clamp(20), 10);
      expect(bounded.clamp(-5), 0);
      expect(bounded.clamp(4), 4);
      expect(bounded.permits(10), isTrue);
      expect(bounded.permits(11), isFalse);

      const unbounded = IntegerChoice(0);
      expect(unbounded.unbounded, isTrue);
      expect(unbounded.lower, minDrawableInt);
      expect(unbounded.upper, maxDrawableInt);
      expect(unbounded.clamp(maxDrawableInt), maxDrawableInt);
      if (onJs) {
        // Beyond the exact range of a JS number.
        expect(unbounded.clamp(9007199254740992 * 4), maxDrawableInt);
      }
    });

    test('are unbounded when either bound is missing', () {
      expect(const IntegerChoice(0, min: 0).unbounded, isTrue);
      expect(const IntegerChoice(0, max: 0).unbounded, isTrue);
      expect(const IntegerChoice(0, min: 0, max: 0).unbounded, isFalse);
    });
  });

  group('booleans', () {
    test('order false before true', () {
      expect(
          sortedBy([true, false], BooleanChoice.compareValues), [false, true]);
      expect(const BooleanChoice(true).compareTo(const BooleanChoice(false)),
          greaterThan(0));
    });

    test('the simplest value is false, unless p is 1', () {
      expect(const BooleanChoice(true).simplest, isFalse);
      expect(const BooleanChoice(true, p: 0.99).simplest, isFalse);
      expect(const BooleanChoice(true, p: 1).simplest, isTrue);
    });

    test('p of 0 or 1 permits one value only, and clamp picks it', () {
      expect(const BooleanChoice(false, p: 0).clamp(true), isFalse);
      expect(const BooleanChoice(false, p: 1).clamp(false), isTrue);
      expect(const BooleanChoice(false, p: 0.5).clamp(true), isTrue);
    });
  });

  group('floats', () {
    test('order finite, infinite, NaN; whole, fraction; magnitude; sign', () {
      final values = [
        double.nan,
        double.negativeInfinity,
        double.infinity,
        1.5,
        -0.5,
        0.5,
        double.minPositive,
        double.maxFinite,
        -2.0,
        2.0,
        -1.0,
        1.0,
        -0.0,
        0.0,
      ];
      final sorted = sortedBy(values, FloatChoice.compareValues);
      expect(sorted.sublist(0, 13), [
        0.0,
        -0.0,
        1.0,
        -1.0,
        2.0,
        -2.0,
        double.maxFinite,
        double.minPositive,
        0.5,
        -0.5,
        1.5,
        double.infinity,
        double.negativeInfinity,
      ]);
      expect(sorted.last.isNaN, isTrue);
      // -0.0 == 0.0 in Dart, so check the sign directly.
      expect(sorted[0].isNegative, isFalse);
      expect(sorted[1].isNegative, isTrue);
    });

    test('the simplest value is the first permitted in that order', () {
      FloatChoice f({double? min, double? max}) =>
          FloatChoice(0, min: min, max: max);
      expect(f().simplest, 0.0);
      expect(f(min: 0.25, max: 0.75).simplest, 0.25);
      expect(f(min: -0.75, max: -0.25).simplest, -0.25);
      expect(f(min: 0.5, max: 3.7).simplest, 1.0);
      expect(f(min: -5.5, max: -1.5).simplest, -2.0);
      expect(f(min: 2.5, max: 2.5).simplest, 2.5);
      expect(f(min: 1e300).simplest, 1e300);
      final negativeZero = f(min: -1.0, max: -0.0).simplest;
      expect(negativeZero, 0.0);
      expect(negativeZero.isNegative, isTrue);
      expect(
          const FloatChoice(0, min: double.infinity, allowInfinity: true)
              .simplest,
          double.infinity);
    });

    test('NaN and the infinities are permitted only when allowed', () {
      const plain = FloatChoice(0);
      expect(plain.permits(double.nan), isFalse);
      expect(plain.permits(double.infinity), isFalse);
      expect(plain.permits(double.maxFinite), isTrue);
      expect(plain.clamp(double.infinity), double.maxFinite);
      expect(plain.clamp(double.negativeInfinity), -double.maxFinite);
      expect(plain.clamp(double.nan), 0.0);

      const wide = FloatChoice(0, allowNaN: true, allowInfinity: true);
      expect(wide.permits(double.nan), isTrue);
      expect(wide.permits(double.negativeInfinity), isTrue);
      expect(wide.clamp(double.nan).isNaN, isTrue);

      // An infinity only on a side with no finite bound.
      const halfOpen = FloatChoice(0, min: 0.0, allowInfinity: true);
      expect(halfOpen.permits(double.infinity), isTrue);
      expect(halfOpen.permits(double.negativeInfinity), isFalse);
    });

    test('-0.0 is below 0.0', () {
      const nonNegative = FloatChoice(0, min: 0.0, max: 1.0);
      expect(nonNegative.permits(-0.0), isFalse);
      final clamped = nonNegative.clamp(-0.0);
      expect(clamped, 0.0);
      expect(clamped.isNegative, isFalse);
    });
  });

  group('choices', () {
    test('compare by kind first: integers, booleans, floats', () {
      final choices = <Choice<Object>>[
        const FloatChoice(0),
        const BooleanChoice(false),
        const IntegerChoice(99),
      ];
      expect(sortedBy(choices, (a, b) => a.compareTo(b)).map((c) => c.kind),
          ChoiceKind.values);
    });

    test('compare by value alone, ignoring constraints and forcing', () {
      expect(
          const IntegerChoice(3, min: 0, max: 10)
              .compareTo(const IntegerChoice(3, min: 3, max: 4)),
          0);
      expect(
          const BooleanChoice(true, forced: true)
              .compareTo(const BooleanChoice(true)),
          0);
    });

    test('compare in shortlex order: fewer first, then the first difference',
        () {
      const a = [IntegerChoice(5), IntegerChoice(5)];
      const b = [IntegerChoice(0), IntegerChoice(0), IntegerChoice(0)];
      expect(compareShortlex(a, b), lessThan(0));
      expect(compareShortlex(b, a), greaterThan(0));
      const c = [IntegerChoice(5), IntegerChoice(-1)];
      const d = [IntegerChoice(5), IntegerChoice(2)];
      expect(compareShortlex(c, d), lessThan(0));
      expect(compareShortlex(c, c), 0);
    });

    test('withValue keeps the constraints and forcing', () {
      expect(const IntegerChoice(3, min: 0, max: 9).withValue(50),
          const IntegerChoice(50, min: 0, max: 9));
      expect(const BooleanChoice(true, p: 0.25, forced: true).withValue(false),
          const BooleanChoice(false, p: 0.25, forced: true));
      expect(const FloatChoice(1, min: 0, allowNaN: true).withValue(2),
          const FloatChoice(2, min: 0, allowNaN: true));
    });

    test('equal floats: NaN equals NaN, -0.0 differs from 0.0', () {
      expect(const FloatChoice(double.nan), const FloatChoice(double.nan));
      expect(const FloatChoice(0.0), isNot(const FloatChoice(-0.0)));
      expect(const FloatChoice(double.nan).hashCode,
          const FloatChoice(double.nan).hashCode);
    });
  });
}
