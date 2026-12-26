import 'dart:async';
import 'dart:convert';

import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/core/choice.dart';
import 'package:sheriff/src/gen/misuse.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/report/reproduce.dart';
import 'package:sheriff/src/runner/health.dart' show overrunFailure;
import 'package:sheriff/src/runner/runner.dart' show runProperty;
import 'package:sheriff/src/stateful/stateful.dart' show runStateful;
import 'package:test/test.dart';

const SheriffOverrides _quiet = SheriffOverrides();

void main() {
  group('the counter with a buggy reset (spec §8, §9)', () {
    // Eleven adds of at most 10 are the fewest that pass 100, and a reset
    // after them is ignored. The shortlex-smallest such sequence puts the
    // smallest add first.
    final shortest = [
      '  1. add(by: 1)',
      for (var step = 2; step <= 11; step++) '  $step. add(by: 10)',
      '  12. reset()',
      "  invariant 'value matches model' failed after step 12",
    ];

    test('fails and shrinks to the shortest step sequence', () async {
      final failure = await _fail(_CounterBehaviour(), seed: 1);
      final message = failure.message!;
      expect(message, startsWith('Expected: <0>\n  Actual: <101>\n'));
      expect(message, contains('Falsified after '));
      expect(_reportLines(message), shortest);
      expect(
        message,
        matches(RegExp(r"Reproduce: add reproduce: 'sheriff1:[A-Za-z0-9_-]+' "
            r"to stateful\('counter matches its model'\)$")),
      );
    });

    test('shrinks to the same sequence from any seed', () async {
      for (final seed in [0, 2, 3, 0xDEADBEEF]) {
        final failure = await _fail(_CounterBehaviour(), seed: seed);
        expect(_reportLines(failure.message!), shortest, reason: 'seed $seed');
      }
    });

    test('a reproduce string replays the same failure, once', () async {
      final failure = await _fail(_CounterBehaviour(), seed: 7);
      final message = failure.message!;
      final reproduce = _reproduceOf(message);

      final behaviour = _CounterBehaviour();
      final replayed = await _fail(behaviour, reproduce: reproduce);
      expect(behaviour.created, 1);
      expect(
        replayed.message,
        contains('Falsified after 1 case, shrunk 0 times.\n'),
      );
      expect(_reportLines(replayed.message!), _reportLines(message));
      expect(_reproduceOf(replayed.message!), reproduce);
    });

    test('a postcondition failure names the step', () async {
      final failure = await _fail(_CounterBehaviour(checkReset: true), seed: 1);
      final lines = _reportLines(failure.message!);
      expect(lines, hasLength(13));
      expect(lines[11], '  12. reset()');
      expect(lines.last, '  postcondition of reset failed at step 12');
    });
  });

  group('preconditions', () {
    test('hold during generation, replay and shrinking', () async {
      final behaviour = _StackBehaviour();
      final failure = await _fail(behaviour, seed: 3);
      expect(behaviour.disabledRuns, 0);
      expect(behaviour.created, greaterThan(100));
      // The planted bug: popping from a stack of three gives the bottom.
      expect(_reportLines(failure.message!), [
        '  1. push(x: 0)',
        '  2. push(x: 0)',
        '  3. push(x: 1)',
        '  4. pop()',
        '  postcondition of pop failed at step 4',
      ]);

      final replay = _StackBehaviour();
      await _fail(replay, reproduce: _reproduceOf(failure.message!));
      expect(replay.disabledRuns, 0);
    });

    test('an index that names a disabled action picks an enabled one',
        () async {
      // Step 1 asks for the second action, pop, while the stack is empty.
      // Only push is enabled, so the index is clamped to it.
      final behaviour = _StackBehaviour();
      await runStateful(
        description: 'clamped',
        behaviour: behaviour,
        overrides: _quiet,
        reproduce: encodeReproduce(const [
          BooleanChoice(true),
          IntegerChoice(1),
          IntegerChoice(5),
          BooleanChoice(true),
          IntegerChoice(1),
        ]),
      );
      expect(behaviour.disabledRuns, 0);
      expect(behaviour.ran, ['push(5)', 'pop']);
    });

    test('shrinking keeps the check that failed, not just the error type',
        () async {
      // Both invariants throw StateError. From `a, a, a`, turning one `a`
      // into a `b` (the simpler index) gives a shorter case that fails
      // 'a and b' instead. The shrinker must not take it.
      for (final seed in _threeAFirst) {
        final behaviour = _TwoChecks();
        final failure = await _fail(behaviour, seed: seed, description: 'two');
        expect(behaviour.failed.first, 'three a', reason: 'seed $seed');
        expect(
          _reportLines(failure.message!).last,
          "  invariant 'three a' failed after step 3",
          reason: 'seed $seed',
        );
      }
    });

    test('a misuse in a shrink candidate rejects it, and keeps the failure',
        () async {
      // Once the first failure is found, every case that leaves its steps
      // gets stuck with no enabled action. Shrink candidates do, and their
      // misuse must not replace the failure the generated case found.
      final behaviour = _StuckWhenShrunk();
      final failure = await _fail(behaviour, seed: 1);
      expect(behaviour.original, isNotNull);
      expect(behaviour.stuck, greaterThan(0));
      expect(
        _reportLines(failure.message!).last,
        startsWith("  invariant 'small' failed after step "),
      );
    });

    test('no enabled action is a misuse that shows the model', () async {
      await expectLater(
        runStateful(
          description: 'stuck',
          behaviour: _StuckBehaviour(),
          settings: const Settings(seed: 1, runs: 5),
          overrides: _quiet,
        ),
        throwsA(isA<MisuseError>().having(
          (e) => '${e.message}',
          'message',
          allOf(
            contains('No action is enabled at step 4'),
            contains("('fill')"),
            contains('for the model 3 items.'),
            contains("action('check', run: (sut, _) => null)"),
          ),
        )),
      );
    });
  });

  group('pools', () {
    test('pass values between steps, and the report names them', () async {
      final failure = await _fail(_StoreBehaviour(), seed: 1);
      expect(_reportLines(failure.message!), [
        '  1. add(name: a)',
        '  2. add(name: a)',
        '  3. add(name: a)',
        '  4. remove(id: 0)',
        "  invariant 'size matches model' failed after step 4",
      ]);
    });

    test('are empty at the start of every case, listed or not', () async {
      final behaviour = _StoreBehaviour(listPools: false, buggy: false);
      await runStateful(
        description: 'pools start empty',
        behaviour: behaviour,
        settings: const Settings(seed: 1, runs: 40),
        overrides: _quiet,
      );
      expect(behaviour.cases, 40);
      expect(behaviour.nonEmptyAtStart, 0);
      expect(behaviour.lookups, greaterThan(0));
      expect(behaviour.removes, greaterThan(0));
    });

    test('draw reuses a value and consume removes it', () async {
      // The model tracks which ids are live. A consumed id that came back,
      // or a drawn id that had been consumed, fails its postcondition.
      await runStateful(
        description: 'pool semantics',
        behaviour: _StoreBehaviour(buggy: false),
        settings: const Settings(seed: 2, runs: 60),
        overrides: _quiet,
      );
    });

    test('a drawn value stays in the pool, and a consumed one leaves it',
        () async {
      final ids = Pool<int>('ids');
      await runProperty(
        description: 'pool semantics, directly',
        declarer: 'property',
        settings: const Settings(seed: 1, runs: 1),
        overrides: _quiet,
        body: (t) {
          ids.add(7);
          expect(t.draw(ids.draw(), label: 'first'), 7);
          expect(t.draw(ids.draw(), label: 'again'), 7);
          expect(ids.isEmpty, isFalse);
          expect(t.draw(ids.consume(), label: 'taken'), 7);
          expect(ids.isEmpty, isTrue);
        },
      );
    });

    test('drawing from an empty pool is a misuse with the fix', () async {
      await expectLater(
        runStateful(
          description: 'empty pool',
          behaviour: _StoreBehaviour(guardLookup: false),
          settings: const Settings(seed: 1, runs: 20),
          overrides: _quiet,
        ),
        throwsA(isA<MisuseError>().having(
          (e) => '${e.message}',
          'message',
          allOf(
            contains("Action 'lookup' drew from the pool 'ids' with draw()"),
            contains('precondition: (_) => !ids.isEmpty'),
          ),
        )),
      );
    });
  });

  group('the harness', () {
    test('disposes of every SUT it creates, whatever happens', () async {
      final outcomes = <String, _Harnessed>{
        'pass': _Harnessed(),
        'throw in run': _Harnessed(failAt: _FailAt.run),
        'invariant': _Harnessed(failAt: _FailAt.invariant),
        'postcondition': _Harnessed(failAt: _FailAt.postcondition),
        'reject in args': _Harnessed(rejectSome: true),
        'misuse': _Harnessed(failAt: _FailAt.misuse),
      };
      for (final MapEntry(key: name, value: behaviour) in outcomes.entries) {
        try {
          await runStateful(
            description: name,
            behaviour: behaviour,
            settings: const Settings(seed: 1, runs: 30),
            overrides: _quiet,
          );
        } on PropertyFailure {
          // Expected for the failing ones.
        } on MisuseError {
          // Expected for the misuse.
        } on HealthCheckFailure {
          // Possible when many cases are rejected.
        }
        expect(behaviour.created, greaterThan(0), reason: name);
        expect(behaviour.disposed, behaviour.created, reason: name);
      }
    });

    test('each failure says how the step failed', () async {
      Future<String> last(_FailAt at) async =>
          _reportLines((await _fail(_Harnessed(failAt: at), seed: 1)).message!)
              .last;

      expect(await last(_FailAt.run), '  poke threw at step 3');
      expect(await last(_FailAt.update), '  update of poke threw at step 3');
      expect(
        await last(_FailAt.postcondition),
        '  postcondition of poke failed at step 3',
      );
      expect(
        await last(_FailAt.invariant),
        "  invariant 'pokes match' failed after step 3",
      );
      expect(await last(_FailAt.dispose), '  harness dispose threw');
    });

    test('an async update and postcondition are awaited', () async {
      // If update weren't awaited, the invariant would see the old count.
      await runStateful(
        description: 'async update',
        behaviour: _AsyncChecks(),
        settings: const Settings(seed: 1, runs: 5, maxSteps: 10),
        overrides: _quiet,
      );
      // An async postcondition that throws fails the property at its step.
      final failure =
          await _fail(_AsyncChecks(failPostconditionAt: 2), seed: 1);
      expect(_reportLines(failure.message!), [
        '  1. inc()',
        '  2. inc()',
        '  postcondition of inc failed at step 2',
      ]);
    });

    test('a failure before the first step lists no steps', () async {
      final initial = await _fail(_Harnessed(failAt: _FailAt.initialInvariant));
      expect(_reportLines(initial.message!), [
        "  invariant 'pokes match' failed before any step",
      ]);
      final create = await _fail(_Harnessed(failAt: _FailAt.create));
      expect(_reportLines(create.message!), ['  harness create threw']);

      final throwing = _Harnessed(failAt: _FailAt.initial);
      final noModel = await _fail(throwing);
      expect(_reportLines(noModel.message!), ['  initial() threw']);
      expect(throwing.created, greaterThan(0));
      expect(throwing.disposed, throwing.created);
    });

    test(
        'a behaviour that implements Behaviour, instead of extending it, '
        'runs', () async {
      final behaviour = _Implemented();
      await runStateful(
        description: 'implemented',
        behaviour: behaviour,
        settings: const Settings(seed: 1, runs: 10),
        overrides: _quiet,
      );
      expect(behaviour.disposed, 10);
      // The same through a reference with wider type arguments.
      final Behaviour<Object?, Object?> wide = _Implemented();
      await runStateful(
        description: 'implemented, wide',
        behaviour: wide,
        settings: const Settings(seed: 1, runs: 10),
        overrides: _quiet,
      );
    });

    test('a dispose error after a failure keeps the original error', () async {
      final behaviour =
          _Harnessed(failAt: _FailAt.invariant, disposeThrows: true);
      final failure = await _fail(behaviour, seed: 1);
      expect(failure.message, startsWith('Bad state: pokes differ'));
      expect(behaviour.disposed, behaviour.created);
    });
  });

  group('maxSteps', () {
    test('bounds every case', () async {
      final behaviour = _Harnessed();
      await runStateful(
        description: 'bounded',
        behaviour: behaviour,
        settings: const Settings(seed: 1, runs: 50, maxSteps: 3),
        overrides: _quiet,
      );
      expect(behaviour.longest, 3);
    });

    test('decides whether a deep failure is reachable', () async {
      // poke fails on its third call: out of reach with 2 steps.
      await runStateful(
        description: 'too short',
        behaviour: _Harnessed(failAt: _FailAt.run),
        settings: const Settings(seed: 1, runs: 50, maxSteps: 2),
        overrides: _quiet,
      );
      await _fail(_Harnessed(failAt: _FailAt.run), maxSteps: 3);
    });

    test('too many choices names the largest draw, and fewer steps', () async {
      try {
        await runStateful(
          description: 'too large',
          behaviour: _BigArgs(),
          settings: const Settings(seed: 1),
          overrides: _quiet,
        );
        fail('expected a health check');
      } on HealthCheckFailure catch (e) {
        expect(e.message, contains('The largest draw is labelled `names`.'));
        expect(e.message, contains("label: 'names');"));
        expect(e.message, contains('Settings(maxSteps: 25)'));
        expect(e.message, isNot(contains('`step`')));
      }
      expect(
        overrunFailure(overruns: 9, total: 10, label: null, maxSteps: 1),
        'Too many cases made more than 8192 choices: 9 of 10 overran.\n'
        'Run fewer steps in each case (now 1):\n'
        '    Settings(maxSteps: 1)',
      );
    });

    test('below 1 is a misuse', () async {
      await expectLater(
        runStateful(
          description: 'zero',
          behaviour: _Harnessed(),
          settings: const Settings(maxSteps: 0),
          overrides: _quiet,
        ),
        throwsA(isA<MisuseError>().having(
          (e) => '${e.message}',
          'message',
          contains('Settings(maxSteps: 50)'),
        )),
      );
      // A plain property has no steps, so it ignores maxSteps.
      await runProperty(
        description: 'no steps',
        declarer: 'property',
        settings: const Settings(seed: 1, runs: 3, maxSteps: 0),
        overrides: _quiet,
        body: (t) {},
      );
    });

    test('a long failing sequence is cut at 50 steps', () async {
      final failure = await _fail(
        _Harnessed(failAt: _FailAt.deep),
        seed: 1,
        maxSteps: 60,
      );
      final lines = _reportLines(failure.message!);
      expect(lines, hasLength(52));
      expect(lines[49], '  50. poke()');
      expect(lines[50], '… (5 more steps)');
      expect(lines[51], "  invariant 'pokes match' failed after step 55");
    });
  });

  group('output', () {
    test('a passing stateful property prints nothing unless verbose', () async {
      final quiet = await _lines(() => runStateful(
            description: 'quiet',
            behaviour: _Harnessed(),
            settings: const Settings(seed: 1, runs: 10),
            overrides: _quiet,
          ));
      expect(quiet, isEmpty);

      final verbose = await _lines(() => runStateful(
            description: 'verbose',
            behaviour: _Harnessed(),
            settings: const Settings(
              seed: 0x4f2a9c11,
              runs: 100,
              verbosity: Verbosity.verbose,
            ),
            overrides: _quiet,
          ));
      expect(verbose, [
        'held on 100 random action sequences of up to 50 steps '
            '(seed 4f2a9c11). With 95% confidence, fewer than 3.0% of '
            'generated sequences break it.',
      ]);
    });

    test('json mode records the steps and how the last one failed', () async {
      final lines = await _lines(() => runStateful(
            description: 'counter',
            behaviour: _CounterBehaviour(),
            settings: const Settings(seed: 1),
            overrides: const SheriffOverrides(reportJson: true),
          ));
      expect(lines, hasLength(1));
      expect(lines.single, startsWith('SHERIFF/1 '));
      final record = jsonDecode(lines.single.substring('SHERIFF/1 '.length))
          as Map<String, Object?>;
      expect(record['kind'], 'stateful');
      expect(record['status'], 'failed');
      final failure = record['failure']! as Map<String, Object?>;
      expect(failure['counterexample'], isEmpty);
      expect(failure['steps'], [
        'add(by: 1)',
        for (var i = 0; i < 10; i++) 'add(by: 10)',
        'reset()',
      ]);
      expect(
        failure['stepFailure'],
        "invariant 'value matches model' failed after step 12",
      );
      expect(failure['errorType'], 'TestFailure');
    });

    test('a passing json record has the stateful wording', () async {
      final lines = await _lines(() => runStateful(
            description: 'passes',
            behaviour: _Harnessed(),
            settings: const Settings(seed: 0x4f2a9c11, runs: 20, maxSteps: 5),
            overrides: const SheriffOverrides(reportJson: true),
          ));
      final record = jsonDecode(lines.single.substring('SHERIFF/1 '.length))
          as Map<String, Object?>;
      expect(record['kind'], 'stateful');
      expect(record['verdict'], 'tested');
      expect(
        record['wording'],
        'held on 20 random action sequences of up to 5 steps '
        '(seed 4f2a9c11). With 95% confidence, fewer than 15% of '
        'generated sequences break it.',
      );
    });

    test('unlabelled and several arguments are listed in order', () async {
      final failure = await _fail(_ArgsBehaviour(), seed: 1);
      expect(_reportLines(failure.message!), [
        '  1. put(key: a, 0)',
        '  put threw at step 1',
      ]);
    });
  });

  group('misuse', () {
    test('a behaviour without actions', () async {
      await expectLater(
        runStateful(
          description: 'empty',
          behaviour: _NoActions(),
          settings: const Settings(seed: 1, runs: 2),
          overrides: _quiet,
        ),
        throwsA(isA<MisuseError>().having(
          (e) => '${e.message}',
          'message',
          allOf(contains('has no actions'), contains("action('pop'")),
        )),
      );
    });

    test('an action with an empty name, or arguments but no args', () {
      expect(
        () => action<int, int, Object?>('', run: (sut, _) => null),
        throwsA(isA<MisuseError>()),
      );
      expect(
        () => action<int, int, int>('add', run: (sut, by) => null),
        throwsA(isA<MisuseError>().having(
          (e) => '${e.message}',
          'message',
          contains("args: (t) => t.draw(integers(), label: 'x')"),
        )),
      );
    });

    test('a stateful property inside a property', () async {
      await expectLater(
        runStateful(
          description: 'outer',
          behaviour: _Nested(),
          settings: const Settings(seed: 1, runs: 2),
          overrides: _quiet,
        ),
        throwsA(isA<MisuseError>().having(
          (e) => '${e.message}',
          'message',
          contains('top level of main'),
        )),
      );
    });
  });

  // Declared the way a user would, so the test() registration path runs.
  stateful('a stateful property declared at the top level', _Harnessed(),
      settings: const Settings(runs: 20));
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

Future<PropertyFailure> _fail(
  Behaviour<Object?, Object?> behaviour, {
  int seed = 1,
  int runs = 100,
  int maxSteps = 50,
  String? reproduce,
  String description = 'counter matches its model',
}) async {
  try {
    await runStateful(
      description: description,
      behaviour: behaviour,
      settings: Settings(seed: seed, runs: runs, maxSteps: maxSteps),
      overrides: _quiet,
      reproduce: reproduce,
    );
  } on PropertyFailure catch (e) {
    return e;
  }
  fail('expected a PropertyFailure');
}

/// The report's step lines and failure line: everything between
/// `Falsified after` and `Reproduce:`.
List<String> _reportLines(String message) {
  final lines = message.split('\n');
  final start = lines.indexWhere((l) => l.startsWith('Falsified after'));
  final end = lines.indexWhere((l) => l.startsWith('Reproduce:'));
  return lines.sublist(start + 1, end);
}

String _reproduceOf(String message) =>
    RegExp(r"'(sheriff1:[^']*)'").firstMatch(message)!.group(1)!;

Future<List<String>> _lines(Future<void> Function() body) async {
  final lines = <String>[];
  await runZoned(
    () async {
      try {
        await body();
      } on PropertyFailure {
        // The record was printed before the throw.
      }
    },
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) => lines.add(line),
    ),
  );
  return lines;
}

