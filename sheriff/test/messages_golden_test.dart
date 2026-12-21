// Golden tests for every health check and misuse error in spec §3.4 and
// §10.1. Each one pins the whole message, and every message ends with the
// fix as code, indented by 4.
//
// The filter health check names the line of the `assume` that rejected the
// cases, so _rejectEverything stays at the top of this file, where edits
// below don't move it.
import 'dart:async';

import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:test/test.dart';

void _rejectEverything(TestCase t) => t.assume(false); // line 15

const SheriffOverrides _quiet = SheriffOverrides();
const SheriffOverrides _json = SheriffOverrides(reportJson: true);

void main() {
  group('health checks', () {
    test('too many cases rejected by assume names its line', () async {
      expect(
        await _health((t) => _rejectEverything(t)),
        'Too many cases were rejected: 51 rejected, 0 valid.\n'
        'Most were rejected by `assume` at messages_golden_test.dart:15 '
        '(51 of 51).\n'
        'Use a bounded generator, e.g. integers(min: 1), instead of .where '
        'or assume:\n'
        '    integers(min: 1)',
      );
    });

    test('too many cases rejected by where names its draw', () async {
      expect(
        await _health((t) {
          t.draw(integers(min: 0, max: 9).where((n) => n > 100), label: 'n');
        }),
        'Too many cases were rejected: 51 rejected, 0 valid.\n'
        'Most were rejected by `.where` on `n` (51 of 51).\n'
        'Use a bounded generator, e.g. integers(min: 1), instead of .where '
        'or assume:\n'
        '    integers(min: 1)',
      );
    });

    test('the source that rejected the most cases is the one named', () async {
      final message = await _health((t) {
        final n = t.draw(integers(min: 0, max: 3), label: 'n');
        if (n == 0) _rejectEverything(t);
        t.draw(integers(min: 0, max: 9).where((n) => n > 100), label: 'm');
      });
      expect(message, contains('Most were rejected by `.where` on `m` ('));
    });

    test('too many cases that overrun names the largest draw', () async {
      expect(
        await _health((t) {
          t.draw(lists(integers(min: 0, max: 0), minLength: 9000), label: 'xs');
        }),
        'Too many cases made more than 8192 choices: 10 of 10 overran.\n'
        'The largest draw is labelled `xs`. Give that generator a bound, '
        'such as maxLength:\n'
        "    t.draw(lists(integers(), maxLength: 3), label: 'xs');",
      );
    });

    test('the JSON record carries the health-check message', () async {
      final lines = await _printed(() async {
        await expectLater(
          runProperty(
            description: 'rejected',
            declarer: 'property',
            settings: const Settings(seed: 1),
            overrides: _json,
            body: _rejectEverything,
          ),
          throwsA(isA<HealthCheckFailure>()),
        );
      });
      expect(lines, hasLength(1));
      expect(
        lines.single,
        contains('"status":"healthCheck"'),
      );
      expect(
        lines.single,
        contains(r'"healthCheck":{"message":"Too many cases were rejected: '
            r'51 rejected, 0 valid.\nMost were rejected by `assume` at '
            r'messages_golden_test.dart:15 (51 of 51).\n'),
      );
    });
  });

  group('note', () {
    test('notes follow the values in the report', () async {
      final failure = await _failure((t) {
        final n = t.draw(integers(min: 0, max: 9), label: 'n');
        t.note('double = ${n * 2}');
        t.note('a long note ${'x' * 600}');
        throw StateError('boom');
      });
      expect(
        failure.message,
        'Bad state: boom\n'
        '\n'
        'Falsified after 1 case, shrunk 1 time.\n'
        '  n = 0\n'
        '  note: double = 0\n'
        '  note: a long note ${'x' * 488}… (112 more characters)\n'
        "Reproduce: add reproduce: 'sheriff1:AAA' to property('golden')",
      );
    });

    test('notes come from the reported case, in full in the JSON', () async {
      final lines = await _printed(() async {
        await expectLater(
          runProperty(
            description: 'golden',
            declarer: 'property',
            settings: const Settings(seed: 1),
            overrides: _json,
            body: (t) {
              final n = t.draw(integers(min: 0, max: 1000), label: 'n');
              t.note('n is $n');
              if (n > 10) throw StateError('too big');
            },
          ),
          throwsA(isA<PropertyFailure>()),
        );
      });
      expect(lines.single, contains('"notes":["n is 11"]'));
    });

    test('a passing property prints nothing, notes included', () async {
      final lines = await _printed(
        () => runProperty(
          description: 'quiet',
          declarer: 'property',
          settings: const Settings(seed: 1),
          overrides: _quiet,
          body: (t) => t.note('only for a failure'),
        ),
      );
      expect(lines, isEmpty);
    });
  });
}

/// The message of the health check [body] fails.
Future<String> _health(FutureOr<void> Function(TestCase t) body) async {
  try {
    await runProperty(
      description: 'golden',
      declarer: 'property',
      settings: const Settings(seed: 1),
      overrides: _quiet,
      body: body,
    );
  } on HealthCheckFailure catch (e) {
    return e.message!;
  }
  fail('expected a HealthCheckFailure');
}

/// The failure [body] gives.
Future<PropertyFailure> _failure(
    FutureOr<void> Function(TestCase t) body) async {
  try {
    await runProperty(
      description: 'golden',
      declarer: 'property',
      settings: const Settings(seed: 1),
      overrides: _quiet,
      body: body,
    );
  } on PropertyFailure catch (e) {
    return e;
  }
  fail('expected a PropertyFailure');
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
