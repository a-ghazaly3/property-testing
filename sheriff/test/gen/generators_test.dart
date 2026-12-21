import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/core/case.dart';
import 'package:sheriff/src/core/choice.dart';
import 'package:sheriff/src/gen/distinct.dart';
import 'package:sheriff/src/gen/text.dart';
import 'package:sheriff/src/random/prng.dart';
import 'package:test/test.dart';

/// The en dash used in bounds text, as in `integers 1–5`.
const dash = '–';

enum Promo { none, percent, amount }

void main() {
  group('bounds text', () {
    test('numbers, collections and text', () {
      expect(integers().bounds, 'integers');
      expect(integers(min: 1).bounds, 'integers from 1');
      expect(integers(max: 5).bounds, 'integers up to 5');
      expect(integers(min: 1, max: 5).bounds, 'integers 1${dash}5');
      expect(booleans().bounds, 'booleans');
      expect(doubles().bounds, 'doubles');
      expect(doubles(min: 0, max: 1).bounds, 'doubles 0.0${dash}1.0');
      expect(doubles(min: 0).bounds, 'doubles from 0.0');
      expect(lists(booleans()).bounds, 'lists');
      expect(lists(booleans(), maxLength: 3).bounds, 'lists up to 3');
      expect(
        lists(booleans(), minLength: 2, maxLength: 4).bounds,
        'lists 2${dash}4',
      );
      expect(lists(booleans(), minLength: 2).bounds, 'lists of at least 2');
      expect(
        lists(booleans(), minLength: 2, maxLength: 2).bounds,
        'lists of length 2',
      );
      expect(sets(booleans(), maxLength: 3).bounds, 'sets up to 3');
      expect(
        maps(booleans(), integers(min: 0), maxLength: 4).bounds,
        'maps up to 4',
      );
      expect(strings().bounds, 'strings');
      expect(strings(maxLength: 4).bounds, 'strings up to 4');
      expect(
        strings(alphabet: 'ABC', maxLength: 4).bounds,
        'strings "ABC" up to 4',
      );
      expect(strings(alphabet: 'ABC').bounds, 'strings "ABC"');
      expect(characters().bounds, 'characters');
      expect(characters(alphabet: 'ABC').bounds, 'characters "ABC"');
    });

    test('selection, tuples and combinators', () {
      expect(just(5).bounds, 'just 5');
      expect(sampled([0, 1, 5, 99]).bounds, 'one of {0, 1, 5, 99}');
      expect(enums(Promo.values).bounds, 'every Promo');
      expect(
        oneOf([integers(min: 0, max: 1), booleans()]).bounds,
        'one of (integers 0${dash}1, booleans)',
      );
      expect(
        nullable(integers(min: 0, max: 1)).bounds,
        'null or integers 0${dash}1',
      );
      expect(
        tuples2(booleans(), integers(min: 1, max: 5)).bounds,
        '(booleans, integers 1${dash}5)',
      );
      expect(
        recursive<int>(just(0), (inner) => inner, maxDepth: 3).bounds,
        'recursive up to depth 3',
      );
      expect(deferred(() => just(1)).bounds, 'deferred');
      expect(composite<int>((t) => 1).bounds, 'composite');
      expect(
        integers(min: 0, max: 9).map((n) => n * 2).bounds,
        'integers 0${dash}9',
      );
      expect(
        integers(min: 0, max: 9).where((n) => n.isEven).bounds,
        'integers 0${dash}9',
      );
      expect(just(1).flatMap((n) => just(n + 1)).bounds, 'flatMap(just 1)');
    });
  });

  group('simplest value', () {
    test('each generator shrinks to the value the spec names', () {
      expect(simplest(integers()), 0);
      expect(simplest(integers(min: 5, max: 9)), 5);
      expect(simplest(integers(min: -8, max: -3)), -3);
      expect(simplest(booleans()), isFalse);
      expect(simplest(doubles()), 0.0);
      expect(simplest(doubles(min: 1.5, max: 4)), 2.0);
      expect(simplest(lists(integers(min: 1, max: 3), maxLength: 3)), isEmpty);
      expect(
        simplest(lists(integers(min: 1, max: 3), minLength: 2, maxLength: 3)),
        [1, 1],
      );
      expect(simplest(strings(alphabet: 'ABC', maxLength: 3)), isEmpty);
      expect(
        simplest(strings(alphabet: 'ABC', minLength: 2, maxLength: 2)),
        'AA',
      );
      expect(simplest(characters()), 'a');
      expect(simplest(characters(alphabet: 'ABC')), 'A');
      expect(simplest(just(4)), 4);
      expect(simplest(sampled([7, 8, 9])), 7);
      expect(simplest(enums(Promo.values)), Promo.none);
      expect(simplest(oneOf([just(3), just(4)])), 3);
      expect(simplest(nullable(just(1))), isNull);
      expect(simplest(tuples2(just(1), booleans())), (1, false));
      expect(
        simplest(recursive<int>(just(5), (inner) => inner, maxDepth: 3)),
        5,
      );
      expect(
        simplest(
          composite(
            (t) => (
              t.draw(integers(min: 2, max: 4), label: 'n'),
              t.draw(booleans(), label: 'b'),
            ),
          ),
        ),
        (2, false),
      );
      expect(simplest(sets(just(1), maxLength: 2)), isEmpty);
      expect(simplest(maps(just('a'), just(1), minLength: 1, maxLength: 1)), {
        'a': 1,
      });
    });
  });

  group('bounds are respected', () {
    test('integers, lists and strings stay inside their bounds', () {
      for (var seed = 0; seed < 40; seed++) {
        final t = ConcreteTestCase.generate(
          Prng(seed),
          edgeBias: seed.isEven ? 0 : 0.5,
          collectionMean: 20,
        );
        final n = t.draw(integers(min: -3, max: 4));
        final xs = t.draw(
          lists(integers(min: 1, max: 2), minLength: 1, maxLength: 4),
        );
        final code = t.draw(strings(alphabet: 'AB', maxLength: 5));
        t.finish();
        expect(n, inInclusiveRange(-3, 4));
        expect(xs.length, inInclusiveRange(1, 4));
        expect(xs, everyElement(inInclusiveRange(1, 2)));
        expect(code.runes.length, inInclusiveRange(0, 5));
        expect(code.runes, everyElement(anyOf(0x41, 0x42)));
      }
    });

    test('bounded doubles stay inside the range and off NaN', () {
      for (var seed = 0; seed < 30; seed++) {
        final t = ConcreteTestCase.generate(Prng(seed), edgeBias: 1);
        final x = t.draw(doubles(min: 0, max: 1));
        t.finish();
        expect(x, inInclusiveRange(0, 1));
        expect(x.isNaN, isFalse);
      }
    });

    test('unbounded doubles can draw NaN and an infinity', () {
      final seen = <double>[];
      for (var seed = 0; seed < 40; seed++) {
        final t = ConcreteTestCase.generate(Prng(seed), edgeBias: 1);
        seen.add(t.draw(doubles()));
        t.finish();
      }
      expect(seen.any((x) => x.isNaN), isTrue);
      expect(seen.any((x) => x.isInfinite), isTrue);
    });
  });

  group('replay', () {
    test('a generated value replays from its choices', () {
      final generators = <Generator<Object?>>[
        integers(min: -5, max: 5),
        booleans(),
        doubles(min: -2, max: 2),
        lists(integers(min: 0, max: 3), maxLength: 4),
        sets(integers(min: 0, max: 6), maxLength: 3),
        maps(integers(min: 0, max: 4), booleans(), maxLength: 3),
        strings(alphabet: 'abc', maxLength: 5),
        characters(alphabet: 'abc'),
        sampled([0, 1, 5, 99]),
        sampled([0, 1], weights: [1, 3]),
        enums(Promo.values),
        oneOf([integers(min: 0, max: 3), just(-1)]),
        nullable(integers(min: 0, max: 3)),
        tuples2(integers(min: 0, max: 3), booleans()),
        just('same'),
        integers(min: 0, max: 8).map((n) => n * 2),
        integers(min: 0, max: 8).where((n) => n.isEven),
        composite((t) => t.draw(integers(min: 0, max: 4), label: 'n')),
      ];
      for (final generator in generators) {
        expectReplays(generator);
      }
    });
  });

  group('collection sizing', () {
    test('mean length 2 stays near 2, and 20 draws longer lists', () {
      expect(averageLength(2), inInclusiveRange(1.0, 3.2));
      expect(averageLength(20), greaterThan(12));
    });

    test('an unbounded list records its label for the exhaust phase', () {
      final t = ConcreteTestCase.replay(const []);
      t.draw(lists(integers(min: 0, max: 1)), label: 'xs');
      t.finish();
      expect(
        t.unboundedDraws,
        contains((label: 'xs', hint: 'give `maxLength`')),
      );
    });

    test('a bounded list of unbounded integers records the element', () {
      // minLength forces one element. With only maxLength, the simplest
      // continue choice is false, so the list is empty and draws nothing.
      final t = ConcreteTestCase.replay(const []);
      t.draw(lists(integers(), minLength: 1, maxLength: 1), label: 'xs');
      t.finish();
      expect(
        t.unboundedDraws.map((draw) => draw.hint),
        contains('give `min` and `max`'),
      );
      expect(
        t.unboundedDraws.map((draw) => draw.hint),
        isNot(contains('give `maxLength`')),
      );
    });
  });

  group('weights and filters', () {
    test('a zero weight is never drawn, and the first value is simplest', () {
      final generator = sampled([0, 1], weights: [0, 1]);
      expect(simplest(generator), 0);
      for (var seed = 0; seed < 20; seed++) {
        final t = ConcreteTestCase.generate(Prng(seed), edgeBias: 0.5);
        expect(t.draw(generator), 1);
        t.finish();
      }
    });

    test('where keeps values that pass, and rejects after 3 misses', () {
      final odd = integers(min: 0, max: 9).where((n) => n.isOdd);
      var found = false;
      for (var seed = 0; seed < 30 && !found; seed++) {
        final t = ConcreteTestCase.generate(Prng(seed), edgeBias: 0);
        try {
          final n = t.draw(odd);
          t.finish();
          expect(n.isOdd, isTrue);
          final replay = ConcreteTestCase.replay(t.choices);
          expect(replay.draw(odd), n);
          replay.finish();
          found = true;
        } on StopCase {
          continue;
        }
      }
      expect(found, isTrue);

      final rejected = ConcreteTestCase.replay(const []);
      expect(
        () => rejected.draw(integers(min: 0, max: 5).where((n) => false)),
        throwsA(isA<StopCase>()),
      );
      expect(rejected.status, CaseStatus.invalid);
    });

    test('a set that cannot grow rejects the case', () {
      final t = ConcreteTestCase.generate(Prng(0), edgeBias: 0);
      expect(
        () => t.draw(sets(just(1), minLength: 2, maxLength: 2)),
        throwsA(isA<StopCase>()),
      );
      expect(t.status, CaseStatus.invalid);
    });
  });

  group('default alphabet', () {
    test('starts with a and ends with the surrogate-pair emoji', () {
      expect(defaultAlphabet.first, 'a');
      expect(
        defaultAlphabet,
        containsAll([' ', 'b', 'A', '0', '\u0000', '\t', 'é']),
      );
      final emoji = defaultAlphabet.last;
      expect(emoji.runes.single, 0x1F600);
      expect(emoji.length, 2);
      expect(defaultAlphabet, hasLength(99));
    });
  });

  test('finite generators count their distinct values', () {
    expect(distinctValuesOf(integers(min: -2, max: 2)), 5);
    expect(distinctValuesOf(integers(min: 0)), isNull);
    // The whole int range wraps when counted on the VM, and must not read
    // as 0.
    expect(
      distinctValuesOf(integers(min: minDrawableInt, max: maxDrawableInt)),
      isNull,
    );
    expect(distinctValuesOf(integers(min: 0, max: manyValues)), isNull);
    expect(distinctValuesOf(booleans()), 2);
    expect(distinctValuesOf(just(1)), 1);
    expect(distinctValuesOf(sampled([1, 1, 2])), 2);
    expect(distinctValuesOf(enums(Promo.values)), 3);
    expect(distinctValuesOf(characters(alphabet: 'aab')), 2);
    expect(distinctValuesOf(oneOf([just(1), booleans().map((b) => 2)])), 3);
    expect(distinctValuesOf(nullable(booleans())), 3);
    expect(distinctValuesOf(booleans().where((b) => b)), 2);
    expect(distinctValuesOf(oneOf([just(1), integers()])), isNull);
    expect(distinctValuesOf(strings(maxLength: 1)), isNull);
  });

  group('misuse', () {
    test('bad bounds name the corrected call', () {
      expect(
        () => integers(min: 10, max: 1),
        throwsA(badCall('integers(min: 1, max: 10)')),
      );
      expect(
        () => lists(booleans(), minLength: -1),
        throwsA(badCall('lists(of, minLength: 0)')),
      );
      expect(
        () => lists(booleans(), minLength: 4, maxLength: 1),
        throwsA(badCall('lists(of, minLength: 1, maxLength: 4)')),
      );
      expect(
        () => doubles(min: 2, max: 0),
        throwsA(badCall('doubles(min: 0.0, max: 2.0)')),
      );
      expect(() => sampled(<int>[]), throwsA(badCall('sampled([0, 1])')));
      expect(
        () => sampled([1, 2], weights: [1]),
        throwsA(badCall('sampled(..., weights: [1, 1])')),
      );
      expect(
        () => oneOf(<Generator<int>>[]),
        throwsA(badCall('oneOf([integers(min: 0, max: 1)])')),
      );
      expect(
        () => strings(alphabet: ''),
        throwsA(badCall("strings(alphabet: 'abc')")),
      );
      expect(
        () => recursive<int>(just(0), (inner) => inner, maxDepth: -1),
        throwsA(badCall('recursive(base, extend, maxDepth: 0)')),
      );
      expect(
        () =>
            ConcreteTestCase.generate(Prng(0), edgeBias: 0, collectionMean: -1),
        throwsArgumentError,
      );
    });
  });

  test('flatMap draws the second generator from the first value', () {
    final pairs = integers(
      min: 1,
      max: 1,
    ).flatMap((n) => tuples2(just(n), integers(min: 0, max: n)));
    expect(simplest(pairs), (1, 0));
    expectReplays(pairs);
  });
}

