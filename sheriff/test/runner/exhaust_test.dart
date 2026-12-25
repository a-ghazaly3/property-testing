// The exhaust phase (0.2, P4; spec §3.6, §4.3 and §8).
import 'dart:async';
import 'dart:convert';

import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/core/choice.dart';
import 'package:sheriff/src/core/exhaust_values.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:test/test.dart';

void main() {
  group('the walk', () {
    test('integers(min: 0, max: 9) explores exactly 10 cases', () async {
      final seen = <int>[];
      final record = await run((t) {
        seen.add(t.draw(integers(min: 0, max: 9), label: 'n'));
      });
      expect(seen, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
      expect(record['verdict'], 'exhaustive');
      expect(record['wording'], 'held for all 10 cases: n = integers 0–9');
      final evidence = record['evidence'] as Map<String, Object?>;
      expect(evidence['cases'], 10);
      expect(evidence['exhaustive'], {
        'complete': true,
        'explored': 10,
        'estimatedTotal': null,
        'bounds': {'n': 'integers 0–9'},
        'statesMerged': false,
      });
    });

    test('lists(booleans(), maxLength: 3) explores exactly 15 cases', () async {
      final seen = <String>{};
      var runs = 0;
      final record = await run((t) {
        runs++;
        seen.add('${t.draw(lists(booleans(), maxLength: 3), label: 'xs')}');
      });
      expect(runs, 15);
      expect(seen, hasLength(15));
      expect(record['wording'], 'held for all 15 cases: xs = lists up to 3');
    });

    test('a failure at the last leaf is found and shrunk', () async {
      final failure = await fails((t) {
        final a = t.draw(integers(min: 0, max: 9), label: 'a');
        final b = t.draw(booleans(), label: 'b');
        if (a == 9 && b) throw StateError('last leaf');
      });
      expect(failure.message, contains('a = 9'));
      expect(failure.message, contains('b = true'));
      expect(failure.message, contains('Falsified after 20 cases'));
    });

    test('a failure is shrunk like any other', () async {
      final failure = await fails((t) {
        final xs =
            t.draw(lists(integers(min: 0, max: 3), maxLength: 4), label: 'xs');
        if (xs.fold(0, (a, b) => a + b) >= 5) throw StateError('sum');
      });
      expect(failure.message, contains('xs = [2, 3]'));
    });

    test('branches pruned by assume count as explored, not as cases', () async {
      final record = await run((t) {
        final n = t.draw(integers(min: 0, max: 9), label: 'n');
        t.assume(n.isEven);
      });
      expect(record['wording'], 'held for all 5 cases: n = integers 0–9');
      final evidence = record['evidence'] as Map<String, Object?>;
      expect(evidence['invalid'], 5);
      expect((evidence['exhaustive'] as Map)['explored'], 10);
    });

    test('dependent draws are walked in full', () async {
      final seen = <String>{};
      await run((t) {
        final n = t.draw(integers(min: 1, max: 3), label: 'n');
        final i = t.draw(integers(min: 0, max: n - 1), label: 'i');
        seen.add('$n/$i');
      });
      expect(seen, {'1/0', '2/0', '2/1', '3/0', '3/1', '3/2'});
    });
  });

  group('representative sets', () {
    test('a wide integer draw is tried at its representative values', () {
      expect(integerAlternatives(0, 9), [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
      expect(integerAlternatives(-100, 100), [0, 1, -1, 99, -99, 100, -100]);
      expect(integerAlternatives(10, 1000), [10, 11, 999, 1000]);
      expect(isRepresentative(0, 63), isFalse);
      expect(isRepresentative(0, 64), isTrue);
      expect(isRepresentative(minDrawableInt, maxDrawableInt), isTrue);
    });

    test('and the verdict names them', () async {
      final record = await run((t) {
        t.draw(integers(min: 10, max: 1000), label: 'n');
      });
      expect(
        record['wording'],
        'held for all 4 cases: n = integers 10–1000 at its representative '
        'values {10, 11, 999, 1000}',
      );
    });
  });

  group('the budget', () {
    test('when it runs out, the verdict stays tested and says how far it got',
        () async {
      final record = await run(
        (t) {
          t.draw(lists(integers(min: 0, max: 9), maxLength: 4), label: 'xs');
        },
        exhaustive: const Exhaustive(budget: 50),
      );
      expect(record['verdict'], 'tested');
      final wording = record['wording']! as String;
      expect(wording, startsWith('held on 100 random cases'));
      expect(
        wording,
        matches(RegExp(r'Exhaustive search covered 50 of about [\d,]+ cases '
            r'before its budget ran out\.$')),
      );
      final exhaustive = (record['evidence'] as Map)['exhaustive'] as Map;
      expect(exhaustive['complete'], isFalse);
      expect(exhaustive['explored'], 50);
      // 11,111 lists in all; Knuth's estimate is unbiased but noisy.
      expect(exhaustive['estimatedTotal'], greaterThan(1000));
    });

    test('a budget below 1 is a misuse error', () {
      expect(
        () => run((t) {}, exhaustive: const Exhaustive(budget: 0)),
        throwsA(isA<ArgumentError>().having((e) => e.message, 'message',
            contains('Exhaustive(budget: 100000)'))),
      );
    });
  });

  group('unbounded draws', () {
    test('fail the unbounded health check, naming the bound to add', () async {
      await expectLater(
        run((t) => t.draw(lists(booleans()), label: 'xs')),
        throwsA(isA<HealthCheckFailure>().having(
          (f) => f.message,
          'message',
          contains('label `xs`: give `maxLength` to enable exhaustive mode'),
        )),
      );
      await expectLater(
        run((t) => t.draw(doubles(min: 0, max: 1), label: 'ratio')),
        throwsA(isA<HealthCheckFailure>().having((f) => f.message, 'message',
            contains('label `ratio`: doubles are not exhaustible'))),
      );
    });
  });

  test('without exhaustive:, no exhaust phase runs', () async {
    var runs = 0;
    final lines = await capture(() => runProperty(
          description: 'p',
          declarer: 'property',
          settings: const Settings(seed: 1, runs: 30),
          overrides: const SheriffOverrides(reportJson: true),
          body: (t) {
            runs++;
            t.draw(booleans(), label: 'b');
          },
        ));
    expect(runs, 30);
    expect(lines.single, contains('"verdict":"tested"'));
  });

  test('without Phase.exhaust, exhaustive: is ignored', () async {
    var runs = 0;
    await runProperty(
      description: 'p',
      declarer: 'property',
      settings: const Settings(
          seed: 1, runs: 30, phases: [Phase.generate, Phase.shrink]),
      exhaustive: const Exhaustive(),
      overrides: const SheriffOverrides(),
      body: (t) {
        runs++;
        t.draw(booleans(), label: 'b');
      },
    );
    expect(runs, 30);
  });

  test('nextPrefix walks depth-first, simplest first', () {
    const a = IntegerChoice(0, min: 0, max: 2);
    const b = BooleanChoice(false);
    expect(nextPrefix([a, b]), [a, b.withValue(true)]);
    expect(nextPrefix([a, b.withValue(true)]), [a.withValue(1)]);
    expect(nextPrefix([a.withValue(2), b.withValue(true)]), isNull);
  });
}

/// Runs [body] with `exhaustive:` and returns its `SHERIFF/1` record.
Future<Map<String, Object?>> run(
  FutureOr<void> Function(TestCase t) body, {
  Exhaustive exhaustive = const Exhaustive(),
}) async {
  final lines = await capture(() => runProperty(
        description: 'p',
        declarer: 'property',
        settings: const Settings(seed: 1),
        exhaustive: exhaustive,
        overrides: const SheriffOverrides(reportJson: true),
        body: body,
      ));
  final line = lines.singleWhere((l) => l.startsWith('SHERIFF/1 '));
  return jsonDecode(line.substring('SHERIFF/1 '.length))
      as Map<String, Object?>;
}

Future<PropertyFailure> fails(FutureOr<void> Function(TestCase t) body) async {
  try {
    await runProperty(
      description: 'p',
      declarer: 'property',
      settings: const Settings(seed: 1),
      exhaustive: const Exhaustive(),
      overrides: const SheriffOverrides(),
      body: body,
    );
  } on PropertyFailure catch (failure) {
    return failure;
  }
  fail('did not fail');
}

Future<List<String>> capture(Future<void> Function() body) async {
  final lines = <String>[];
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => lines.add(line),
    ),
  );
  return lines;
}
