import 'dart:async';
import 'dart:convert';

import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/core/choice.dart';
import 'package:sheriff/src/core/rejection.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/report/format.dart';
import 'package:sheriff/src/report/record.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:test/test.dart';

void main() {
  test('names the platform that is running the test', () {
    expect(
      currentPlatform,
      const bool.fromEnvironment('dart.library.io')
          ? 'vm'
          : intsAreDoubles
              ? 'js'
              : 'wasm',
    );
  });

  test('forAll and law declarers share one kind', () {
    expect(recordKind('property'), 'property');
    expect(recordKind('forAll1'), 'forAll');
    expect(recordKind('forAll4'), 'forAll');
    expect(recordKind('law2'), 'law');
    expect(recordKind('stateful'), 'stateful');
  });

  test('a passing record matches the golden line', () {
    expect(
      sheriffRecord(
        property: 'holds',
        kind: 'property',
        status: 'passed',
        verdict: 'tested',
        wording: testedWording(33684, 0x4f2a9c11),
        cases: 33684,
        invalid: 12,
        seed: 0x4f2a9c11,
        platform: 'vm',
      ),
      'SHERIFF/1 {"schema":1,"property":"holds","kind":"property",'
      '"status":"passed","verdict":"tested","wording":"held on 33,684 random '
      'cases (seed 4f2a9c11). With 95% confidence, fewer than 0.0089% of '
      'generated inputs break it.","evidence":{"cases":33684,"invalid":12,'
      '"seed":"4f2a9c11","platform":"vm","exhaustive":null},"failure":null,'
      '"statistics":{"collect":{},"classify":{},"cover":[]},"healthCheck":null}',
    );
  });

  test('a stateful failing record has steps and no counterexample', () {
    final line = sheriffRecord(
      property: 'counter matches its model',
      kind: 'stateful',
      status: 'failed',
      cases: 11,
      invalid: 0,
      seed: 0x4f2a9c11,
      platform: 'vm',
      failure: failureRecord(
        error: 'Expected: <0> Actual: <10>',
        draws: const [],
        cases: 12,
        shrinks: 40,
        reproduce: 'sheriff1:AAEC',
        steps: ['increment(by: 10)', 'reset()'],
        stepFailure: "invariant 'value matches model' failed after step 2",
      ),
    );
    expect(
      line,
      'SHERIFF/1 {"schema":1,"property":"counter matches its model",'
      '"kind":"stateful","status":"failed","verdict":null,"wording":null,'
      '"evidence":{"cases":11,"invalid":0,"seed":"4f2a9c11","platform":"vm",'
      '"exhaustive":null},"failure":{"error":"Expected: <0> Actual: <10>",'
      '"errorType":"String","counterexample":[],'
      '"steps":["increment(by: 10)","reset()"],'
      '"stepFailure":"invariant \'value matches model\' failed after step 2",'
      '"notes":[],"casesBeforeFailure":12,"shrinks":40,'
      '"reproduce":"sheriff1:AAEC"},'
      '"statistics":{"collect":{},"classify":{},"cover":[]},"healthCheck":null}',
    );
  });

  test('a failing record matches the golden line', () {
    final line = sheriffRecord(
      property: 'reverse twice is identity',
      kind: 'property',
      status: 'failed',
      cases: 36,
      invalid: 0,
      seed: 0x4f2a9c11,
      platform: 'js',
      failure: failureRecord(
        error: 'Expected: <= 5 Actual: 6',
        draws: [
          (label: 'xs', value: '[0, -1]', depth: 0),
          (label: 'inner', value: '0', depth: 1),
        ],
        cases: 37,
        shrinks: 112,
        reproduce: 'sheriff1:AAEC',
      ),
    );
    expect(
      line,
      'SHERIFF/1 {"schema":1,"property":"reverse twice is identity",'
      '"kind":"property","status":"failed","verdict":null,"wording":null,'
      '"evidence":{"cases":36,"invalid":0,"seed":"4f2a9c11","platform":"js",'
      '"exhaustive":null},"failure":{"error":"Expected: <= 5 Actual: 6",'
      '"errorType":"String","counterexample":[{"label":"xs","value":"[0, -1]"}],'
      '"steps":null,"stepFailure":null,"notes":[],"casesBeforeFailure":37,"shrinks":112,'
      '"reproduce":"sheriff1:AAEC"},"statistics":{"collect":{},"classify":{},'
      '"cover":[]},"healthCheck":null}',
    );
  });

  test('a failing property prints one record for the shrunk case', () async {
    final lines = <String>[];
    await runZoned(
      () async {
        try {
          await runProperty(
            description: 'kept',
            declarer: 'forAll1',
            settings: const Settings(seed: 1, runs: 5),
            overrides: const SheriffOverrides(reportJson: true),
            body: (t) {
              t.draw(just(0), label: 'n');
              throw StateError('kept');
            },
          );
        } on PropertyFailure {
          // The record is the printed line.
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => lines.add(line),
      ),
    );
    expect(lines, hasLength(1));
    final record = _decode(lines.single);
    expect(record['schema'], 1);
    expect(record['kind'], 'forAll');
    expect(record['status'], 'failed');
    expect(record['verdict'], isNull);
    expect(record['wording'], isNull);
    expect(record['evidence'], {
      'cases': 0,
      'invalid': 0,
      'seed': '00000001',
      'platform': currentPlatform,
      'exhaustive': null,
    });
    expect(record['failure'], {
      'error': 'Bad state: kept',
      'errorType': 'StateError',
      'counterexample': [
        {'label': 'n', 'value': '0'},
      ],
      'steps': null,
      'stepFailure': null,
      'notes': <Object?>[],
      'casesBeforeFailure': 1,
      'shrinks': 0,
      'reproduce': 'sheriff1:',
    });
    expect(record['healthCheck'], isNull);
  });

  test('a health check prints one record and still fails', () async {
    final lines = <String>[];
    await runZoned(
      () async {
        try {
          await runProperty(
            description: 'filtered',
            declarer: 'property',
            settings: const Settings(seed: 1, runs: 5),
            overrides: const SheriffOverrides(reportJson: true),
            body: (t) => t.assume(false),
          );
        } on HealthCheckFailure {
          // The record is the printed line.
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => lines.add(line),
      ),
    );
    expect(lines, hasLength(1));
    final record = _decode(lines.single);
    expect(record['status'], 'healthCheck');
    expect(record['verdict'], isNull);
    expect(record['failure'], isNull);
    expect(record['evidence'], {
      'cases': 0,
      'invalid': 51,
      'seed': '00000001',
      'platform': currentPlatform,
      'exhaustive': null,
    });
    expect(record['healthCheck'], {
      'message': allOf(
        // On the VM it also gives the line, `at record_test.dart:185`.
        startsWith('Too many cases were rejected: 51 rejected, 0 valid.\n'
            'Most were rejected by `assume`'),
        endsWith('\n$boundedGeneratorAdvice'),
      ),
    });
  });

  test('replaying a saved case prints one record and does not shrink',
      () async {
    final lines = <String>[];
    await runZoned(
      () async {
        try {
          await runProperty(
            description: 'kept',
            declarer: 'property',
            settings: const Settings(seed: 1, runs: 20),
            overrides: const SheriffOverrides(reportJson: true),
            reproduce: 'sheriff1:',
            body: (t) {
              t.draw(just(0), label: 'n');
              throw StateError('kept');
            },
          );
        } on PropertyFailure {
          // The record is the printed line.
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => lines.add(line),
      ),
    );
    expect(lines, hasLength(1));
    final failure = _decode(lines.single)['failure']! as Map;
    expect(failure['shrinks'], 0);
    expect(failure['casesBeforeFailure'], 1);
    expect(failure['reproduce'], 'sheriff1:');
    expect(failure['counterexample'], [
      {'label': 'n', 'value': '0'},
    ]);
  });
}

Map<String, Object?> _decode(String line) {
  expect(line, startsWith('SHERIFF/1 '));
  return (jsonDecode(line.substring('SHERIFF/1 '.length)) as Map)
      .cast<String, Object?>();
}
