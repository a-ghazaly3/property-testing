// Edge bias and random values in the generate phase (spec §3.2, D7). Every
// test here is seeded, so none is flaky: "statistically" means many draws
// from fixed seeds.
import 'package:sheriff/src/core/case.dart';
import 'package:sheriff/src/core/choice.dart';
import 'package:sheriff/src/core/random_values.dart';
import 'package:sheriff/src/random/prng.dart';
import 'package:test/test.dart';

/// A double's identity for sets: tells -0.0 from 0.0, and every NaN alike.
String key(double x) =>
    x.isNaN ? 'NaN' : (x == 0 && x.isNegative ? '-0.0' : x.toString());

/// Generate-mode cases sharing one PRNG seeded with [seed]: a fresh case
/// for every 1,000 draws, well below the overrun limit.
Iterable<ConcreteTestCase> cases(int count, double edgeBias, int seed) sync* {
  final prng = Prng(seed);
  for (var made = 0; made < count; made += 1000) {
    yield ConcreteTestCase.generate(prng, edgeBias: edgeBias);
  }
}

/// [count] integer draws from [min] to [max].
List<int> drawIntegers(int count,
    {int? min, int? max, double edgeBias = 0.5, int seed = 1}) {
  final values = <int>[];
  for (final t in cases(count, edgeBias, seed)) {
    while (values.length < count && t.choices.length < 1000) {
      values.add(t.drawInteger(min: min, max: max));
    }
  }
  return values;
}

/// [count] float draws with the given constraints.
List<double> drawFloats(int count,
    {double? min,
    double? max,
    bool allowNaN = false,
    bool allowInfinity = false,
    double edgeBias = 0.5,
    int seed = 1}) {
  final values = <double>[];
  for (final t in cases(count, edgeBias, seed)) {
    while (values.length < count && t.choices.length < 1000) {
      values.add(t.drawFloat(
          min: min,
          max: max,
          allowNaN: allowNaN,
          allowInfinity: allowInfinity));
    }
  }
  return values;
}

