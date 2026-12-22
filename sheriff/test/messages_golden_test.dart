// Golden tests for every health check and misuse error in spec §3.4 and
// §10.1. Each one pins the whole message, and every message ends with the
// fix as code, indented by 4. The two in §10.1 that belong to stretch
// tickets get their goldens with them: `assume` outside a property (A13) and
// an unbounded draw under `exhaustive:` (A12), with the unbounded health
// check.
//
// The filter health check names the line of the `assume` that rejected the
// cases, so _rejectEverything stays at the top of this file, where edits
// below don't move it. Only the VM's stack traces name Dart lines, so those
// goldens run on the VM only.
import 'dart:async';

import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/gen/misuse.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:sheriff/src/stateful/stateful.dart' show runStateful;
import 'package:test/test.dart';

void _rejectEverything(TestCase t) => t.assume(false); // line 21

const SheriffOverrides _quiet = SheriffOverrides();
const SheriffOverrides _json = SheriffOverrides(reportJson: true);

void main() {
  group('health checks', () {
    test('too many cases rejected by assume names its line', () async {
      expect(
        await _health((t) => _rejectEverything(t)),
        'Too many cases were rejected: 51 rejected, 0 valid.\n'
        'Most were rejected by `assume` at messages_golden_test.dart:21 '
        '(51 of 51).\n'
        'Use a bounded generator, e.g. integers(min: 1), instead of .where '
        'or assume:\n'
        '    integers(min: 1)',
      );
    }, testOn: 'vm');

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

    test('a map with more entries than distinct keys says to bound it',
        () async {
      // Spec §3.4. Three keys and no maxLength: once a map wants a fourth
      // entry, every key it draws is one it holds.
      expect(
        await _health((t) {
          for (var i = 0; i < 10; i++) {
            t.draw(maps(sampled(['a', 'b', 'c']), integers()), label: 'stock');
          }
        }),
        'Too many cases were rejected: 51 rejected, 2 valid.\n'
        'Most were rejected by `maps` on `stock` (51 of 51).\n'
        'Its keys can take only 3 distinct values, but it has no maxLength. '
        'Past 3 entries, it keeps drawing keys it already holds, and the '
        'case is rejected. Bound its length by the keys:\n'
        '    maps(keys, values, maxLength: 3)',
      );
    });

    test('a set with a maxLength past its distinct elements gives the bound',
        () async {
      expect(
        await _health((t) {
          for (var i = 0; i < 10; i++) {
            t.draw(sets(integers(min: 0, max: 1), minLength: 1, maxLength: 9),
                label: 'ids');
          }
        }),
        'Too many cases were rejected: 51 rejected, 1 valid.\n'
        'Most were rejected by `sets` on `ids` (51 of 51).\n'
        'Its elements can take only 2 distinct values, but maxLength is 9. '
        'Past 2 elements, it keeps drawing elements it already holds, and '
        'the case is rejected. Bound its length by the elements:\n'
        '    sets(of, minLength: 1, maxLength: 2)',
      );
    });

    test('a set whose minLength exceeds its distinct elements says so',
        () async {
      expect(
        await _health((t) {
          t.draw(sets(booleans(), minLength: 3), label: 'flags');
        }),
        'Too many cases were rejected: 51 rejected, 0 valid.\n'
        'Most were rejected by `sets` on `flags` (51 of 51).\n'
        'Its elements can take only 2 distinct values, but minLength is 3, '
        'so every case is rejected. Make the length fit the elements:\n'
        '    sets(of, minLength: 2, maxLength: 2)',
      );
    });

    test('a set of elements sheriff cannot count gives the length it reached',
        () async {
      expect(
        await _health((t) {
          t.draw(sets(strings(alphabet: 'ab', maxLength: 1), minLength: 4),
              label: 'words');
        }),
        'Too many cases were rejected: 51 rejected, 0 valid.\n'
        'Most were rejected by `sets` on `words` (51 of 51).\n'
        'It drew an element it already held 3 times in a row, at 3 elements, '
        'and the case was rejected. Give the elements more distinct values, '
        'or bound its length:\n'
        '    sets(of, minLength: 3, maxLength: 3)',
      );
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

    test('a cover that held in too few cases says how many it needs', () async {
      expect(
        await _health((t) {
          final xs = t.draw(lists(booleans(), maxLength: 3), label: 'xs');
          t.cover(10, xs.length > 5, 'long lists');
          t.cover(1, xs.isEmpty, 'empty');
          t.cover(50, xs.length == 1, "a 'single' list");
        }),
        "t.cover(10, ..., 'long lists') held in 0 of 100 cases, and needs 10.\n"
        "t.cover(50, ..., 'a \\'single\\' list') held in 10 of 100 cases, and "
        'needs 50.\n'
        'Draw more cases where they hold, for example by mixing in a '
        'generator that makes them:\n'
        '    oneOf([generator, generatorWhereItHolds])',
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
            r'messages_golden_test.dart:21 (51 of 51).\n'),
      );
    }, testOn: 'vm');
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

  group('misuse errors', () {
    test('a bound greater than the other names the corrected call', () {
      expect(
        _misuse(() => integers(min: 10, max: 1)),
        'integers(min: 10, max: 1): min is greater than max.\n'
        '    integers(min: 1, max: 10)',
      );
      expect(
        _misuse(() => doubles(min: 2.0, max: 0.5)),
        'doubles(min: 2.0, max: 0.5): min is greater than max.\n'
        '    doubles(min: 0.5, max: 2.0)',
      );
      expect(
        _misuse(() => doubles(min: double.nan)),
        'doubles(min: NaN, max: null): a bound is NaN.\n'
        '    doubles(min: 0, max: 1)',
      );
    });

    test('lengths the wrong way round name the corrected call', () {
      expect(
        _misuse(() => lists(integers(), minLength: 4, maxLength: 1)),
        'lists(minLength: 4, maxLength: 1): minLength is greater than '
        'maxLength.\n'
        '    lists(of, minLength: 1, maxLength: 4)',
      );
      expect(
        _misuse(() => sets(integers(), minLength: 3, maxLength: 1)),
        'sets(minLength: 3, maxLength: 1): minLength is greater than '
        'maxLength.\n'
        '    sets(of, minLength: 1, maxLength: 3)',
      );
      expect(
        _misuse(() => maps(integers(), integers(), minLength: 3, maxLength: 1)),
        'maps(minLength: 3, maxLength: 1): minLength is greater than '
        'maxLength.\n'
        '    maps(keys, values, minLength: 1, maxLength: 3)',
      );
      expect(
        _misuse(() => strings(minLength: 3, maxLength: 1)),
        'strings(minLength: 3, maxLength: 1): minLength is greater than '
        'maxLength.\n'
        '    strings(minLength: 1, maxLength: 3)',
      );
      expect(
        _misuse(() => lists(integers(), minLength: -1)),
        'lists(minLength: -1): minLength is negative, and a length is at '
        'least 0.\n'
        '    lists(of, minLength: 0)',
      );
      expect(
        _misuse(() => recursive(just(1), (g) => g, maxDepth: -1)),
        'recursive(..., maxDepth: -1): maxDepth is negative.\n'
        '    recursive(base, extend, maxDepth: 0)',
      );
    });

    test('an empty list to pick from says what the list needs', () {
      expect(
        _misuse(() => sampled(<int>[])),
        'sampled([]) has no values to pick from.\n'
        '    sampled([0, 1])',
      );
      expect(
        _misuse(() => oneOf(<Generator<int>>[])),
        'oneOf([]) has no generators to pick from.\n'
        '    oneOf([integers(min: 0, max: 1)])',
      );
      expect(
        _misuse(() => enums(<Verbosity>[])),
        'enums([]) has no values to pick from.\n'
        '    enums(Weekday.values)',
      );
      expect(
        _misuse(() => characters(alphabet: '')),
        "characters(alphabet: ''): alphabet is empty.\n"
        "    characters(alphabet: 'abc')",
      );
    });

    test('weights that do not fit say what they need', () {
      expect(
        _misuse(() => oneOf([just(1)], weights: [1, 2])),
        'oneOf(..., weights: ...): weights has 2 entries and there is 1 '
        'entry to pick from.\n'
        '    oneOf(..., weights: [1])',
      );
      expect(
        _misuse(() => sampled([1, 2], weights: [1, -1])),
        'sampled(..., weights: ...): a weight is -1.0. Each weight is a '
        'finite number, zero or greater.\n'
        '    sampled(..., weights: [1, 1])',
      );
      expect(
        _misuse(() => sampled([1, 2], weights: [0, 0])),
        'sampled(..., weights: ...): every weight is 0, so nothing can be '
        'picked.\n'
        '    sampled(..., weights: [1, 1])',
      );
    });

    test('a draw after the case ended says to await it', () async {
      TestCase? kept;
      await runProperty(
        description: 'golden',
        declarer: 'property',
        settings: const Settings(seed: 1, runs: 1),
        overrides: _quiet,
        body: (t) => kept = t,
      );
      String message(void Function() use) {
        try {
          use();
        } on StateError catch (e) {
          return e.message;
        }
        fail('expected a StateError');
      }

      const expected = 'A test case was used after it ended: a draw, assume '
          'or note ran after the property body returned. Await everything '
          'inside the property body, so it all runs before the body '
          'returns:\n'
          '    await later(t);   // not: later(t);';
      expect(message(() => kept!.draw(integers())), expected);
      expect(message(() => kept!.assume(true)), expected);
      expect(message(() => kept!.note('late')), expected);
    });

    test('a property inside a property says where to declare it', () async {
      expect(
        await _misuseAsync(
          () => runProperty(
            description: 'outer',
            declarer: 'property',
            settings: const Settings(seed: 1, runs: 1),
            overrides: _quiet,
            body: (t) => property('inner', (t) {}),
          ),
        ),
        'A property was declared inside another property. Declare it at the '
        'top level of main, or inside a group.\n'
        '    void main() {\n'
        "      property('description', (t) {});\n"
        '    }',
      );
    });

    test('settings out of range give a value that works', () async {
      expect(
        await _misuseAsync(
          () => runProperty(
            description: 'golden',
            declarer: 'property',
            settings: const Settings(runs: 0),
            overrides: _quiet,
            body: (t) {},
          ),
        ),
        'Settings(runs: 0): runs counts valid cases, and it has to be at '
        'least 1.\n'
        '    Settings(runs: 100)',
      );
      expect(
        await _misuseAsync(
          () => runStateful(
            description: 'golden',
            behaviour: _Stuck(),
            settings: const Settings(maxSteps: 0),
            overrides: _quiet,
          ),
        ),
        'Settings(maxSteps: 0): maxSteps is the most steps a stateful case '
        'runs, and it has to be at least 1.\n'
        '    Settings(maxSteps: 50)',
      );
    });

    test('a cover percentage out of range gives one that works', () async {
      expect(
        await _misuseAsync(
          () => runProperty(
            description: 'golden',
            declarer: 'property',
            settings: const Settings(seed: 1, runs: 1),
            overrides: _quiet,
            body: (t) => t.cover(150, true, 'long lists'),
          ),
        ),
        "cover(150.0, ..., 'long lists'): percent is a share of the valid "
        'cases, from 0 to 100.\n'
        "    t.cover(10, condition, 'long lists');",
      );
    });

    test('labels that do not fit the inputs give the labels to write', () {
      expect(
        _misuse(
          () => forAll2('two', just(1), just(2), (a, b) {}, labels: ['only']),
        ),
        'forAll2 has 2 inputs, and labels has 1 label.\n'
        "    labels: ['arg1', 'arg2']",
      );
      expect(
        _misuse(() => forAll1('one', just(1), (a) {}, labels: [''])),
        'forAll1 was given an empty label.\n'
        "    labels: ['arg1']",
      );
    });

    test('an action without a name or without args gives the call', () {
      expect(
        _misuse(() => action<int, int, Object?>(' ', run: (sut, _) => null)),
        'action was given an empty name. The failure report names each step '
        'by its action.\n'
        "    action('pop', run: (sut, _) => sut.pop())",
      );
      expect(
        _misuse(() => action<int, int, int>('push', run: (sut, _) => null)),
        "action('push') takes arguments of type int, and has no args to "
        'draw them. Draw them in args:\n'
        "    action('push', args: (t) => t.draw(integers(), label: 'x'), ...)",
      );
    });

    test('no action enabled names the model and an always-enabled action',
        () async {
      expect(
        await _misuseAsync(
          () => runStateful(
            description: 'golden',
            behaviour: _Stuck(),
            settings: const Settings(seed: 1, runs: 5),
            overrides: _quiet,
          ),
        ),
        'No action is enabled at step 3: the precondition of every action '
        "('fill') is false for the model 2 items. A precondition is too "
        'strict, or the behaviour is missing an action that is always '
        'enabled, such as one with no precondition:\n'
        "    action('check', run: (sut, _) => null)",
      );
    });

    test('a behaviour with no actions shows one', () async {
      expect(
        await _misuseAsync(
          () => runStateful(
            description: 'golden',
            behaviour: _Stuck(withActions: false),
            settings: const Settings(seed: 1, runs: 5),
            overrides: _quiet,
          ),
        ),
        'The behaviour _Stuck has no actions, so there is nothing to run. '
        'Give it at least one:\n'
        '    List<Action<M, S>> get actions => [\n'
        "      action('pop', run: (sut, _) => sut.pop()),\n"
        '    ];',
      );
    });

    test('a draw from an empty pool names the action and a precondition',
        () async {
      expect(
        await _misuseAsync(
          () => runStateful(
            description: 'golden',
            behaviour: _Lookup(),
            settings: const Settings(seed: 1, runs: 5),
            overrides: _quiet,
          ),
        ),
        "Action 'lookup' drew from the pool 'ids' with draw() while it was "
        'empty. A pool is empty at the start of every case, so give the '
        'action a precondition:\n'
        '    precondition: (_) => !ids.isEmpty',
      );
    });
  });
}

/// The message of the [MisuseError] [call] throws.
String _misuse(void Function() call) {
  try {
    call();
  } on MisuseError catch (e) {
    return '${e.message}';
  }
  fail('expected a MisuseError');
}

/// The message of the [MisuseError] [call] completes with.
Future<String> _misuseAsync(Future<void> Function() call) async {
  try {
    await call();
  } on MisuseError catch (e) {
    return '${e.message}';
  }
  fail('expected a MisuseError');
}

/// A list that only grows, to 2 items: its one action stops being enabled.
final class _Stuck extends Behaviour<_Items, List<int>> {
  _Stuck({this.withActions = true});

  final bool withActions;

  @override
  Harness<List<int>> get harness => Harness(create: () => <int>[]);

  @override
  _Items initial() => _Items();

  @override
  List<Action<_Items, List<int>>> get actions => [
        if (withActions)
          action('fill',
              precondition: (model) => model.count < 2,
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

final _ids = Pool<int>('ids');

/// Looks up an id from a pool that nothing fills.
final class _Lookup extends Behaviour<Object?, Object?> {
  @override
  Harness<Object?> get harness => Harness(create: () => null);

  @override
  Object? initial() => null;

  @override
  List<Action<Object?, Object?>> get actions => [
        action('lookup',
            args: (t) => t.draw(_ids.draw(), label: 'id'),
            run: (sut, id) => null),
      ];

  @override
  List<Pool<Object?>> get pools => [_ids];

  @override
  List<Invariant<Object?, Object?>> get properties => [];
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