// ---------------------------------------------------------------------------
// The counter (spec §9): reset is ignored above 100.
// ---------------------------------------------------------------------------

class _Counter {
  int value = 0;

  int add(int by) => value += by;

  int reset() {
    if (value <= 100) value = 0;
    return value;
  }
}

class _CounterModel {
  int value = 0;
}

final class _CounterBehaviour extends Behaviour<_CounterModel, _Counter> {
  _CounterBehaviour({this.checkReset = false});

  final bool checkReset;
  int created = 0;

  @override
  Harness<_Counter> get harness => Harness(create: () {
        created++;
        return _Counter();
      });

  @override
  _CounterModel initial() => _CounterModel();

  @override
  List<Action<_CounterModel, _Counter>> get actions => [
        action('add',
            args: (t) => t.draw(integers(min: 1, max: 10), label: 'by'),
            run: (sut, by) => sut.add(by),
            update: (model, by) => model.value += by),
        action('reset',
            run: (sut, _) => sut.reset(),
            update: (model, _) => model.value = 0,
            postcondition: checkReset
                ? (model, _, result) => expect(result, model.value)
                : null),
      ];

  @override
  List<Invariant<_CounterModel, _Counter>> get properties => [
        Invariant('value matches model',
            (model, sut) => expect(sut.value, model.value)),
      ];
}