void main() {
  group('integer edges', () {
    test('are the spec §3.2 values inside the range, in order', () {
      expect(integerEdges(-1000, 1000),
          [-1000, -999, -1, 0, 1, 999, 1000, 256, -256, 255, -255]);
      expect(integerEdges(1, 5), [1, 2, 4, 5]);
      expect(integerEdges(7, 7), [7]);
      // 0 and 1 are already there as lower and lower + 1.
      expect(
          integerEdges(0, 70000), [0, 1, 69999, 70000, 256, 255, 65536, 65535]);
    });

    test('of an unbounded draw include the platform limits', () {
      final edges = integerEdges(minDrawableInt, maxDrawableInt);
      const powers = [256, 65536, 2147483648, 4294967296];
      for (final p in powers) {
        expect(edges, containsAll([p, -p, p - 1, -(p - 1)]));
      }
      expect(edges, containsAll([minDrawableInt, maxDrawableInt, -1, 0, 1]));
      if (intsAreDoubles) {
        // 2^53 is beyond JS's exact range; 2^53 − 1 is its limit.
        expect(edges, isNot(contains(9007199254740992)));
        expect(edges, contains(9007199254740991));
        expect(edges, hasLength(4 * 4 + 7));
      } else {
        expect(
            edges,
            containsAll(
                [9007199254740992, -9007199254740992, 9007199254740991]));
        expect(edges, contains(minDrawableInt + 1));
        expect(edges, hasLength(5 * 4 + 7));
      }
      expect(edges.toSet(), hasLength(edges.length));
    });

    test('every edge in range appears over many seeded draws', () {
      for (final (min, max) in [
        (-1000, 1000),
        (0, 9),
        (null, null),
        (0, null),
        (null, -5),
        (-70000, 4294967296),
      ]) {
        final drawn = drawIntegers(4000, min: min, max: max).toSet();
        final edges =
            integerEdges(min ?? minDrawableInt, max ?? maxDrawableInt);
        expect(drawn, containsAll(edges), reason: 'range [$min, $max]');
      }
    });

    test('with edge bias 1, every draw is an edge', () {
      expect(drawIntegers(2000, min: -1000, max: 1000, edgeBias: 1).toSet(),
          integerEdges(-1000, 1000).toSet());
    });
  });

  group('float edges', () {
    test('are the spec §3.2 values the constraints permit, in order', () {
      expect(floatEdges(const FloatChoice(0, min: -2.5, max: 10.0)).map(key), [
        key(0.0),
        key(-0.0),
        key(1.0),
        key(-1.0),
        key(-2.5),
        key(10.0),
        key(double.minPositive),
        key(-double.minPositive),
      ]);
      expect(floatEdges(const FloatChoice(0, min: 0.0, max: 1.0)).map(key),
          [key(0.0), key(1.0), key(double.minPositive)]);
      final wide =
          floatEdges(const FloatChoice(0, allowNaN: true, allowInfinity: true));
      expect(wide.map(key), [
        key(0.0),
        key(-0.0),
        key(1.0),
        key(-1.0),
        key(double.minPositive),
        key(-double.minPositive),
        key(double.maxFinite),
        key(-double.maxFinite),
        key(double.nan),
        key(double.infinity),
        key(double.negativeInfinity),
      ]);
    });

    test('every edge in range appears over many seeded draws', () {
      for (final c in const [
        FloatChoice(0, min: -2.5, max: 10.0),
        FloatChoice(0, allowNaN: true, allowInfinity: true),
        FloatChoice(0),
        FloatChoice(0, min: 0.0, allowInfinity: true),
      ]) {
        final drawn = drawFloats(4000,
                min: c.min,
                max: c.max,
                allowNaN: c.allowNaN,
                allowInfinity: c.allowInfinity)
            .map(key)
            .toSet();
        expect(drawn, containsAll(floatEdges(c).map(key)), reason: '$c');
      }
    });
  });

  group('random values', () {
    test('integers stay inside their bounds', () {
      for (final (min, max) in [
        (0, 9),
        (-1000, 1000),
        (5, 5),
        (1000000, 2000000),
        (-4294967296, 4294967296),
        (0, null),
        (null, 0),
      ]) {
        for (final edgeBias in [0.0, 0.5]) {
          for (final v
              in drawIntegers(2000, min: min, max: max, edgeBias: edgeBias)) {
            expect(v >= (min ?? minDrawableInt) && v <= (max ?? maxDrawableInt),
                isTrue,
                reason: '$v outside [$min, $max]');
          }
        }
      }
    });

    test('unbounded integers stay within the platform limits, ±2^53 on JS', () {
      final values = drawIntegers(20000, edgeBias: 0.2, seed: 7);
      for (final v in values) {
        expect(v >= minDrawableInt && v <= maxDrawableInt, isTrue,
            reason: '$v');
      }
      // Draws reach well beyond 32 bits, on every platform.
      expect(values.where((v) => v.abs() > 4294967296 * 1024), isNotEmpty);
    });

    test('small widths draw near the simplest value of a far range', () {
      final values =
          drawIntegers(2000, min: 1000000, max: 2000000, edgeBias: 0);
      final near = values.where((v) => v < 1000000 + 128).length;
      // The 8-bit window, a quarter of draws, lands within 128 of the bound.
      expect(near, greaterThan(300));
    });

    test('an unbounded draw gives both signs', () {
      final values = drawIntegers(2000, edgeBias: 0, seed: 3);
      expect(values.where((v) => v < 0), isNotEmpty);
      expect(values.where((v) => v > 0), isNotEmpty);
    });

    test('floats stay inside their bounds', () {
      for (final c in const [
        FloatChoice(0, min: -10.0, max: 10.0),
        FloatChoice(0, min: 0.0),
        FloatChoice(0, max: -1e6),
        FloatChoice(0, min: 0.25, max: 0.5),
        FloatChoice(0, min: -double.maxFinite, max: double.maxFinite),
        FloatChoice(0),
      ]) {
        for (final edgeBias in [0.0, 0.5]) {
          for (final v
              in drawFloats(2000, min: c.min, max: c.max, edgeBias: edgeBias)) {
            expect(c.permits(v), isTrue, reason: '$v outside $c');
          }
        }
      }
    });

    test('booleans follow p', () {
      final t = ConcreteTestCase.generate(Prng(5), edgeBias: 0.5);
      final trues = [for (var i = 0; i < 4000; i++) t.drawBoolean(p: 0.25)]
          .where((b) => b)
          .length;
      expect(trues, inInclusiveRange(850, 1150));
      expect(t.drawBoolean(p: 0), isFalse);
      expect(t.drawBoolean(p: 1), isTrue);
    });
  });
}
