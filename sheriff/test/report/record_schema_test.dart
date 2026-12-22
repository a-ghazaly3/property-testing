// Every SHERIFF/1 record validates against doc/schema/record-1.schema.json
// (spec §4.2, §10.1): the golden lines, and the records real runs print for
// each status and kind. The schema also has to reject records that break
// spec §4.2, or it checks nothing.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:json_schema/json_schema.dart';
import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:sheriff/src/stateful/stateful.dart';
import 'package:test/test.dart';

import '../../example/stateful_model.dart' show PrintQueueBehaviour;
import 'golden_records.dart';

final _schema = JsonSchema.create(
  jsonDecode(File('doc/schema/record-1.schema.json').readAsStringSync())
      as Object,
);

const _json = SheriffOverrides(reportJson: true);

void main() {
  group('golden records', () {
    for (final (name, line) in [
      ('passed', goldenPassedRecord),
      ('failed', goldenFailedRecord),
      ('stateful failed', goldenStatefulFailedRecord),
    ]) {
      test(name, () => _expectValid(_decode(line)));
    }
  });

  group('records from real runs', () {
    test('passed, with statistics', () async {
      _expectValid(await _property((t) {
        final n = t.draw(integers(min: 0, max: 9), label: 'n');
        t.collect(n.isEven, label: 'even');
        t.classify(n == 0, 'zero');
        t.cover(5, n > 0, 'positive');
      }));
    });

    test('failed, with a note', () async {
      final record = await _property((t) {
        final n = t.draw(integers(min: 0, max: 9), label: 'n');
        t.note('n is $n');
        expect(n, lessThan(5));
      });
      expect(record['status'], 'failed');
      _expectValid(record);
    });

    test('failed on replay of a reproduce string', () async {
      final record = await _property((t) {
        t.draw(just(0), label: 'n');
        throw StateError('kept');
      }, reproduce: 'sheriff1:');
      expect(record['status'], 'failed');
      _expectValid(record);
    });

    test('health check', () async {
      final record = await _property((t) => t.assume(false));
      expect(record['status'], 'healthCheck');
      _expectValid(record);
    });

    test('stateful passed', () async {
      final record = _decode((await _printed(() => runStateful(
                description: 'print queue',
                behaviour: PrintQueueBehaviour(),
                settings: const Settings(seed: 1, runs: 20),
                overrides: _json,
              )))
          .single);
      expect(record['kind'], 'stateful');
      _expectValid(record);
    });
  });

  group('the schema rejects', () {
    Map<String, Object?> failed() => _decode(goldenFailedRecord);

    for (final (name, change)
        in <(String, void Function(Map<String, Object?>))>[
      ('a missing field', (r) => r.remove('statistics')),
      ('an unknown field', (r) => r['extra'] = true),
      ('a verdict on a failure', (r) => r['verdict'] = 'tested'),
      ('a failure without its failure object', (r) => r['failure'] = null),
      ('a seed that is not 8 hex digits', (r) => _evidence(r)['seed'] = 'x'),
      ('an unknown platform', (r) => _evidence(r)['platform'] = 'ios'),
      ('steps on a non-stateful failure', (r) => _failure(r)['steps'] = ['a']),
      (
        'a reproduce string in another format',
        (r) => _failure(r)['reproduce'] = 'sheriff2:AA'
      ),
    ]) {
      test(name, () {
        final record = failed();
        change(record);
        expect(_schema.validate(record).isValid, isFalse);
      });
    }

    test('a counterexample on a stateful failure', () {
      final record = _decode(goldenStatefulFailedRecord);
      _failure(record)['counterexample'] = [
        {'label': 'n', 'value': '0'},
      ];
      expect(_schema.validate(record).isValid, isFalse);
    });

    test('a passed record without a verdict', () {
      final record = _decode(goldenPassedRecord)..['verdict'] = null;
      expect(_schema.validate(record).isValid, isFalse);
    });
  });
}

void _expectValid(Map<String, Object?> record) {
  final result = _schema.validate(record);
  expect(result.isValid, isTrue,
      reason: '${result.errors.join('\n')}\n${jsonEncode(record)}');
}

Map<String, Object?> _evidence(Map<String, Object?> record) =>
    record['evidence']! as Map<String, Object?>;

Map<String, Object?> _failure(Map<String, Object?> record) =>
    record['failure']! as Map<String, Object?>;

Map<String, Object?> _decode(String line) {
  expect(line, startsWith('SHERIFF/1 '));
  return jsonDecode(line.substring('SHERIFF/1 '.length))
      as Map<String, Object?>;
}

/// The record a run of [body] prints, whether the property passes or fails.
Future<Map<String, Object?>> _property(
  FutureOr<void> Function(TestCase t) body, {
  String? reproduce,
}) async {
  final lines = await _printed(() => runProperty(
        description: 'schema',
        declarer: 'forAll1',
        settings: const Settings(seed: 1),
        overrides: _json,
        reproduce: reproduce,
        body: body,
      ));
  return _decode(lines.single);
}

/// The lines [run] prints. A failure is expected and ignored: the record is
/// what's checked.
Future<List<String>> _printed(Future<void> Function() run) async {
  final lines = <String>[];
  await runZoned(
    () async {
      try {
        await run();
      } on TestFailure {
        // PropertyFailure and HealthCheckFailure: the record is the output.
      }
    },
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => lines.add(line),
    ),
  );
  return lines;
}
