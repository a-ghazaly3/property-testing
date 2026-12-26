// Laws and the top-level assume (A13), and stateful exhaustive search (A14):
// 0.2, P7.
import 'dart:async';
import 'dart:convert';

import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:sheriff/src/stateful/stateful.dart';
import 'package:test/test.dart';

final class Counter {
  Counter({this.buggy = false});
  final bool buggy;
  int value = 0;
  void add(int by) => value += by;
  void reset() {
    if (!buggy || value <= 10) value = 0;
  }
}

final class CounterModel {
  int value = 0;
  @override
  String toString() => 'value $value';
}

final class PlainModel {
  int value = 0;
}

final class CounterBehaviour extends Behaviour<CounterModel, Counter> {
  CounterBehaviour({this.buggy = false, this.unbounded = false});
  final bool buggy;
  final bool unbounded;

  @override
  Harness<Counter> get harness => Harness(create: () => Counter(buggy: buggy));

  @override
  CounterModel initial() => CounterModel();

  @override
  List<Action<CounterModel, Counter>> get actions => [
        action('add',
            args: (t) => t.draw(
                unbounded ? integers(min: 1) : integers(min: 1, max: 3),
                label: 'by'),
            run: (sut, by) => sut.add(by),
            update: (model, by) => model.value += by),
        action('reset',
            run: (sut, _) => sut.reset(),
            update: (model, _) => model.value = 0),
      ];

  @override
  List<Invariant<CounterModel, Counter>> get properties => [
        Invariant('value matches model',
            (model, sut) => expect(sut.value, model.value)),
      ];
}

final class PlainBehaviour extends Behaviour<PlainModel, Counter> {
  @override
  Harness<Counter> get harness => Harness(create: Counter.new);

  @override
  PlainModel initial() => PlainModel();

  @override
  List<Action<PlainModel, Counter>> get actions => [
        action('add one',
            run: (sut, _) => sut.add(1), update: (model, _) => model.value++),
      ];

  @override
  List<Invariant<PlainModel, Counter>> get properties => [
        Invariant('value matches model',
            (model, sut) => expect(sut.value, model.value)),
      ];
}

