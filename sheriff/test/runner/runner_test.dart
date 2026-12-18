import 'dart:async';

import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/core/choice.dart';
import 'package:sheriff/src/core/random_values.dart';
import 'package:sheriff/src/gen/misuse.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/report/reproduce.dart';
import 'package:sheriff/src/runner/health.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:test/test.dart';

const SheriffOverrides _quiet = SheriffOverrides();

void main() {
  test('the first 10% of cases stay small, then the mean grows to 20', () {
    expect(edgeBiasFor(0, 100), earlyEdgeBias);
    expect(edgeBiasFor(9, 100), earlyEdgeBias);
    expect(edgeBiasFor(10, 100), lateEdgeBias);
    expect(collectionMeanFor(0, 100), 2);
    expect(collectionMeanFor(9, 100), 2);
    expect(collectionMeanFor(10, 100), 2);
    expect(collectionMeanFor(99, 100), 20);
    expect(collectionMeanFor(54, 100), closeTo(2 + 18 * 44 / 89, 1e-9));
    expect(edgeBiasFor(0, 1), earlyEdgeBias);
  });

  test('a failure names the value and the reproduce line', () async {
    final failure = await _fail('count', (t) {
      final n = t.draw(integers(min: 0, max: 3), label: 'n');
      if (n.isOdd) t.assume(false);
      throw StateError('kept');
    }, runs: 20);
    expect(failure.message, contains('Falsified after 1 case, shrunk '));
    expect(failure.message, contains('  n = 0\n'));
    expect(failure.message, contains('Bad state: kept'));
    expect(failure.message, contains("Reproduce: add reproduce: 'sheriff1:"));
    expect(failure.message, contains("to property('count')"));
  });

  test(
    'assume rejections before the failure are not part of the count',
    () async {
      var calls = 0;
      final failure = await _fail('rejects', (t) {
        calls++;
        t.draw(just(calls), label: 'n');
        if (calls == 2) t.assume(false);
        if (calls == 3) throw StateError('stop');
      });
      expect(calls, 4);
      expect(
        failure.message,
        contains('Falsified after 2 cases, shrunk 0 times.'),
      );
      expect(failure.message, contains('  n = 3'));
      expect(failure.message, contains('Bad state: stop'));
    },
  );

  test(
    'the same seed draws the same values, and the description changes them',
    () async {
      Future<List<int>> sample(int seed, String description) async {
        final values = <int>[];
        await runProperty(
          description: description,
          declarer: 'property',
          settings: Settings(seed: seed, runs: 12),
          overrides: _quiet,
          body: (t) {
            values.add(t.draw(integers(min: 0, max: 1000), label: 'n'));
          },
        );
        return values;
      }

      expect(await sample(7, 'sample'), await sample(7, 'sample'));
      expect(await sample(7, 'sample'), isNot(await sample(8, 'sample')));
      expect(await sample(7, 'one'), isNot(await sample(7, 'two')));
    },
  );

  test('a passing property prints nothing unless verbose', () async {
    final quiet = await _lines(
      () => runProperty(
        description: 'quiet',
        declarer: 'property',
        settings: const Settings(seed: 1, runs: 5),
        overrides: _quiet,
        body: (t) {},
      ),
    );
    expect(quiet, isEmpty);

    final verbose = await _lines(
      () => runProperty(
        description: 'verbose',
        declarer: 'property',
        settings: const Settings(
          seed: 0x4f2a9c11,
          runs: 100,
          verbosity: Verbosity.verbose,
        ),
        overrides: _quiet,
        body: (t) {},
      ),
    );
    expect(verbose, [
      'held on 100 random cases (seed 4f2a9c11). '
          'With 95% confidence, fewer than 3.0% of generated inputs break it.',
    ]);
  });

  test('json mode prints one record and not the tested sentence', () async {
    final lines = await _lines(
      () => runProperty(
        description: 'json',
        declarer: 'property',
        settings: const Settings(
          seed: 1,
          runs: 4,
          verbosity: Verbosity.verbose,
        ),
        overrides: const SheriffOverrides(reportJson: true),
        body: (t) {},
      ),
    );
    expect(lines, hasLength(1));
    expect(lines.single, startsWith('SHERIFF/1 '));
    expect(lines.single, isNot(startsWith('held on')));
  });

  test('exhaustive still reports the tested verdict', () async {
    final lines = await _lines(
      () => runProperty(
        description: 'bounds',
        declarer: 'property',
        settings: const Settings(
          seed: 1,
          runs: 4,
          verbosity: Verbosity.verbose,
        ),
        overrides: _quiet,
        exhaustive: const Exhaustive(budget: 10),
        body: (t) {},
      ),
    );
    expect(lines, hasLength(1));
    expect(lines.single, contains('held on 4 random cases'));
    expect(lines.single, isNot(contains('held for all')));
  });

  test('a reproduce string runs only that case', () async {
    final failure = await _fail('positive', (t) {
      final n = t.draw(integers(min: 0, max: 5), label: 'n');
      throw StateError('n=$n');
    }, seed: 1);
    final message = failure.message!;
    final value = RegExp(r'  n = (.+)').firstMatch(message)!.group(1)!;
    final encoded =
        RegExp(r"'(sheriff1:[^']*)'").firstMatch(message)!.group(1)!;

    var calls = 0;
    final replayed = await _fail(
      'positive',
      (t) {
        calls++;
        final n = t.draw(integers(min: 0, max: 5), label: 'n');
        throw StateError('n=$n');
      },
      reproduce: encoded,
      runs: 50,
    );
    expect(calls, 1);
    expect(
      replayed.message,
      contains('Falsified after 1 case, shrunk 0 times.'),
    );
    expect(replayed.message, contains('  n = $value'));

    calls = 0;
    await runProperty(
      description: 'replay a three',
      declarer: 'property',
      settings: const Settings(runs: 40, seed: 1),
      overrides: _quiet,
      reproduce: encodeReproduce([const IntegerChoice(3)]),
      body: (t) {
        calls++;
        expect(t.draw(integers(min: 0, max: 10), label: 'n'), 3);
      },
    );
    expect(calls, 1);
  });

  test('a bad reproduce string fails the test as an ArgumentError', () async {
    expect(
      () => runProperty(
        description: 'bad',
        declarer: 'property',
        overrides: _quiet,
        reproduce: 'nope',
        body: (t) {},
      ),
      throwsArgumentError,
    );
  });

  test('a long value is cut in the failure', () async {
    final failure = await _fail('long', (t) {
      t.draw(just('a' * 600), label: 's');
      throw StateError('cut');
    });
    expect(failure.message, contains('${'a' * 500}… (100 more characters)'));
    expect(failure.message, isNot(contains('a' * 501)));
  });

  test('the original error and stack are the ones reported', () async {
    try {
      await runProperty(
        description: 'stack',
        declarer: 'property',
        settings: const Settings(seed: 1, runs: 5),
        overrides: _quiet,
        body: (t) {
          throw StateError('from the body');
        },
      );
      fail('expected a PropertyFailure');
    } on PropertyFailure catch (e, stack) {
      expect(e.message, startsWith('Bad state: from the body\n'));
      expect(stack.toString(), contains('runner_test.dart'));
    }
  });

  test('an ArgumentError from the body is a counterexample', () async {
    final failure = await _fail('arg', (t) {
      throw ArgumentError('negative');
    });
    expect(failure.message, contains('negative'));
    expect(failure.message, contains('Falsified after 1 case'));
  });

  test('a nested property is a misuse, not a counterexample', () async {
    expect(
      () => runProperty(
        description: 'outer',
        declarer: 'property',
        settings: const Settings(seed: 1, runs: 2),
        overrides: _quiet,
        body: (t) {
          property('inner', (t) {});
        },
      ),
      throwsA(
        isA<MisuseError>().having(
          (e) => '${e.message}',
          'message',
          allOf(contains('top level of main'), contains('group')),
        ),
      ),
    );
  });

  test('forAll rejects a labels list of the wrong length', () {
    expect(
      () => forAll2('two', just(1), just(2), (a, b) {}, labels: ['only']),
      throwsA(
        isA<MisuseError>().having(
          (e) => '${e.message}',
          'message',
          contains("'arg1', 'arg2'"),
        ),
      ),
    );
    expect(
      () => forAll1('one', just(1), (a) {}, labels: ['']),
      throwsA(isA<MisuseError>()),
    );
  });

  test('turning generate off runs nothing', () async {
    var calls = 0;
    await runProperty(
      description: 'off',
      declarer: 'property',
      settings: const Settings(seed: 1, runs: 20, phases: [Phase.shrink]),
      overrides: _quiet,
      body: (t) {
        calls++;
        throw StateError('ran');
      },
    );
    expect(calls, 0);
  });

  test('always rejecting fails the filter health check', () async {
    var calls = 0;
    try {
      await runProperty(
        description: 'filtered',
        declarer: 'property',
        settings: const Settings(seed: 1, runs: 1000),
        overrides: _quiet,
        body: (t) {
          calls++;
          t.assume(false);
        },
      );
      fail('expected a health check');
    } on HealthCheckFailure catch (e) {
      expect(e.message, contains('integers(min: 1)'));
      expect(e.message, contains('.where'));
    }
    expect(calls, 51);
    expect(tooManyRejections(valid: 0, invalid: 50), isFalse);
    expect(tooManyRejections(valid: 0, invalid: 51), isTrue);
    expect(tooManyRejections(valid: 6, invalid: 60), isFalse);
    expect(tooManyRejections(valid: 6, invalid: 61), isTrue);
  });

  test('cases that overrun fail the too-large health check', () async {
    var calls = 0;
    try {
      await runProperty(
        description: 'huge',
        declarer: 'property',
        settings: const Settings(seed: 1, runs: 30),
        overrides: _quiet,
        body: (t) {
          calls++;
          for (var i = 0; i < 9000; i++) {
            t.draw(integers(min: 0, max: 1), label: 'n');
          }
        },
      );
      fail('expected a health check');
    } on HealthCheckFailure catch (e) {
      expect(e.message, contains('maxLength'));
      expect(e.message, contains('n'));
    }
    expect(calls, 10);
    expect(tooManyOverruns(total: 9, overruns: 9), isFalse);
    expect(tooManyOverruns(total: 10, overruns: 1), isFalse);
    expect(tooManyOverruns(total: 10, overruns: 2), isTrue);
  });
}

Future<PropertyFailure> _fail(
  String description,
  FutureOr<void> Function(TestCase t) body, {
  int runs = 5,
  int seed = 1,
  String? reproduce,
}) async {
  try {
    await runProperty(
      description: description,
      declarer: 'property',
      settings: Settings(seed: seed, runs: runs),
      overrides: _quiet,
      reproduce: reproduce,
      body: body,
    );
  } on PropertyFailure catch (e) {
    return e;
  }
  fail('expected a PropertyFailure');
}

Future<List<String>> _lines(Future<void> Function() body) async {
  final lines = <String>[];
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => lines.add(line),
    ),
  );
  return lines;
}