T simplest<T>(Generator<T> generator) {
  final t = ConcreteTestCase.replay(const []);
  final value = t.draw(generator);
  t.finish();
  return value;
}

void expectReplays(Generator<Object?> generator) {
  Object? value;
  List<Choice<Object>>? choices;
  for (var seed = 0; seed < 15; seed++) {
    final t = ConcreteTestCase.generate(
      Prng(seed),
      edgeBias: 0.2,
      collectionMean: 2,
    );
    try {
      value = t.draw(generator, label: 'v');
      t.finish();
      choices = t.choices.toList();
      break;
    } on StopCase {
      continue;
    }
  }
  expect(choices, isNotNull, reason: '${generator.bounds} never drew a value');
  final replay = ConcreteTestCase.replay(choices!);
  expect(replay.draw(generator, label: 'v'), value);
  replay.finish();
  expect(replay.choices, choices);
}

double averageLength(double mean) {
  var total = 0;
  const samples = 400;
  for (var seed = 0; seed < samples; seed++) {
    final t = ConcreteTestCase.generate(
      Prng(seed),
      edgeBias: 0,
      collectionMean: mean,
    );
    total += t.draw(lists(just(0), maxLength: 1000)).length;
    t.finish();
  }
  return total / samples;
}

Matcher badCall(String fix) => isA<ArgumentError>().having(
      (error) => error.message,
      'message',
      contains('    $fix'),
    );
