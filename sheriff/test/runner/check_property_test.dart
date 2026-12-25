// checkProperty and Generator.example (0.2, P3, spec §2.1 and §2.4).
import 'dart:async';

import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  group('checkProperty', () {
    test('passes inside a test, and runs every case', () async {
      var cases = 0;
      await checkProperty('counts', (t) {
        t.draw(integers(), label: 'n');
        cases++;
      }, settings: const Settings(runs: 37, seed: 1));
      expect(cases, 37);
    });

    test('fails with a shrunk counterexample and its own reproduce line',
        () async {
      await expectLater(
        checkProperty('small', (t) {
          final n = t.draw(integers(min: 0, max: 1000), label: 'n');
          expect(n, lessThan(10));
        }, settings: const Settings(seed: 1)),
        throwsA(isA<PropertyFailure>()
            .having((f) => f.message, 'message', contains('n = 10'))
            .having((f) => f.message, 'message',
                contains("to checkProperty('small')"))),
      );
    });

    test('replays a reproduce string', () async {
      late String line;
      try {
        await checkProperty('big', (t) {
          final n = t.draw(integers(min: 0, max: 1000), label: 'n');
          expect(n, lessThan(500));
        }, settings: const Settings(seed: 3));
        fail('did not fail');
      } on PropertyFailure catch (failure) {
        line = RegExp(r"reproduce: '([^']+)'")
            .firstMatch(failure.message!)!
            .group(1)!;
      }
      final seen = <int>[];
      await expectLater(
        checkProperty('big', (t) {
          final n = t.draw(integers(min: 0, max: 1000), label: 'n');
          seen.add(n);
          expect(n, lessThan(500));
        },
            reproduce: line,
            settings: const Settings(phases: [Phase.reproduce])),
        throwsA(isA<PropertyFailure>()),
      );
      expect(seen, [500]);
    });

    test('awaits an async body', () async {
      var finished = 0;
      await checkProperty('async', (t) async {
        await Future<void>.delayed(Duration.zero);
        t.draw(booleans(), label: 'b');
        finished++;
      }, settings: const Settings(runs: 5, seed: 1));
      expect(finished, 5);
    });

    test('inside a property body is a misuse error', () async {
      await expectLater(
        checkProperty('outer', (t) async {
          await checkProperty('inner', (t) {});
        }, settings: const Settings(runs: 1, seed: 1)),
        throwsA(isA<ArgumentError>().having(
            (e) => e.message, 'message', contains('inside another property'))),
      );
    });
  });

  group('example', () {
    test('the same seed gives the same value', () {
      final g = lists(integers(min: 0, max: 99), maxLength: 6);
      expect(g.example(seed: 7), g.example(seed: 7));
    });

    test('calls in a row differ', () {
      final g = integers();
      final values = {for (var i = 0; i < 20; i++) g.example()};
      expect(values.length, greaterThan(10));
    });

    test('stays inside the bounds', () {
      for (var seed = 0; seed < 100; seed++) {
        expect(integers(min: 3, max: 9).example(seed: seed),
            inInclusiveRange(3, 9));
      }
    });

    test('draws again when where rejects, and gives up after 100', () {
      final odd = integers(min: 0, max: 9).where((n) => n.isOdd);
      for (var seed = 0; seed < 20; seed++) {
        expect(odd.example(seed: seed).isOdd, isTrue);
      }
      expect(() => integers().where((_) => false).example(seed: 1),
          throwsA(isA<StateError>()));
    });

    test('inside a property body is a misuse error', () async {
      await expectLater(
        checkProperty('outer', (t) => integers().example(),
            settings: const Settings(runs: 1, seed: 1)),
        throwsA(isA<ArgumentError>()
            .having((e) => e.message, 'message', contains('t.draw('))),
      );
    });
  });
}