// ---------------------------------------------------------------------------
// A stack whose pop is wrong at size 3, and whose pop must never run empty.
// ---------------------------------------------------------------------------

class _Stack {
  final List<int> items = [];

  void push(int x) => items.add(x);

  int pop() => items.length == 3 ? items.removeAt(0) : items.removeLast();
}

class _StackModel {
  final List<int> items = [];
  int? popped;
}

final class _StackBehaviour extends Behaviour<_StackModel, _Stack> {
  int created = 0;
  int disabledRuns = 0;
  final List<String> ran = [];

  @override
  Harness<_Stack> get harness => Harness(create: () async {
        created++;
        return _Stack();
      });

  @override
  _StackModel initial() => _StackModel();

  @override
  List<Action<_StackModel, _Stack>> get actions => [
        action('push',
            args: (t) => t.draw(integers(min: 0, max: 9), label: 'x'),
            run: (sut, x) async {
              ran.add('push($x)');
              sut.push(x);
              return null;
            },
            update: (model, x) => model.items.add(x)),
        action('pop',
            precondition: (model) => model.items.isNotEmpty,
            run: (sut, _) {
              ran.add('pop');
              if (sut.items.isEmpty) {
                disabledRuns++;
                throw StateError('pop ran on an empty stack');
              }
              return sut.pop();
            },
            update: (model, _) {
              model.popped = model.items.removeLast();
            },
            postcondition: (model, _, result) {
              expect(result, model.popped);
            }),
      ];