void main() {
  group('laws', () {
    test('a false law fails with "law returned false", shrunk', () async {
      final failure = await failure_(() => runProperty(
            description: 'clamp',
            declarer: 'law1',
            settings: const Settings(seed: 1),
            overrides: const SheriffOverrides(),
            body: (t) {
              final n = t.draw(integers(min: -1000, max: 1000), label: 'n');
              if (!(n.clamp(0, 99) == n)) {
                throw TestFailure('law returned false');
              }
            },
          ));
      expect(failure.message, startsWith('law returned false'));
      expect(failure.message, contains('n = 100'));
    });

    test('assume rejects the case, outside a TestCase', () async {
      var kept = 0;
      await runProperty(
        description: 'evens',
        declarer: 'law1',
        settings: const Settings(seed: 1, runs: 20),
        overrides: const SheriffOverrides(),
        body: (t) {
          final n = t.draw(integers(min: 0, max: 9), label: 'n');
          assume(n.isEven);
          expect(n.isEven, isTrue);
          kept++;
        },
      );
      expect(kept, 20);
    });

    test('assume outside a property is a StateError', () {
      expect(() => assume(true), throwsStateError);
    });
  });

  group('swarm testing', () {
    test('each case turns a random subset of the actions off', () async {
      final behaviour = FourActions();
      await runStateful(
        description: 'four',
        behaviour: behaviour,
        settings: const Settings(seed: 1, runs: 100, maxSteps: 40),
        overrides: const SheriffOverrides(),
      );
      // Without swarm testing, 40 steps over 4 actions nearly always run
      // all 4. With it, most cases run a strict subset.
      final partial = behaviour.ran.where((r) => r.length < 4).length;
      expect(partial, greaterThan(30));
      expect(behaviour.ran.where((r) => r.length == 4), isNotEmpty);
    });

    test('shrinking still finds the shortest sequence', () async {
      final failure = await failure_(() => runStateful(
            description: 'buggy counter',
            behaviour: CounterBehaviour(buggy: true),
            settings: const Settings(seed: 3, runs: 500, maxSteps: 30),
            overrides: const SheriffOverrides(),
          ));
      // 11 is the least value over 10: add(3) four times reaches 12 at the
      // fewest steps, then reset.
      expect(failure.message, contains('5. reset()'));
      expect(failure.message, isNot(contains('6. ')));
    });
  });

  group('stateful exhaustive', () {
    test('the counter is searched exhaustively within 5 steps', () async {
      final record = await recordOf(() => runStateful(
            description: 'counter',
            behaviour: CounterBehaviour(),
            settings: const Settings(seed: 1),
            exhaustive: const Exhaustive(maxSteps: 5),
            overrides: const SheriffOverrides(reportJson: true),
          ));
      expect(record['verdict'], 'exhaustive');
      // Values 0 to 15 are reachable in 5 steps of add(1–3) and reset.
      expect(
          record['wording'],
          'held in every reachable state within 5 steps (16 states, merged by '
          'model).');
      final exhaustive = (record['evidence'] as Map)['exhaustive'] as Map;
      expect(exhaustive['complete'], isTrue);
      expect(exhaustive['statesMerged'], isTrue);
    });

    test('merging prunes most sequences', () async {
      final merged = await explored(mergeStates: true);
      final all = await explored(mergeStates: false);
      // 1 + 4 + 4² + … + 4⁵ sequences without merging.
      expect(all, 1365);
      expect(merged, lessThan(all ~/ 3));
    });

    test('a bug within reach is found and shrunk', () async {
      final failure = await failure_(() => runStateful(
            description: 'buggy counter',
            behaviour: CounterBehaviour(buggy: true),
            settings: const Settings(seed: 1),
            exhaustive: const Exhaustive(maxSteps: 5),
            overrides: const SheriffOverrides(),
          ));
      expect(failure.message, contains('5. reset()'));
      expect(failure.message,
          contains("invariant 'value matches model' failed after step 5"));
    });

    test('a model without its own toString is searched without merging',
        () async {
      final record = await recordOf(() => runStateful(
            description: 'plain',
            behaviour: PlainBehaviour(),
            settings: const Settings(seed: 1),
            exhaustive: const Exhaustive(maxSteps: 3),
            overrides: const SheriffOverrides(reportJson: true),
          ));
      expect(record['wording'],
          'held in every reachable state within 3 steps (4 action sequences).');
      expect(((record['evidence'] as Map)['exhaustive'] as Map)['statesMerged'],
          isFalse);
    });

    test('an unbounded action argument fails the unbounded health check',
        () async {
      await expectLater(
        runStateful(
          description: 'unbounded',
          behaviour: CounterBehaviour(unbounded: true),
          settings: const Settings(seed: 1),
          exhaustive: const Exhaustive(maxSteps: 3),
          overrides: const SheriffOverrides(),
        ),
        throwsA(isA<HealthCheckFailure>().having((f) => f.message, 'message',
            contains('label `by`: give `min` and `max`'))),
      );
    });
  });
}

final class FourActions extends Behaviour<PlainModel, List<String>> {
  final List<Set<String>> ran = [];

  @override
  Harness<List<String>> get harness => Harness(
        create: () => <String>[],
        dispose: (log) => ran.add(log.toSet()),
      );

  @override
  PlainModel initial() => PlainModel();

  @override
  List<Action<PlainModel, List<String>>> get actions => [
        for (final name in ['a', 'b', 'c', 'd'])
          action(name, run: (log, _) => log.add(name)),
      ];

  @override
  List<Invariant<PlainModel, List<String>>> get properties => const [];
}

Future<int> explored({required bool mergeStates}) async {
  final record = await recordOf(() => runStateful(
        description: 'counter',
        behaviour: CounterBehaviour(),
        settings: const Settings(seed: 1),
        exhaustive: Exhaustive(maxSteps: 5, mergeStates: mergeStates),
        overrides: const SheriffOverrides(reportJson: true),
      ));
  return ((record['evidence'] as Map)['exhaustive'] as Map)['explored'] as int;
}

Future<Map<String, Object?>> recordOf(Future<void> Function() run) async {
  final lines = <String>[];
  await runZoned(
    run,
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => lines.add(line),
    ),
  );
  final line = lines.singleWhere((l) => l.startsWith('SHERIFF/1 '));
  return jsonDecode(line.substring('SHERIFF/1 '.length))
      as Map<String, Object?>;
}

Future<PropertyFailure> failure_(Future<void> Function() run) async {
  try {
    await run();
  } on PropertyFailure catch (failure) {
    return failure;
  }
  fail('did not fail');
}
