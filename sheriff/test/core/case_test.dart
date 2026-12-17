// The concrete test case: replay, clamping, the simplest-value fill, overrun,
// forced choices, spans, status and determinism (spec §3.2, §3.3). CI runs
// this file on the VM, on Chrome (JS) and on Chrome (wasm); the golden test
// at the bottom must give the same choices on all three.
import 'package:sheriff/src/core/case.dart';
import 'package:sheriff/src/core/choice.dart';
import 'package:sheriff/src/core/random_values.dart';
import 'package:sheriff/src/core/test_case.dart';
import 'package:sheriff/src/gen/generator.dart';
import 'package:sheriff/src/random/prng.dart';
import 'package:test/test.dart';

// Test generators, standing in for ticket A6's. They use only the
// choice-level API that A6's generators will use.

/// Integers from [min] to [max].
final class Ints extends Generator<int> {
  const Ints({this.min, this.max});

  final int? min;
  final int? max;

  @override
  int generate(TestCase t) =>
      ConcreteTestCase.of(t).drawInteger(min: min, max: max);

  @override
  String get bounds => 'test integers';
}

/// Lists, drawn as spec §3.2 describes: a "continue?" boolean before each
/// element, forced `true` below [minLength] and `false` at [maxLength].
final class Lists<T> extends Generator<List<T>> {
  const Lists(this.of, {this.minLength = 0, this.maxLength});

  final Generator<T> of;
  final int minLength;
  final int? maxLength;

  @override
  List<T> generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    final out = <T>[];
    while (true) {
      final max = maxLength;
      final forced = out.length < minLength
          ? true
          : (max != null && out.length >= max ? false : null);
      if (!c.drawBoolean(p: 0.8, forced: forced)) return out;
      out.add(t.draw(of));
    }
  }

  @override
  String get bounds => 'test lists';
}

/// Pairs, with the first part labelled `first` and the second unlabelled.
final class Pairs<A, B> extends Generator<(A, B)> {
  const Pairs(this.a, this.b);

  final Generator<A> a;
  final Generator<B> b;

  @override
  (A, B) generate(TestCase t) => (t.draw(a, label: 'first'), t.draw(b));

  @override
  String get bounds => 'test pairs';
}

/// A generator that opens a span and throws before closing it.
final class Throws extends Generator<int> {
  const Throws();

  @override
  int generate(TestCase t) {
    final c = ConcreteTestCase.of(t)
      ..drawInteger(min: 0, max: 9)
      ..startSpan('inner');
    c.drawBoolean();
    throw StateError('planted');
  }

  @override
  String get bounds => 'throws';
}