  @override
  List<Invariant<_StackModel, _Stack>> get properties => [];
}

class _Counts {
  int a = 0;
  int b = 0;
}

/// Seeds whose first failing case fails 'three a', for 'two'.
const _threeAFirst = [2, 4, 5, 9];

final class _TwoChecks extends Behaviour<_Counts, _Counts> {
  final List<String> failed = [];

  @override
  Harness<_Counts> get harness => Harness(create: _Counts.new);

  @override
  _Counts initial() => _Counts();

  @override
  List<Action<_Counts, _Counts>> get actions => [
        action('b', run: (sut, _) => sut.b++, update: (m, _) => m.b++),
        action('a', run: (sut, _) => sut.a++, update: (m, _) => m.a++),
      ];

  @override
  List<Invariant<_Counts, _Counts>> get properties => [
        Invariant('three a', (m, sut) {
          if (m.a < 3) return;
          failed.add('three a');
          throw StateError('three a');
        }),
        Invariant('a and b', (m, sut) {
          if (m.a < 1 || m.b < 1) return;
          failed.add('a and b');
          throw StateError('a and b');
        }),
      ];
}

class _History {
  int total = 0;
  final List<int> by = [];
}

final class _StuckWhenShrunk extends Behaviour<_History, _History> {
  /// The `by` values of the first failing case.
  List<int>? original;
  int stuck = 0;

