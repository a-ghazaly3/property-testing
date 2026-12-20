import 'dart:io';

import 'package:deputy/src/verify/diagnostics.dart';
import 'package:deputy/src/verify/record.dart';
import 'package:deputy/src/verify/test_events.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The recorded streams (see `test/fixtures/verify/README.md`).
String _stream(String name) => File(
  p.join('test', 'fixtures', 'verify', '$name.jsonl'),
).readAsStringSync();

TestRunReport _parse(String name, {String root = '/home/me/cart'}) =>
    parseTestEvents(_stream(name), packageRoot: root);

void main() {
  group('the recorded failing run of the prepared cart properties', () {
    late TestRunReport report;
    setUp(() => report = _parse('failing'));

    test('finished, lists four failed properties, and no load error', () {
      expect(report.finished, isTrue);
      expect(report.success, isFalse);
      expect(report.loadErrors, isEmpty);
      expect(report.tests, hasLength(4));
      expect(report.tests.every((t) => t.isProperty), isTrue);
      expect(
        report.tests.map((t) => t.status),
        everyElement(TestStatus.failed),
      );
    });

    test('finds each property in its file, through root_url', () {
      final where = {
        for (final t in report.tests) t.name: '${t.file}:${t.line}',
      };
      expect(where, {
        'Counter add and reset match a plain running sum':
            'properties/counter_test.dart:47',
        'encode and decode decode undoes encode':
            'properties/codec_test.dart:10',
        'applyPromo a promotion never raises the total above the subtotal':
            'properties/cart_test.dart:21',
        'applyDiscount a discount never raises the amount to pay':
            'properties/discount_test.dart:10',
      });
    });

    test('reads the stateful counter: no counterexample, 12 steps', () {
      final counter = report.tests.singleWhere(
        (t) => t.file == 'properties/counter_test.dart',
      );
      final record = counter.record!;
      expect(record.kind, 'stateful');
      expect(record.property, 'add and reset match a plain running sum');
      final failure = record.failure!;
      expect(failure.counterexample, isEmpty);
      expect(failure.steps, [
        'add(by: 1)',
        for (var i = 0; i < 10; i++) 'add(by: 10)',
        'reset()',
      ]);
      expect(
        failure.stepFailure,
        "invariant 'count matches model' failed after step 12",
      );
      expect(failure.shrinks, 88);
      expect(failure.reproduce, startsWith('sheriff1:'));
    });

    test('reads a forAll counterexample with its labels', () {
      final discount = report.tests.singleWhere(
        (t) => t.file == 'properties/discount_test.dart',
      );
      final failure = discount.record!.failure!;
      expect(failure.counterexample, [
        (label: 'discount', value: '1'),
        (label: 'subtotal', value: '-9223372036854775808'),
      ]);
      expect(failure.steps, isNull);
      expect(failure.stepFailure, isNull);
      expect(failure.errorType, 'TestFailure');
      expect(failure.reproduce, 'sheriff1:AAIA____________AQ');
      expect(discount.record!.seed, '00000396');
    });
  });

  test('a passing run lists its properties, and a plain test', () {
    final report = _parse('passing');
    expect(report.success, isTrue);
    expect(report.loadErrors, isEmpty);
    expect(
      [for (final t in report.tests) (t.name, t.file, t.line)],
      [
        (
          'encode the encoded list is as long as the input',
          'test/sheriff/passing_test.dart',
          7,
        ),
        (
          'encode encoding twice gives the same list',
          'test/sheriff/passing_test.dart',
          16,
        ),
        // A plain test has no root_url: its first frame is in the suite file.
        (
          'an empty list encodes to an empty list',
          'test/sheriff/passing_test.dart',
          26,
        ),
      ],
    );
    expect(report.tests.map((t) => t.status), everyElement(TestStatus.passed));
    expect(report.tests.map((t) => t.isProperty), [true, true, false]);
    expect(report.tests.first.record!.verdict, 'tested');
    expect(
      report.tests.first.record!.wording,
      startsWith('held on 100 random cases (seed 00000396).'),
    );
  });

  test('a compile error is a load error, not a failed test', () {
    final report = _parse('compile_error');
    expect(report.tests, isEmpty);
    expect(report.loadErrors, hasLength(1));
    expect(
      report.loadErrors.single.file,
      'test/sheriff/compile_error_test.dart',
    );
    expect(
      report.loadErrors.single.message,
      contains(
        "Error: A value of type 'Uint8List' can't be assigned to a variable "
        "of type 'int'.",
      ),
    );
  });

  test('a main that throws is a load error', () {
    final report = _parse('load_error');
    expect(report.tests, isEmpty);
    expect(report.loadErrors.single.file, 'test/sheriff/load_error_test.dart');
    expect(
      report.loadErrors.single.message,
      contains('integers(min: 63, max: 0): min is greater than max.'),
    );
  });

  test('a mixed run keeps load errors and failures apart', () {
    final report = _parse('mixed');
    expect(report.loadErrors.map((e) => e.file), [
      'test/sheriff/compile_error_test.dart',
    ]);
    expect(
      {for (final t in report.tests) t.name: t.status},
      {
        'encode the encoded list is as long as the input': TestStatus.passed,
        'encode encoding twice gives the same list': TestStatus.passed,
        'an empty list encodes to an empty list': TestStatus.passed,
        'encode and decode decode undoes encode': TestStatus.failed,
      },
    );
  });

  test('a flutter run: absolute suite paths, and a load error', () {
    final report = _parse('flutter_mixed', root: '/home/me/fl_app');
    expect(report.loadErrors.map((e) => e.file), [
      'test/sheriff/a_test.dart',
      'test/sheriff/b_test.dart',
    ]);
    expect(
      report.loadErrors.last.message,
      contains("A value of type 'String' can't be assigned"),
    );
    expect(
      [for (final t in report.tests) (t.name, t.file, t.line, t.status)],
      [
        ('twice is even', 'test/sheriff/a_test.dart', 6, TestStatus.passed),
        ('twice is positive', 'test/sheriff/a_test.dart', 9, TestStatus.failed),
      ],
    );
    expect(report.tests.last.record!.failure!.counterexample, [
      (label: 'x', value: '-1'),
    ]);
  });

  test('an error after a test completed fails it, property or not', () {
    final report = _parse('late');
    expect(report.success, isFalse);
    expect(
      {for (final t in report.tests) t.name: t.status},
      {
        'encoding is deterministic, and leaves an error behind':
            TestStatus.failed,
        'a plain test that throws after it completes': TestStatus.failed,
        'a slow test, so the late errors arrive': TestStatus.passed,
      },
    );
    final property = report.tests.first;
    expect(property.record!.status, 'passed');
    expect(property.errors.first, 'Bad state: late from the property');
    expect(
      property.errors.last,
      startsWith('This test failed after it had already completed.'),
    );
  });

  test('a stream cut short lists the tests that did not finish', () {
    final lines = _stream('failing').split('\n');
    final cut = lines
        .takeWhile((l) => !l.contains('"testID":13,"result"'))
        .join('\n');
    final report = parseTestEvents(cut, packageRoot: '/home/me/cart');
    expect(report.finished, isFalse);
    expect(report.unfinished.map((t) => t.name), [
      'Counter add and reset match a plain running sum',
      'encode and decode decode undoes encode',
      'applyPromo a promotion never raises the total above the subtotal',
    ]);
  });

  test('skips lines that are not events, and unknown keys and types', () {
    final report = parseTestEvents(
      [
        'Resolving dependencies...',
        '{"suite":{"id":0,"path":"test/a_test.dart","new":1},"type":"suite"}',
        '{"type":"somethingNew","x":1}',
        '{"test":{"id":4,"name":"a","suiteID":0,"groupIDs":[2],'
            '"line":3,"url":"file:///p/test/a_test.dart"},"type":"testStart"}',
        '{"testID":4,"messageType":"print","message":"not a record",'
            '"type":"print"}',
        '{"testID":4,"result":"success","hidden":false,"type":"testDone"}',
        '[1, 2]',
        '{"success":true,"type":"done"}',
      ].join('\n'),
      packageRoot: '/p',
    );
    expect(report.finished, isTrue);
    expect(report.tests.single.file, 'test/a_test.dart');
    expect(report.tests.single.line, 3);
    expect(report.tests.single.record, isNull);
  });

  group('a SHERIFF/1 record', () {
    test('ignores unknown keys, and reads a wrong type as null', () {
      final record = SheriffRecord.tryParse(
        'SHERIFF/1 {"schema":1,"property":"p","kind":"forAll",'
        '"status":"failed","future":{"x":1},"evidence":{"cases":"many"},'
        '"failure":{"error":"e","counterexample":[{"label":"x","value":"1"},'
        '{"label":2}],"steps":null,"shrinks":3}}',
      )!;
      expect(record.property, 'p');
      expect(record.cases, isNull);
      expect(record.failure!.counterexample, [(label: 'x', value: '1')]);
      expect(record.failure!.steps, isNull);
      expect(record.failure!.shrinks, 3);
      expect(record.failure!.reproduce, isNull);
    });

    test('is null for other printed lines', () {
      expect(SheriffRecord.tryParse('hello'), isNull);
      expect(SheriffRecord.tryParse('SHERIFF/1 {not json'), isNull);
      expect(SheriffRecord.tryParse('SHERIFF/1 [1]'), isNull);
    });
  });

  group('analyzer output', () {
    test('machine format, with escaped bars', () {
      final diagnostics = parseMachineDiagnostics(
        'ERROR|COMPILE_TIME_ERROR|INVALID_ASSIGNMENT|/p/test/a_test.dart|11|28'
        "|10|A value of type 'Uint8List' can't be assigned to a variable of "
        "type 'int'.\n"
        r'WARNING|STATIC_WARNING|UNUSED_IMPORT|/p/test/b_test.dart|1|8|5|a \| b'
        '\nAnalyzing...\n',
        packageRoot: '/p',
      );
      expect(diagnostics.map((d) => d.toString()), [
        "test/a_test.dart:11:28: A value of type 'Uint8List' can't be "
            "assigned to a variable of type 'int'. (invalid_assignment)",
        'test/b_test.dart:1:8: a | b (unused_import)',
      ]);
      expect(diagnostics.map((d) => d.isError), [true, false]);
    });

    test("flutter analyze's text", () {
      final diagnostics = parseFlutterDiagnostics(
        'Analyzing 1 item...\n\n'
        "  error • A value of type 'String' can't be assigned to a variable "
        "of type 'int' • test/sheriff/b_test.dart:6:19 • invalid_assignment\n"
        '   info • Unused import • test/sheriff/a_test.dart:1:8 • '
        'unused_import\n\n'
        '2 issues found. (ran in 1.5s)\n',
        packageRoot: '/home/me/fl_app',
      );
      expect(diagnostics.map((d) => d.toString()), [
        "test/sheriff/b_test.dart:6:19: A value of type 'String' can't be "
            "assigned to a variable of type 'int' (invalid_assignment)",
        'test/sheriff/a_test.dart:1:8: Unused import (unused_import)',
      ]);
      expect(diagnostics.first.isError, isTrue);
    });
  });
}