/// A test case sheriff didn't make.
final class FakeTestCase implements TestCase {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Matches a [StopCase] with [status].
Matcher stopsWith(CaseStatus status) =>
    throwsA(isA<StopCase>().having((s) => s.status, 'status', status));

/// A fixed mix of draws: through generators, and straight at the choice
/// level.
List<Object> mixedDraws(ConcreteTestCase t) => [
      t.draw(const Ints(min: -50, max: 50), label: 'n'),
      t.draw(const Lists(Ints(), maxLength: 4), label: 'xs'),
      t.draw(const Pairs(Ints(min: 0, max: 3), Lists(Ints(max: 0))),
          label: 'pair'),
      t.drawBoolean(p: 0.3),
      t.drawFloat(min: -1.0, max: 1.0),
      t.drawFloat(allowNaN: true, allowInfinity: true),
      t.drawInteger(),
    ];

void main() {
  group('replay', () {
    test('gives back identical values and choices', () {
      for (final seed in [1, 2, 3, 0xDEADBEEF]) {
        final original =
            ConcreteTestCase.generate(Prng(seed), edgeBias: earlyEdgeBias);
        final values = mixedDraws(original);
        final replay = ConcreteTestCase.replay(original.choices);
        expect(mixedDraws(replay).toString(), values.toString());
        expect(replay.choices, original.choices);
      }
    });

    test('clamps a value that no longer fits its constraints', () {
      final t = ConcreteTestCase.replay(const [
        IntegerChoice(50),
        IntegerChoice(-3),
        FloatChoice(5.0),
        FloatChoice(double.nan),
        BooleanChoice(true),
        FloatChoice(-0.0),
      ]);
      expect(t.drawInteger(min: 0, max: 10), 10);
      expect(t.drawInteger(min: 1, max: 5), 1);
      expect(t.drawFloat(min: 0.0, max: 1.0), 1.0);
      expect(t.drawFloat(min: 2.0, max: 3.0), 2.0);
      expect(t.drawBoolean(p: 0), isFalse);
      final zero = t.drawFloat(min: 0.0, max: 1.0);
      expect(zero.isNegative, isFalse);
      // The recorded choices carry the new constraints.
      expect(t.choices.take(3), const [
        IntegerChoice(10, min: 0, max: 10),
        IntegerChoice(1, min: 1, max: 5),
        FloatChoice(1.0, min: 0.0, max: 1.0),
      ]);
    });

    test('gives the simplest value to a choice of a different kind', () {
      final t = ConcreteTestCase.replay(
          const [BooleanChoice(true), IntegerChoice(7), FloatChoice(9.5)]);
      expect(t.drawInteger(min: 3, max: 9), 3);
      expect(t.drawFloat(min: 0.5, max: 2.0), 1.0);
      expect(t.drawBoolean(), isFalse);
    });

    test('fills every choice past the prefix with its simplest value', () {
      final t = ConcreteTestCase.replay(const [IntegerChoice(4)]);
      expect(t.drawInteger(min: 0, max: 9), 4);
      expect(t.drawInteger(min: 5, max: 10), 5);
      expect(t.drawInteger(min: -10, max: -5), -5);
      expect(t.drawInteger(), 0);
      expect(t.drawBoolean(), isFalse);
      expect(t.drawBoolean(p: 1), isTrue);
      expect(t.drawFloat(min: -3.5, max: -1.25), -2.0);
      expect(t.drawFloat(min: 0.25, max: 0.75), 0.25);
      expect(t.draw(const Lists(Ints(), minLength: 2)), [0, 0]);
      // Everything after the prefix is at its simplest, except the forced
      // "continue?" booleans of the list's two required elements.
      expect(t.choices.skip(1).every((c) => c.forced || c.isSimplest), isTrue);
      expect(t.choices.where((c) => c.forced), hasLength(2));
    });

    test('an empty prefix gives the simplest case', () {
      final t = ConcreteTestCase.replay(const []);
      expect(mixedDraws(t).toString(),
          [0, <int>[], (0, <int>[]), false, 0.0, 0.0, 0].toString());
    });

    test('a prefix, then a PRNG, uses each in turn', () {
      final t = ConcreteTestCase(
          prefix: const [IntegerChoice(7)], prng: Prng(1), edgeBias: 0);
      expect(t.drawInteger(min: 0, max: 9), 7);
      final rest = [for (var i = 0; i < 50; i++) t.drawInteger(min: 0, max: 9)];
      expect(rest.toSet().length, greaterThan(1));
    });
  });

  group('overrun', () {
    test('8,192 choices are fine, and one more stops the case', () {
      final t = ConcreteTestCase.replay(const []);
      for (var i = 0; i < maxChoices; i++) {
        t.drawBoolean();
      }
      expect(maxChoices, 8192);
      expect(t.status, CaseStatus.valid);
      expect(() => t.drawBoolean(), stopsWith(CaseStatus.overrun));
      expect(t.status, CaseStatus.overrun);
      expect(t.choices, hasLength(maxChoices));
      // Every later choice stops it again, even if the body swallowed the
      // first signal.
      expect(() => t.drawInteger(), stopsWith(CaseStatus.overrun));
      expect(() => t.draw(const Ints()), stopsWith(CaseStatus.overrun));
      // A rejection doesn't change an overrun.
      expect(() => t.assume(false), stopsWith(CaseStatus.overrun));
      t.markInteresting();
      expect(t.status, CaseStatus.overrun);
    });

    test('a generator that never stops overruns', () {
      final t = ConcreteTestCase.generate(Prng(1), edgeBias: lateEdgeBias);
      expect(() => t.draw(const Lists(Ints(), minLength: 1 << 20)),
          stopsWith(CaseStatus.overrun));
      expect(t.status, CaseStatus.overrun);
      t.finish();
      expect(t.spans.every((s) => s.isClosed), isTrue);
    });
  });

  group('forced choices', () {
    test('are recorded as forced', () {
      final t = ConcreteTestCase.generate(Prng(9), edgeBias: earlyEdgeBias);
      expect(t.drawBoolean(forced: true), isTrue);
      expect(t.drawBoolean(p: 1, forced: false), isFalse);
      t.drawBoolean();
      expect(t.choices.map((c) => c.forced), [true, true, false]);
      expect(t.choices.first, const BooleanChoice(true, forced: true));
    });

    test('use up their place in the prefix, keeping the rest aligned', () {
      final t = ConcreteTestCase.replay(
          const [BooleanChoice(false), IntegerChoice(7)]);
      expect(t.drawBoolean(forced: true), isTrue);
      expect(t.drawInteger(min: 0, max: 9), 7);
      expect(t.choices, const [
        BooleanChoice(true, forced: true),
        IntegerChoice(7, min: 0, max: 9),
      ]);
    });

    test('make a list respect its length bounds', () {
      final t = ConcreteTestCase.replay(const [
        BooleanChoice(false),
        IntegerChoice(1),
        BooleanChoice(true),
        IntegerChoice(2),
        BooleanChoice(true),
        IntegerChoice(3),
        BooleanChoice(true),
      ]);
      expect(t.draw(const Lists(Ints(), minLength: 1, maxLength: 2)), [1, 2]);
      expect(t.choices.whereType<BooleanChoice>().map((c) => c.forced),
          [true, false, true]);
    });
  });

  group('spans', () {
    test('form a tree for nested draws', () {
      final t = ConcreteTestCase.replay(const [
        IntegerChoice(3),
        BooleanChoice(true),
        IntegerChoice(4),
        BooleanChoice(true),
        IntegerChoice(5),
        BooleanChoice(false),
      ]);
      expect(t.draw(const Ints(min: 0, max: 9), label: 'x'), 3);
      expect(t.draw(const Lists(Ints(min: 0, max: 9))), [4, 5]);
      expect(
          t.draw(const Pairs(Ints(min: 1, max: 9), Ints(min: -5, max: -2)),
              label: 'pair'),
          (1, -2));
      t.finish();

      expect([
        for (final s in t.spans) (s.label, s.start, s.end, s.depth)
      ], [
        ('x', 0, 1, 0),
        ('draw 2', 1, 6, 0),
        ('draw', 2, 3, 1),
        ('draw', 4, 5, 1),
        ('pair', 6, 8, 0),
        ('first', 6, 7, 1),
        ('draw', 7, 8, 1),
      ]);
      expect(t.rootSpans.map((s) => s.label), ['x', 'draw 2', 'pair']);
      final list = t.spans[1];
      expect(list.children, [t.spans[2], t.spans[3]]);
      expect(list.children.every((s) => identical(s.parent, list)), isTrue);
      expect(t.spans[0].parent, isNull);
      expect(t.spans.map((s) => s.index), List.generate(7, (i) => i));
      expect(t.spans[2].length, 1);
    });

    test('startSpan and stopSpan mark structure such as stateful steps', () {
      final t = ConcreteTestCase.replay(const []);
      for (var i = 0; i < 2; i++) {
        t
          ..startSpan('step')
          ..drawBoolean()
          ..drawInteger(min: 0, max: 3)
          ..stopSpan();
      }
      t.finish();
      expect([for (final s in t.rootSpans) (s.label, s.start, s.end)],
          [('step', 0, 2), ('step', 2, 4)]);
      expect(() => t.stopSpan(), throwsStateError);
    });

    test('are closed when a generator throws', () {
      final t = ConcreteTestCase.replay(const []);
      expect(() => t.draw(const Throws(), label: 'bad'), throwsStateError);
      expect(t.spans.map((s) => (s.label, s.start, s.end)),
          [('bad', 0, 2), ('inner', 1, 2)]);
      // The next draw is top-level again.
      t.draw(const Ints());
      expect(t.spans.last.depth, 0);
    });

    test('still open read their end as a StateError', () {
      final t = ConcreteTestCase.replay(const [])..startSpan('open');
      expect(t.spans.single.isClosed, isFalse);
      expect(() => t.spans.single.end, throwsStateError);
      t.finish();
      expect(t.spans.single.end, 0);
    });
  });

  group('draw', () {
    test('records top-level and labelled values for the report', () {
      final t = ConcreteTestCase.replay(const [
        IntegerChoice(3),
        BooleanChoice(true),
        IntegerChoice(4),
        BooleanChoice(false),
      ]);
      t
        ..draw(const Ints(min: 0, max: 9), label: 'x')
        ..draw(const Lists(Ints(min: 0, max: 9)))
        ..draw(const Pairs(Ints(min: 1, max: 9), Ints()), label: 'pair')
        ..draw(const Ints());
      expect(t.drawn.map((d) => (d.label, '${d.value}', d.depth)), [
        ('x', '3', 0),
        ('draw 2', '[4]', 0),
        ('first', '1', 1),
        ('pair', '(1, 0)', 0),
        ('draw 4', '0', 0),
      ]);
      expect(t.drawn.first.span, t.spans.first);
    });

    test('after the case ends throws a StateError that says to await', () {
      final t = ConcreteTestCase.replay(const [])..finish();
      expect(
          () => t.draw(const Ints()),
          throwsA(isA<StateError>().having((e) => e.message, 'message',
              contains('Await everything inside the property body'))));
      expect(() => t.drawInteger(), throwsStateError);
      expect(() => t.startSpan('late'), throwsStateError);
    });
  });

  group('status', () {
    test('a case starts valid, and a failure makes it interesting', () {
      final t = ConcreteTestCase.replay(const []);
      expect(t.status, CaseStatus.valid);
      t.markInteresting();
      expect(t.status, CaseStatus.interesting);
    });

    test('assume(false) rejects the case with a StopCase', () {
      final t = ConcreteTestCase.replay(const [])..assume(true);
      expect(t.status, CaseStatus.valid);
      expect(() => t.assume(false), stopsWith(CaseStatus.invalid));
      expect(t.status, CaseStatus.invalid);
      expect(() => t.drawBoolean(), stopsWith(CaseStatus.invalid));
      t.markInteresting();
      expect(t.status, CaseStatus.invalid);
    });

    test('StopCase is neither an Exception nor an Error', () {
      const signal = StopCase(CaseStatus.invalid);
      expect(signal, isNot(isA<Exception>()));
      expect(signal, isNot(isA<Error>()));
    });
  });

  test('note, collect, classify and cover keep their data', () {
    final t = ConcreteTestCase.replay(const [])
      ..note('first')
      ..note('second')
      ..collect(3, label: 'length')
      ..collect('a')
      ..classify(false, 'empty')
      ..classify(true, 'empty')
      ..classify(false, 'long')
      ..cover(10, false, 'long lists')
      ..cover(10, true, 'long lists');
    expect(t.notes, ['first', 'second']);
    expect(t.collected,
        [(label: 'length', value: 3), (label: 'collect', value: 'a')]);
    expect(t.classified, {'empty': true, 'long': false});
    expect(t.covered, {'long lists': (percent: 10.0, hit: true)});
  });

  group('misuse', () {
    test('of only works on a test case sheriff made', () {
      expect(() => ConcreteTestCase.of(FakeTestCase()), throwsArgumentError);
      final t = ConcreteTestCase.replay(const []);
      expect(ConcreteTestCase.of(t), same(t));
    });

    test('bad constraints throw ArgumentError', () {
      final t = ConcreteTestCase.replay(const []);
      expect(() => t.drawInteger(min: 5, max: 1), throwsArgumentError);
      expect(() => t.drawBoolean(p: 1.5), throwsArgumentError);
      expect(() => t.drawBoolean(p: double.nan), throwsArgumentError);
      expect(() => t.drawFloat(min: double.nan), throwsArgumentError);
      expect(() => t.drawFloat(min: 2.0, max: 1.0), throwsArgumentError);
      expect(() => t.drawFloat(min: double.infinity), throwsArgumentError);
      expect(() => ConcreteTestCase(edgeBias: 2), throwsArgumentError);
      expect(t.choices, isEmpty);
    });
  });

  group('determinism', () {
    test('the same seed gives the same choices', () {
      for (final seed in [0, 1, 42, 0xDEADBEEF]) {
        final a = ConcreteTestCase.generate(Prng(seed), edgeBias: 0.5);
        final b = ConcreteTestCase.generate(Prng(seed), edgeBias: 0.5);
        mixedDraws(a);
        mixedDraws(b);
        expect(a.choices, b.choices);
      }
      final c = ConcreteTestCase.generate(Prng(2), edgeBias: 0.5);
      final d = ConcreteTestCase.generate(Prng(3), edgeBias: 0.5);
      for (var i = 0; i < 20; i++) {
        c.drawInteger();
        d.drawInteger();
      }
      expect(c.choices, isNot(d.choices));
    });

    test('a seed gives the same choices on the VM, JS and wasm', () {
      // Every range here holds at most 2^53 values, so all three platforms
      // take the same path (see random_values.dart).
      final t = ConcreteTestCase.generate(Prng(0xDEADBEEF), edgeBias: 0.5);
      for (var i = 0; i < 6; i++) {
        t
          ..drawInteger(min: 0, max: 9)
          ..drawInteger(min: -1000, max: 1000)
          ..drawInteger(min: 1, max: 1099511627776)
          ..drawInteger(min: -4503599627370496, max: 4503599627370495)
          ..drawBoolean(p: 0.3)
          ..drawBoolean(forced: i.isEven ? true : null)
          ..drawFloat(min: -10.0, max: 10.0)
          ..drawFloat(min: 0.0)
          ..drawFloat(allowNaN: true, allowInfinity: true);
      }
      final expected = [
        for (var i = 0; i < t.choices.length; i++)
          t.choices[i].withValue(goldenDeadbeef[i]),
      ];
      expect(t.choices, expected);
    });
  });
}

/// The values of the cross-platform script above for seed 0xDEADBEEF, nine
/// per row. Recorded from the VM; JS and wasm must match.
const List<Object> goldenDeadbeef = [
  4, 256, 2147483647, 255, false, true, -1.7687049934732553, 1.0, 5e-324, //
  3, -22, 762786560, -255, true, true, -0.0, 3.958576277204545e-196, 1.0,
  1, -1000, 1099511627776, 4503599627370494, false, true, -0.0,
  4077139338.9762783, double.infinity, //
  5, -171, 141243499346, 4294967295, true, true, 5e-324, 85.27034509003829,
  -1.7976931348623157e+308, //
  0, 385, 65536, 3154709402222882, false, true, 8.664539401793082,
  8028072819170988.0, -9762.671593926163, //
  0, -686, 13096, -521259129, false, true, -8.53190465411852, 5e-324, -1.0,
];
