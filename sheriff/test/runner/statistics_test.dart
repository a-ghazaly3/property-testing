import 'dart:async';
import 'dart:convert';

import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:test/test.dart';

const SheriffOverrides _quiet = SheriffOverrides();
const SheriffOverrides _json = SheriffOverrides(reportJson: true);

void main() {
  group('collect', () {
    test('counts each value over the valid cases, in the record', () async {
      final record = await _record((t) {
        final n = t.draw(integers(min: 0, max: 3), label: 'n');
        t.assume(n != 3);
        t.collect(n.isEven ? 'even' : 'odd', label: 'parity');
        t.collect(n);
      });
      final statistics = record['statistics'] as Map<String, Object?>;
      final parity = (statistics['collect'] as Map)['parity'] as Map;
      expect(parity.keys, unorderedEquals(['even', 'odd']));
      expect(parity.values.fold<int>(0, (a, b) => a + (b as int)), 100);
      final plain = (statistics['collect'] as Map)['collect'] as Map;
      expect(plain.keys, unorderedEquals(['0', '1', '2']));
      expect(record['evidence'], containsPair('cases', 100));
      expect(statistics['classify'], isEmpty);
      expect(statistics['cover'], isEmpty);
    });

    test('a verbose run prints the counts after the wording', () async {
      final lines = await _printed(
        () => runProperty(
          description: 'verbose',
          declarer: 'property',
          settings: const Settings(
            seed: 1,
            runs: 10,
            verbosity: Verbosity.verbose,
          ),
          overrides: _quiet,
          body: (t) => t.collect('same', label: 'kind'),
        ),
      );
      expect(lines, [
        startsWith('held on 10 random cases (seed 00000001).'),
        '  kind: same (10)',
      ]);
    });

    test('a passing property prints nothing, counts included', () async {
      final lines = await _printed(
        () => runProperty(
          description: 'quiet',
          declarer: 'property',
          settings: const Settings(seed: 1),
          overrides: _quiet,
          body: (t) => t.collect(t.draw(booleans(), label: 'b')),
        ),
      );
      expect(lines, isEmpty);
    });

    test('collecting does not change which cases are drawn', () async {
      Future<List<int>> drawn({required bool collect}) async {
        final values = <int>[];
        await runProperty(
          description: 'same cases',
          declarer: 'property',
          settings: const Settings(seed: 7, runs: 50),
          overrides: _quiet,
          body: (t) {
            final n = t.draw(integers(), label: 'n');
            if (collect) t.collect(n.sign, label: 'sign');
            values.add(n);
          },
        );
        return values;
      }

      expect(await drawn(collect: true), await drawn(collect: false));
    });
  });

  group('classify and cover', () {
    test('count the valid cases in which a condition held', () async {
      final record = await _record((t) {
        final xs = t.draw(lists(integers(), maxLength: 4), label: 'xs');
        t.classify(xs.isEmpty, 'empty');
        t.classify(xs.isEmpty, 'empty');
        t.classify(false, 'never');
        t.cover(1, xs.isNotEmpty, 'not empty');
      });
      final statistics = record['statistics'] as Map<String, Object?>;
      final classify = statistics['classify'] as Map<String, Object?>;
      expect(classify['never'], 0);
      // Classifying twice in one case still counts that case once.
      expect(classify['empty'], inInclusiveRange(1, 99));
      expect(statistics['cover'], [
        {
          'label': 'not empty',
          'percent': 1,
          'cases': 100 - (classify['empty']! as int),
          'met': true,
        },
      ]);
    });

    test('a verbose run prints the counts and what cover needs', () async {
      final lines = await _printed(
        () => runProperty(
          description: 'verbose',
          declarer: 'property',
          settings: const Settings(
            seed: 1,
            runs: 10,
            verbosity: Verbosity.verbose,
          ),
          overrides: _quiet,
          body: (t) {
            t.classify(true, 'always');
            t.cover(25, true, 'covered');
          },
        ),
      );
      expect(lines, [
        startsWith('held on 10 random cases'),
        '  always: 10 of 10 cases',
        '  covered: 10 of 10 cases (needs 3)',
      ]);
    });

    test('cover met exactly passes, one case short fails', () async {
      Future<void> run(double percent) => runProperty(
            description: 'cover',
            declarer: 'property',
            settings: const Settings(seed: 1, runs: 10),
            overrides: _quiet,
            body: (t) {
              final n = t.draw(integers(min: 0, max: 9), label: 'n');
              t.cover(percent, n == 0, 'zero');
            },
          );
      // Count the zeros the seed gives, then ask for exactly that many.
      var zeros = 0;
      await runProperty(
        description: 'cover',
        declarer: 'property',
        settings: const Settings(seed: 1, runs: 10),
        overrides: _quiet,
        body: (t) {
          if (t.draw(integers(min: 0, max: 9), label: 'n') == 0) zeros++;
        },
      );
      expect(zeros, greaterThan(0));
      await run(zeros * 10);
      await expectLater(
        run(zeros * 10 + 1),
        throwsA(isA<HealthCheckFailure>()),
      );
    });
  });
}

/// The `SHERIFF/1` record a passing run of [body] prints.
Future<Map<String, Object?>> _record(
  FutureOr<void> Function(TestCase t) body,
) async {
  final lines = await _printed(
    () => runProperty(
      description: 'statistics',
      declarer: 'property',
      settings: const Settings(seed: 1),
      overrides: _json,
      body: body,
    ),
  );
  expect(lines.single, startsWith('SHERIFF/1 '));
  return jsonDecode(lines.single.substring('SHERIFF/1 '.length))
      as Map<String, Object?>;
}

/// The lines [body] prints.
Future<List<String>> _printed(Future<void> Function() body) async {
  final lines = <String>[];
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => lines.add(line),
    ),
  );
  return lines;
}