  bool _onOriginalPath(_History model) {
    final first = original;
    if (first == null) return true;
    for (var i = 0; i < model.by.length; i++) {
      if (i >= first.length || model.by[i] != first[i]) {
        stuck++;
        return false;
      }
    }
    return true;
  }

  @override
  Harness<_History> get harness => Harness(create: _History.new);

  @override
  _History initial() => _History();

  @override
  List<Action<_History, _History>> get actions => [
        action('inc',
            precondition: _onOriginalPath,
            args: (t) => t.draw(integers(min: 1, max: 10), label: 'by'),
            run: (sut, by) => sut.total += by,
            update: (model, by) {
              model
                ..total += by
                ..by.add(by);
            }),
      ];

  @override
  List<Invariant<_History, _History>> get properties => [
        Invariant('small', (model, sut) {
          if (model.total > 20) {
            original ??= List.of(model.by);
            throw StateError('big');
          }
        }),
      ];
}

final class _StuckBehaviour extends Behaviour<_Items, List<int>> {
  @override
  Harness<List<int>> get harness => Harness(create: () => <int>[]);

  @override
  _Items initial() => _Items();

  @override
  List<Action<_Items, List<int>>> get actions => [
        action('fill',
            precondition: (model) => model.count < 3,
            run: (sut, _) => sut.add(0),
            update: (model, _) => model.count++),
      ];

