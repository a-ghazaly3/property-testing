// Explicit examples, deadline and target (0.2, P6; spec §2.2, §2.3, §3.3).
import 'dart:async';
import 'dart:convert';

import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:test/test.dart';

void main() {
  group('explicit examples', () {
    test('run first, every one, and don\'t count toward runs', () async {
      final seen = <String>[];
      await runProperty(
        description: 'p',
        declarer: 'property',
        settings: const Settings(seed: 1, runs: 5),
        overrides: const SheriffOverrides(),
        examples: [
          {'n': 7, 'word': 'x'},
          {'n': -1, 'word': ''},
        ],
        body: (t) {
          final n = t.draw(integers(min: 0, max: 3), label: 'n');
          final word = t.draw(strings(maxLength: 2), label: 'word');
          seen.add('$n/$word');
        },
      );
      expect(seen.take(2), ['7/x', '-1/']);
      expect(seen, hasLength(7));
    });

    test('a failing example is reported at once, unshrunk', () async {
      final failure = await fails(
        (t) {
          final n = t.draw(integers(), label: 'n');
          if (n > 100) throw StateError('too big');
        },
        examples: [
          {'n': 1},
          {'n': 5000},
          {'n': 2},
        ],
      );
      expect(failure.message, contains('Explicit example 2 of 3 failed.'));
      expect(failure.message, contains('n = 5000'));
      expect(failure.message, isNot(contains('Reproduce:')));
      expect(failure.message, isNot(contains('Falsified')));
    });

    test('forAll examples are records of the inputs, by label', () async {
      final seen = <(int, String)>[];
      // forAll2 declares a test of its own, so this runs the map it builds
      // from a record, {'a': 3, 'b': 'q'}, through runProperty.
      await runProperty(
        description: 'p',
        declarer: 'forAll2',
        settings: const Settings(seed: 1, runs: 1),
        overrides: const SheriffOverrides(),
        examples: [
          {'a': 3, 'b': 'q'},
        ],
        body: (t) {
          seen.add((
            t.draw(integers(), label: 'a'),
            t.draw(strings(), label: 'b'),
          ));
        },
      );
      expect(seen.first, (3, 'q'));
    });

    test('a missing label or a wrong type is a misuse error', () async {
      await expectLater(
        run((t) => t.draw(integers(), label: 'n'), examples: [
          {'m': 1},
        ]),
        throwsA(isA<ArgumentError>().having((e) => e.message, 'message',
            contains("an example has no value for 'n'"))),
      );
      await expectLater(
        run((t) => t.draw(integers(), label: 'n'), examples: [
          {'n': 'one'},
        ]),
        throwsA(isA<ArgumentError>().having((e) => e.message, 'message',
            contains("the value for 'n' is a String (one)"))),
      );
    });

    test('a nested draw with no value takes its simplest value', () async {
      final seen = <Object>[];
      final pairs = composite((t) => (
            t.draw(integers(min: 3, max: 9), label: 'x'),
            t.draw(booleans(), label: 'y'),
          ));
      await run(
        (t) => seen.add(t.draw(pairs, label: 'pair')),
        examples: [
          {'pair': (4, true)},
        ],
        runs: 1,
      );
      expect(seen.first, (4, true));
      final nested = <Object>[];
      await run(
        (t) => nested.add(t.draw(pairs, label: 'pair')),
        examples: [
          {'pair': (4, true), 'x': 8},
        ],
        runs: 1,
      );
      // The top-level label wins: its value is used, and x is never drawn.
      expect(nested.first, (4, true));
    });
  });

  group('deadline', () {
    test('a slow case fails, and says how long it took', () async {
      final failure = await fails(
        (t) async {
          final n = t.draw(integers(min: 0, max: 10), label: 'n');
          if (n > 3) {
            await Future<void>.delayed(const Duration(milliseconds: 40));
          }
        },
        settings: const Settings(
          seed: 1,
          deadline: Duration(milliseconds: 15),
        ),
      );
      expect(failure.message, contains('longer than the deadline of 15ms'));
      expect(failure.message, contains('n = 4'));
    });

    test('fast cases pass', () async {
      await run(
        (t) => t.draw(integers(), label: 'n'),
        settings: const Settings(seed: 1, deadline: Duration(seconds: 5)),
      );
    });
  });

  group('target', () {
    // Five numbers from 0 to 1000 summing to 4,900 or more: about one random
    // case in a million.
    void rare(TestCase t) {
      final xs = t.draw(
        lists(integers(min: 0, max: 1000), minLength: 5, maxLength: 5),
        label: 'xs',
      );
      final sum = xs.fold(0, (a, b) => a + b);
      t.target(sum.toDouble(), label: 'sum');
      if (sum >= 4900) throw StateError('sum $sum');
    }

    test('hill-climbing reaches a failure random cases miss', () async {
      await run(
        rare,
        settings: const Settings(
          seed: 1,
          phases: [Phase.generate, Phase.shrink],
        ),
      );
      final failure = await fails(
        rare,
        settings: const Settings(seed: 1, runs: 400),
      );
      expect(failure.message, contains('sum 49'));
    });

    test('a passing record lists the best score', () async {
      final record = await run(
        (t) {
          final n = t.draw(integers(min: 0, max: 50), label: 'n');
          t
            ..target(n.toDouble(), label: 'n')
            ..target(n / 2, label: 'n');
        },
        settings: const Settings(seed: 1, runs: 20),
      );
      final target = ((record['statistics'] as Map)['target'] as Map)['n'];
      expect(target, 50);
    });

    test('a record without target has no target statistics', () async {
      final record = await run((t) => t.draw(booleans(), label: 'b'));
      expect((record['statistics'] as Map).containsKey('target'), isFalse);
    });

    test('a score that isn\'t finite is a misuse error', () async {
      await expectLater(
        run((t) => t.target(double.nan)),
        throwsA(isA<ArgumentError>().having(
            (e) => e.message, 'message', contains('must be a finite number'))),
      );
    });
  });
}

Future<Map<String, Object?>> run(
  FutureOr<void> Function(TestCase t) body, {
  List<Map<String, Object?>>? examples,
  Settings settings = const Settings(seed: 1),
  int? runs,
}) async {
  final lines = <String>[];
  await runZoned(
    () => runProperty(
      description: 'p',
      declarer: 'property',
      settings:
          runs == null ? settings : Settings(seed: settings.seed, runs: runs),
      overrides: const SheriffOverrides(reportJson: true),
      examples: examples,
      body: body,
    ),
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => lines.add(line),
    ),
  );
  final line = lines.singleWhere((l) => l.startsWith('SHERIFF/1 '));
  return jsonDecode(line.substring('SHERIFF/1 '.length))
      as Map<String, Object?>;
}

Future<PropertyFailure> fails(
  FutureOr<void> Function(TestCase t) body, {
  List<Map<String, Object?>>? examples,
  Settings settings = const Settings(seed: 1),
}) async {
  try {
    await runProperty(
      description: 'p',
      declarer: 'property',
      settings: settings,
      overrides: const SheriffOverrides(),
      examples: examples,
      body: body,
    );
  } on PropertyFailure catch (failure) {
    return failure;
  }
  fail('did not fail');
}

// forAll2 converts its records with the same labels it draws under.
void forAllExamplesCompile() {
  forAll2('records', integers(), strings(), (a, b) {},
      labels: ['a', 'b'], examples: [(3, 'q')]);
}
