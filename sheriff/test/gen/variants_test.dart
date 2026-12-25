// The ready-made variants added in 0.2 (P2, spec §2.4): unique lists and
// named alphabets.
import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/core/case.dart';
import 'package:sheriff/src/core/choice.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/random/prng.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:test/test.dart';

void main() {
  group('unique lists', () {
    test('never hold two equal elements, and keep draw order', () {
      final g = lists(integers(min: 0, max: 20), maxLength: 8, unique: true);
      for (var seed = 0; seed < 200; seed++) {
        final xs = draw(g, seed);
        if (xs == null) continue;
        expect(xs.toSet(), hasLength(xs.length), reason: '$xs');
        expect(xs.length, lessThanOrEqualTo(8));
      }
    });

    test('uniqueBy compares keys, and needs no unique: true', () {
      final g = lists(integers(min: -9, max: 9), maxLength: 6, uniqueBy: _abs);
      var sawNegative = false;
      for (var seed = 0; seed < 200; seed++) {
        final xs = draw(g, seed);
        if (xs == null) continue;
        expect(xs.map(_abs).toSet(), hasLength(xs.length), reason: '$xs');
        sawNegative |= xs.any((x) => x < 0);
      }
      expect(sawNegative, isTrue);
    });

    test('bounds text says unique', () {
      expect(lists(integers(), maxLength: 3, unique: true).bounds,
          'unique lists up to 3');
      expect(lists(integers(), uniqueBy: (x) => x).bounds, 'unique lists');
    });

    test('the simplest unique list is empty, and replays', () {
      expect(simplest(lists(integers(), unique: true)), isEmpty);
      for (var seed = 0; seed < 10; seed++) {
        final g = lists(integers(min: 0, max: 50), maxLength: 5, unique: true);
        final t = ConcreteTestCase.generate(Prng(seed),
            edgeBias: 0.2, collectionMean: 3);
        final xs = t.draw(g);
        t.finish();
        final List<Choice<Object>> choices = t.choices.toList();
        final replay = ConcreteTestCase.replay(choices);
        expect(replay.draw(g), xs);
        replay.finish();
      }
    });

    test('a unique list that cannot grow rejects the case', () {
      final t = ConcreteTestCase.generate(Prng(0), edgeBias: 0);
      expect(
        () => t.draw(lists(just(1), minLength: 2, maxLength: 2, unique: true)),
        throwsA(isA<StopCase>()),
      );
      expect(t.status, CaseStatus.invalid);
    });

    test('too many repeats fail the health check with the bounded call',
        () async {
      try {
        await runProperty(
          description: 'xs',
          declarer: 'property',
          settings: const Settings(seed: 1, runs: 50),
          overrides: const SheriffOverrides(),
          body: (t) => t.draw(
              lists(integers(min: 0, max: 2), minLength: 5, unique: true),
              label: 'xs'),
        );
        fail('did not fail');
      } on HealthCheckFailure catch (failure) {
        expect(failure.message,
            contains('lists(of, unique: true, minLength: 3, maxLength: 3)'));
      }
    });

    test('a failure shrinks to the smallest unique list', () async {
      final failure = await fails('xs', (t) {
        final xs = t.draw(
            lists(integers(min: 0, max: 100), maxLength: 10, unique: true),
            label: 'xs');
        if (xs.length >= 3) throw StateError('three');
      }, runs: 200);
      expect(failure.message, contains('xs = [0, 1, 2]'));
    });
  });

  group('Alphabet', () {
    test('holds the characters its name says, without repeats', () {
      String range(int from, int to) =>
          String.fromCharCodes([for (var c = from; c <= to; c++) c]);
      expect(Alphabet.lowercase, range(0x61, 0x7A));
      expect(Alphabet.uppercase, range(0x41, 0x5A));
      expect(Alphabet.letters, '${range(0x61, 0x7A)}${range(0x41, 0x5A)}');
      expect(Alphabet.digits, range(0x30, 0x39));
      expect(Alphabet.alphanumeric, Alphabet.letters + Alphabet.digits);
      expect(Alphabet.hexDigits, '0123456789abcdefABCDEF');
      expect(Alphabet.octalDigits, '01234567');
      expect(Alphabet.binaryDigits, '01');
      expect(Alphabet.whitespace, ' \t');
      expect(Alphabet.newlines, '\n\r');
      expect(Alphabet.printableAscii, range(0x20, 0x7E));
      expect(Alphabet.ascii, range(0x00, 0x7F));
      // Symbols: printable ASCII minus letters, digits and the space.
      final symbols = range(0x21, 0x7E)
          .split('')
          .where((c) => !Alphabet.alphanumeric.contains(c))
          .join();
      expect(Alphabet.symbols.split('')..sort(), symbols.split('')..sort());
      for (final alphabet in [
        Alphabet.letters,
        Alphabet.alphanumeric,
        Alphabet.hexDigits,
        Alphabet.symbols,
        Alphabet.ascii,
      ]) {
        expect(alphabet.split('').toSet(), hasLength(alphabet.length));
      }
    });

    test('strings from an alphabet stay inside it and shrink to its first', () {
      final g = strings(alphabet: Alphabet.uppercase + Alphabet.digits);
      for (var seed = 0; seed < 50; seed++) {
        final s = draw(g, seed);
        if (s == null) continue;
        expect(
            s.split('').every((c) =>
                Alphabet.uppercase.contains(c) || Alphabet.digits.contains(c)),
            isTrue,
            reason: s);
      }
      expect(simplest(characters(alphabet: Alphabet.digits)), '0');
      expect(simplest(characters(alphabet: Alphabet.letters)), 'a');
      expect(simplest(characters(alphabet: Alphabet.ascii)), '\u0000');
    });
  });
}

int _abs(int x) => x.abs();

/// Draws from [generator] with [seed], or `null` when the case is rejected.
T? draw<T>(Generator<T> generator, int seed) {
  final t = ConcreteTestCase.generate(
    Prng(seed),
    edgeBias: 0.2,
    collectionMean: 3,
  );
  try {
    final value = t.draw(generator);
    t.finish();
    return value;
  } on StopCase {
    return null;
  }
}

T simplest<T>(Generator<T> generator) {
  final t = ConcreteTestCase.replay(const []);
  final value = t.draw(generator);
  t.finish();
  return value;
}

Future<PropertyFailure> fails(
  String description,
  void Function(TestCase t) body, {
  required int runs,
  int seed = 1,
}) async {
  try {
    await runProperty(
      description: description,
      declarer: 'property',
      settings: Settings(seed: seed, runs: runs, maxShrinks: 2000),
      overrides: const SheriffOverrides(),
      body: body,
    );
  } on PropertyFailure catch (failure) {
    return failure;
  }
  fail('$description did not fail');
}