  @override
  List<Invariant<_Items, List<int>>> get properties => [];
}

class _Items {
  int count = 0;

  @override
  String toString() => '$count items';
}

// ---------------------------------------------------------------------------
// A store that hands out ids, through a pool. Its remove forgets to remove
// once it holds three items.
// ---------------------------------------------------------------------------

class _Store {
  final Map<int, String> items = {};
  int _next = 0;
  final bool buggy;

  _Store({required this.buggy});

  int add(String name) {
    final id = _next++;
    items[id] = name;
    return id;
  }

  void remove(int id) {
    if (buggy && items.length >= 3) return;
    items.remove(id);
  }

  String? lookup(int id) => items[id];
}

class _StoreModel {
  final Set<int> live = {};
}

final class _StoreBehaviour extends Behaviour<_StoreModel, _Store> {
  _StoreBehaviour({
    this.listPools = true,
    this.buggy = true,
    this.guardLookup = true,
  });

  final bool listPools;
  final bool buggy;
  final bool guardLookup;
  final ids = Pool<int>('ids');
  int cases = 0;
  int nonEmptyAtStart = 0;
  int lookups = 0;
  int removes = 0;

  @override
  Harness<_Store> get harness => Harness(create: () => _Store(buggy: buggy));

  @override
  _StoreModel initial() {
    cases++;
    if (!ids.isEmpty) nonEmptyAtStart++;
    return _StoreModel();
  }

