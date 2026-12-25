// The generators added in 0.2 (P1, spec §2.4): bigInts, durations,
// dateTimes, bytes, runes, uris, and strings and characters with
// `unicode: true`.
import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/core/case.dart';
import 'package:sheriff/src/core/choice.dart';
import 'package:sheriff/src/gen/distinct.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/random/prng.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:test/test.dart';

/// The en dash used in bounds text, as in `integers 1–5`.
const dash = '–';

final big = BigInt.two.pow(100);

void main() {
  group('bounds text', () {
    test('reads like the other generators', () {
      expect(bigInts().bounds, 'bigInts');
      expect(bigInts(min: BigInt.one).bounds, 'bigInts from 1');
      expect(bigInts(max: BigInt.from(9)).bounds, 'bigInts up to 9');
      expect(
        bigInts(min: BigInt.zero, max: BigInt.from(255)).bounds,
        'bigInts 0${dash}255',
      );
      expect(durations().bounds, 'durations');
      expect(
        durations(min: Duration.zero).bounds,
        'durations from 0:00:00.000000',
      );
      expect(
        durations(min: Duration.zero, max: const Duration(hours: 1)).bounds,
        'durations 0:00:00.000000${dash}1:00:00.000000',
      );
      expect(dateTimes().bounds, 'dateTimes');
      expect(
        dateTimes(min: DateTime.utc(2024), max: DateTime.utc(2025)).bounds,
        'dateTimes 2024-01-01T00:00:00.000Z${dash}2025-01-01T00:00:00.000Z',
      );
      expect(bytes().bounds, 'bytes');
      expect(bytes(maxLength: 16).bounds, 'bytes up to 16');
      expect(runes().bounds, 'runes');
      expect(runes(min: 0x41, max: 0x5A).bounds, 'runes U+0041${dash}U+005A');
      expect(uris().bounds, 'uris http, https');
      expect(strings(unicode: true).bounds, 'strings unicode');
      expect(strings(unicode: true, maxLength: 4).bounds,
          'strings unicode up to 4');
      expect(characters(unicode: true).bounds, 'characters unicode');
    });
  });

  group('simplest value', () {
    test('each generator shrinks to the value the spec names', () {
      expect(simplest(bigInts()), BigInt.zero);
      expect(simplest(bigInts(min: BigInt.from(5), max: big)), BigInt.from(5));
      expect(
        simplest(bigInts(min: -big, max: BigInt.from(-3))),
        BigInt.from(-3),
      );
      expect(simplest(durations()), Duration.zero);
      expect(
        simplest(durations(min: const Duration(seconds: 1))),
        const Duration(seconds: 1),
      );
      expect(simplest(dateTimes()), DateTime.utc(2000));
      expect(
        simplest(
            dateTimes(min: DateTime.utc(2024, 3, 5), max: DateTime.utc(2030))),
        DateTime.utc(2024, 3, 5),
      );
      expect(
        simplest(
            dateTimes(min: DateTime.utc(1990), max: DateTime.utc(1995, 6))),
        DateTime.utc(1995),
      );
      expect(simplest(bytes()), isEmpty);
      expect(simplest(bytes(minLength: 2, maxLength: 2)), [0, 0]);
      expect(simplest(runes()), 0);
      expect(simplest(runes(min: 0x41, max: 0x5A)), 0x41);
      expect(simplest(runes(min: 0xD800, max: 0xE005)), 0xE000);
      expect(
          simplest(strings(unicode: true, minLength: 2, maxLength: 2)), 'aa');
      expect(simplest(characters(unicode: true)), 'a');
      expect(simplest(uris()), Uri.parse('http://a'));
      expect(simplest(uris(schemes: ['ftp', 'https'])), Uri.parse('ftp://a'));
    });
  });

  group('bounds are respected', () {
    test('bigInts stay inside bounds of any size', () {
      final ranges = <(BigInt?, BigInt?)>[
        (null, null),
        (BigInt.zero, null),
        (null, BigInt.zero),
        (-big, big),
        (BigInt.from(-5), BigInt.from(5)),
        (big, big + BigInt.from(3)),
        (BigInt.two.pow(64), BigInt.two.pow(64)),
        (-big - BigInt.one, -big + BigInt.from(1000)),
        (BigInt.zero, BigInt.two.pow(32)),
      ];
      final limit = BigInt.two.pow(256);
      for (final (low, high) in ranges) {
        for (var seed = 0; seed < 60; seed++) {
          final x = draw(bigInts(min: low, max: high), seed);
          if (low != null) expect(x >= low, isTrue, reason: '$x < $low');
          if (high != null) expect(x <= high, isTrue, reason: '$x > $high');
          expect(x.abs() < limit + big, isTrue);
        }
      }
    });

    test('durations and dateTimes stay inside their bounds', () {
      final dMin = const Duration(seconds: -3);
      final dMax = const Duration(minutes: 2);
      final low = DateTime.utc(2024, 2, 28, 23, 59, 59, 999, 500);
      final high = DateTime.utc(2024, 3, 1, 0, 0, 0, 0, 10);
      for (var seed = 0; seed < 200; seed++) {
        final d = draw(durations(min: dMin, max: dMax), seed);
        expect(d >= dMin && d <= dMax, isTrue, reason: '$d');
        final when = draw(dateTimes(min: low, max: high), seed);
        expect(when.isBefore(low) || when.isAfter(high), isFalse,
            reason: '$when');
        expect(when.isUtc, isTrue);
      }
      final instant = DateTime.utc(2030, 7, 4, 12, 30);
      expect(draw(dateTimes(min: instant, max: instant), 3), instant);
    });

    test('runes and unicode strings are scalar values', () {
      for (var seed = 0; seed < 200; seed++) {
        final r = draw(runes(min: 0xD000, max: 0xE100), seed);
        expect(r, inInclusiveRange(0xD000, 0xE100));
        expect(r >= 0xD800 && r <= 0xDFFF, isFalse, reason: '$r');
        final s = draw(strings(unicode: true, maxLength: 8), seed);
        expect(s.runes.length, lessThanOrEqualTo(8));
        for (final rune in s.runes) {
          expect(rune >= 0xD800 && rune <= 0xDFFF, isFalse);
          expect(rune, lessThanOrEqualTo(0x10FFFF));
        }
      }
    });

    test('bytes are 0–255 and uris round-trip through their text', () {
      for (var seed = 0; seed < 200; seed++) {
        final b = draw(bytes(minLength: 1, maxLength: 5), seed);
        expect(b.length, inInclusiveRange(1, 5));
        expect(b, everyElement(inInclusiveRange(0, 255)));
        final u = draw(uris(), seed);
        expect(u.scheme, anyOf('http', 'https'));
        expect(
            u.host, matches(RegExp(r'^[a-z0-9]{1,8}(\.[a-z0-9]{1,8}){0,2}$')));
        expect(Uri.parse(u.toString()), u, reason: '$u');
      }
    });
  });

  group('edge values', () {
    test('dateTimes reach month ends, February 29 and midnight', () {
      final seen = [
        for (var seed = 0; seed < 600; seed++)
          draw(
            dateTimes(min: DateTime.utc(2000), max: DateTime.utc(2008)),
            seed,
            edgeBias: 0.5,
          ),
      ];
      expect(seen.any((d) => d.month == 2 && d.day == 29), isTrue);
      expect(seen.any((d) => d.month == 12 && d.day == 31), isTrue);
      expect(
        seen.any((d) => d.hour == 0 && d.minute == 0 && d.second == 0),
        isTrue,
      );
      expect(
        seen.any((d) => d.hour == 23 && d.minute == 59 && d.second == 59),
        isTrue,
      );
    });

    test('unicode strings reach characters outside the BMP', () {
      final seen = [
        for (var seed = 0; seed < 100; seed++)
          draw(strings(unicode: true, minLength: 4, maxLength: 4), seed),
      ];
      expect(seen.any((s) => s.runes.any((r) => r > 0xFFFF)), isTrue);
      expect(
          seen.any((s) => s.runes.any((r) => r > 0x7F && r <= 0xFFFF)), isTrue);
      expect(seen.any((s) => s.runes.any((r) => r <= 0x7F)), isTrue);
    });

    test('bigInts reach a full 32-bit limb', () {
      final seen = [
        for (var seed = 0; seed < 300; seed++)
          draw(bigInts(min: BigInt.zero, max: big), seed, edgeBias: 0.5),
      ];
      final mask = BigInt.from(0xFFFFFFFF);
      expect(seen.any((x) => x > BigInt.zero && (x & mask) == mask), isTrue);
    });

    test('utc: false gives the same instant as local time', () {
      for (var seed = 0; seed < 20; seed++) {
        final u = draw(dateTimes(), seed);
        final l = draw(dateTimes(utc: false), seed);
        expect(l.isUtc, isFalse);
        expect(l.isAtSameMomentAs(u), isTrue);
      }
    });
  });

  group('replay', () {
    test('a generated value replays from its choices', () {
      final generators = <Generator<Object?>>[
        bigInts(),
        bigInts(min: -big, max: big),
        durations(min: Duration.zero, max: const Duration(days: 3)),
        durations(),
        dateTimes(),
        dateTimes(utc: false),
        bytes(maxLength: 6),
        runes(),
        runes(min: 0xD7F0, max: 0xE010),
        uris(),
        strings(unicode: true, maxLength: 6),
        characters(unicode: true),
      ];
      for (final generator in generators) {
        expectReplays(generator);
      }
    });

    test('distinct values are counted for small ranges', () {
      expect(
        distinctValuesOf(bigInts(min: BigInt.zero, max: BigInt.from(9))),
        10,
      );
      expect(distinctValuesOf(bigInts(min: BigInt.zero, max: big)), isNull);
      expect(
        distinctValuesOf(
          durations(min: Duration.zero, max: const Duration(microseconds: 4)),
        ),
        5,
      );
      expect(distinctValuesOf(runes(min: 0xD7FE, max: 0xE001)), 4);
      expect(distinctValuesOf(characters(unicode: true)), isNull);
    });
  });

  group('misuse', () {
    test('bad bounds name the corrected call', () {
      expect(
        () => bigInts(min: BigInt.from(10), max: BigInt.one),
        throwsA(badCall(
            "bigInts(min: BigInt.parse('1'), max: BigInt.parse('10'))")),
      );
      expect(
        () => durations(
          min: const Duration(seconds: 2),
          max: const Duration(seconds: 1),
        ),
        throwsA(
          badCall(
            'durations(min: Duration(microseconds: 1000000), '
            'max: Duration(microseconds: 2000000))',
          ),
        ),
      );
      expect(
        () => dateTimes(min: DateTime.utc(2025), max: DateTime.utc(2024)),
        throwsA(
          badCall(
            "dateTimes(min: DateTime.parse('2024-01-01T00:00:00.000Z'), "
            "max: DateTime.parse('2025-01-01T00:00:00.000Z'))",
          ),
        ),
      );
      expect(
        () => bytes(minLength: 4, maxLength: 2),
        throwsA(badCall('bytes(minLength: 2, maxLength: 4)')),
      );
      expect(
        () => runes(min: 0x50, max: 0x40),
        throwsA(badCall('runes(min: 0x40, max: 0x50)')),
      );
      expect(
        () => runes(max: 0x110000),
        throwsA(badCall('runes(min: 0x0, max: 0x10FFFF)')),
      );
      expect(
        () => runes(min: 0xD800, max: 0xDFFF),
        throwsA(badCall('runes(min: 0xE000, max: 0xFFFF)')),
      );
      expect(
        () => uris(schemes: []),
        throwsA(badCall("uris(schemes: ['https'])")),
      );
      expect(
        () => uris(schemes: ['1http']),
        throwsA(badCall("uris(schemes: ['https'])")),
      );
      expect(
        () => strings(alphabet: 'ab', unicode: true),
        throwsA(badCall('strings(unicode: true)')),
      );
      expect(
        () => characters(alphabet: 'ab', unicode: true),
        throwsA(badCall('characters(unicode: true)')),
      );
    });
  });

  group('shrinking', () {
    test('a leap-day bug shrinks to 2000-02-29 at midnight', () async {
      final failure = await fails('leap day', (t) {
        final d = t.draw(dateTimes(), label: 'd');
        if (d.month == 2 && d.day == 29) throw StateError('leap');
      }, runs: 3000);
      expect(failure.message, contains('  d = 2000-02-29 00:00:00.000Z\n'));
    });

    test('a bigInt over 2^40 shrinks to 2^40 + 1, whatever the seed', () async {
      // A wide draw (2^53 or more) must still shrink to the small answer.
      final threshold = BigInt.two.pow(40);
      for (var seed = 1; seed <= 8; seed++) {
        final failure = await fails('small', (t) {
          final x = t.draw(bigInts(min: BigInt.zero), label: 'x');
          if (x > threshold) throw StateError('big');
        }, runs: 200, seed: seed);
        expect(
          failure.message,
          contains('  x = ${threshold + BigInt.one}\n'),
          reason: 'seed $seed',
        );
      }
    });

    test('a bigInt over 2^100 shrinks to the same bit length', () async {
      // Past 2^53, the spec promises the smallest failing bit length.
      final threshold = BigInt.two.pow(100);
      final failure = await fails('smaller', (t) {
        final x = t.draw(bigInts(), label: 'x');
        if (x > threshold) throw StateError('big');
      }, runs: 300);
      final x = BigInt.parse(
        RegExp(r'  x = (\d+)\n').firstMatch(failure.message!)!.group(1)!,
      );
      expect(x > threshold && x < threshold * BigInt.two, isTrue, reason: '$x');
    });

    test('a duration of an hour or more shrinks to one hour', () async {
      final failure = await fails('short', (t) {
        final d = t.draw(durations(min: Duration.zero), label: 'd');
        if (d >= const Duration(hours: 1)) throw StateError('long');
      }, runs: 200);
      expect(failure.message, contains('  d = 1:00:00.000000\n'));
    });

    test('bytes holding 255 shrink to [255]', () async {
      final failure = await fails('no 255', (t) {
        final b = t.draw(bytes(), label: 'b');
        if (b.contains(255)) throw StateError('255');
      }, runs: 300);
      expect(failure.message, contains('  b = [255]\n'));
    });

    test('a string past Latin-1 shrinks to one character, U+0100', () async {
      final failure = await fails('latin-1', (t) {
        final s = t.draw(strings(unicode: true), label: 's');
        if (s.runes.any((r) => r > 0xFF)) throw StateError('wide');
      }, runs: 200);
      expect(failure.message, contains('\u0100'));
      expect(failure.message, isNot(contains('\u0101')));
    });
  });
}

T draw<T>(Generator<T> generator, int seed, {double edgeBias = 0.2}) {
  final t = ConcreteTestCase.generate(
    Prng(seed),
    edgeBias: edgeBias,
    collectionMean: 3,
  );
  final value = t.draw(generator);
  t.finish();
  return value;
}

T simplest<T>(Generator<T> generator) {
  final t = ConcreteTestCase.replay(const []);
  final value = t.draw(generator);
  t.finish();
  return value;
}

void expectReplays(Generator<Object?> generator) {
  for (var seed = 0; seed < 10; seed++) {
    final t = ConcreteTestCase.generate(
      Prng(seed),
      edgeBias: 0.2,
      collectionMean: 2,
    );
    final value = t.draw(generator, label: 'v');
    t.finish();
    final List<Choice<Object>> choices = t.choices.toList();
    final replay = ConcreteTestCase.replay(choices);
    expect(replay.draw(generator, label: 'v'), equals(value),
        reason: generator.bounds);
    replay.finish();
    expect(replay.choices, choices);
  }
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

Matcher badCall(String fix) => isA<ArgumentError>().having(
      (error) => error.message,
      'message',
      contains('    $fix'),
    );