  @override
  List<Pool<Object?>> get pools => listPools ? [ids] : const [];

  @override
  List<Action<_StoreModel, _Store>> get actions => [
        action('add',
            args: (t) => t.draw(
                strings(alphabet: 'abc', minLength: 1, maxLength: 3),
                label: 'name'),
            run: (sut, name) {
              final id = sut.add(name);
              ids.add(id);
              return id;
            },
            update: (model, name) {},
            postcondition: (model, name, result) {
              model.live.add(result! as int);
            }),
        action('lookup',
            precondition: guardLookup ? (_) => !ids.isEmpty : null,
            args: (t) => t.draw(ids.draw(), label: 'id'),
            run: (sut, id) {
              lookups++;
              return sut.lookup(id);
            },
            postcondition: (model, id, result) {
              expect(model.live, contains(id));
              expect(result, isNotNull);
            }),
        action('remove',
            precondition: (_) => !ids.isEmpty,
            args: (t) => t.draw(ids.consume(), label: 'id'),
            run: (sut, id) {
              removes++;
              sut.remove(id);
              return null;
            },
            update: (model, id) {
              expect(model.live.remove(id), isTrue, reason: 'id $id came back');
            }),
      ];

  @override
  List<Invariant<_StoreModel, _Store>> get properties => [
        Invariant('size matches model',
            (model, sut) => expect(sut.items.length, model.live.length)),
      ];
}

// ---------------------------------------------------------------------------
// One action, `poke`, that can fail in each place a step can fail.
// ---------------------------------------------------------------------------

enum _FailAt {
  run,
  update,
  postcondition,
  invariant,
  initialInvariant,
  initial,
  create,
  dispose,
  misuse,
  deep,
}

class _Poked {
  int pokes = 0;
}

final class _Harnessed extends Behaviour<_Poked, _Poked> {
  _Harnessed(
      {this.failAt, this.rejectSome = false, this.disposeThrows = false});

  final _FailAt? failAt;
  final bool rejectSome;
  final bool disposeThrows;
  int created = 0;
  int disposed = 0;
  int longest = 0;

  @override
  Harness<_Poked> get harness => Harness(create: () async {
        if (failAt == _FailAt.create) throw StateError('cannot create');
        await Future<void>.value();
        created++;
        return _Poked();
      }, dispose: (sut) async {
        await Future<void>.value();
        disposed++;
        if (disposeThrows) throw StateError('cannot dispose');
        if (failAt == _FailAt.dispose && sut.pokes >= 3) {
          throw StateError('cannot dispose after three pokes');
        }
      });

  @override
  _Poked initial() {
    if (failAt == _FailAt.initial) throw StateError('no model');
    return _Poked()..pokes = failAt == _FailAt.initialInvariant ? 1 : 0;
  }

  @override
  List<Action<_Poked, _Poked>> get actions => [
        action('poke', args: (t) {
          if (rejectSome) {
            t.assume(t.draw(integers(min: 0, max: 99), label: 'n') != 0);
          }
          return null;
        }, run: (sut, _) async {
          await Future<void>.value();
          sut.pokes++;
          if (sut.pokes > longest) longest = sut.pokes;
          if (failAt == _FailAt.run && sut.pokes == 3) {
            throw StateError('poked three times');
          }
          if (failAt == _FailAt.misuse && sut.pokes == 3) {
            misuse('a planted misuse', 'nothing');
          }
          return sut.pokes;
        }, update: (model, _) {
          model.pokes++;
          if (failAt == _FailAt.update && model.pokes == 3) {
            throw StateError('update failed');
          }
          if (failAt == _FailAt.invariant && model.pokes == 3) {
            model.pokes = 99;
          }
          if (failAt == _FailAt.deep && model.pokes == 55) {
            model.pokes = 0;
          }
        }, postcondition: (model, _, result) {
          if (failAt == _FailAt.postcondition && result == 3) {
            throw StateError('bad result');
          }
        }),
      ];

  @override
  List<Invariant<_Poked, _Poked>> get properties => [
        Invariant('pokes match', (model, sut) async {
          await Future<void>.value();
          if (model.pokes != sut.pokes) throw StateError('pokes differ');
        }),
      ];
}

final class _AsyncChecks extends Behaviour<_Poked, _Poked> {
  _AsyncChecks({this.failPostconditionAt});

  final int? failPostconditionAt;

  @override
  Harness<_Poked> get harness => Harness(create: _Poked.new);

  @override
  _Poked initial() => _Poked();

  @override
  List<Action<_Poked, _Poked>> get actions => [
        action('inc',
            run: (sut, _) => sut.pokes++,
            update: (model, _) async {
              // A timer, not a microtask: the runner's other awaits can't
              // hide an update that isn't awaited.
              await Future<void>.delayed(Duration.zero);
              model.pokes++;
            },
            // Only the failing variant has a postcondition, so its await
            // can't hide an update that wasn't awaited.
            postcondition: failPostconditionAt == null
                ? null
                : (model, _, result) async {
                    await Future<void>.value();
                    if (model.pokes == failPostconditionAt) {
                      throw StateError('async postcondition');
                    }
                  }),
      ];

  @override
  List<Invariant<_Poked, _Poked>> get properties => [
        Invariant('pokes match', (model, sut) {
          if (model.pokes != sut.pokes) throw StateError('pokes differ');
        }),
      ];
}

// ---------------------------------------------------------------------------
// Smaller behaviours for the report and the misuse errors.
// ---------------------------------------------------------------------------

final class _ArgsBehaviour extends Behaviour<Object?, Object?> {
  @override
  Harness<Object?> get harness => Harness(create: () => null);

  @override
  Object? initial() => null;

  @override
  List<Action<Object?, Object?>> get actions => [
        action('put',
            args: (t) => (
                  t.draw(characters(alphabet: 'ab'), label: 'key'),
                  t.draw(integers(min: 0, max: 3)),
                ),
            run: (sut, args) {
              throw StateError('put ${args.$1}');
            }),
      ];

  @override
  List<Invariant<Object?, Object?>> get properties => [];
}

final class _Implemented implements Behaviour<_Poked, _Poked> {
  int disposed = 0;

  @override
  Harness<_Poked> get harness =>
      Harness(create: _Poked.new, dispose: (sut) => disposed++);

  @override
  _Poked initial() => _Poked();

  @override
  List<Action<_Poked, _Poked>> get actions => [
        action('poke',
            run: (sut, _) => sut.pokes++, update: (model, _) => model.pokes++),
      ];

  @override
  List<Invariant<_Poked, _Poked>> get properties => [
        Invariant(
            'pokes match', (model, sut) => expect(sut.pokes, model.pokes)),
      ];

  @override
  List<Pool<Object?>> get pools => const [];

  @override
  List<Action<_Poked, _Poked>> get initialActions => const [];

  @override
  List<Action<_Poked, _Poked>> get finalActions => const [];
}

final class _BigArgs extends Behaviour<Object?, Object?> {
  @override
  Harness<Object?> get harness => Harness(create: () => null);

  @override
  Object? initial() => null;

  @override
  List<Action<Object?, Object?>> get actions => [
        action('greet',
            args: (t) => t.draw(lists(strings()), label: 'names'),
            run: (sut, names) => names.length),
      ];

  @override
  List<Invariant<Object?, Object?>> get properties => [];
}

final class _NoActions extends Behaviour<Object?, Object?> {
  @override
  Harness<Object?> get harness => Harness(create: () => null);

  @override
  Object? initial() => null;

  @override
  List<Action<Object?, Object?>> get actions => [];

  @override
  List<Invariant<Object?, Object?>> get properties => [];
}

final class _Nested extends Behaviour<Object?, Object?> {
  @override
  Harness<Object?> get harness => Harness(create: () => null);

  @override
  Object? initial() => null;

  @override
  List<Action<Object?, Object?>> get actions => [
        action('declare', run: (sut, _) {
          stateful('inner', _NoActions());
          return null;
        }),
      ];

  @override
  List<Invariant<Object?, Object?>> get properties => [];
}
