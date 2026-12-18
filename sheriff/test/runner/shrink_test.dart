import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:test/test.dart';

const SheriffOverrides _quiet = SheriffOverrides();

// The counter with a buggy reset is the fourth spec §8 target. It needs
// stateful testing, which is A11.

void main() {
  test('a list that must be short shrinks to three zeros', () async {
    final failure = await _fail(
      'short lists',
      (t) {
        final xs = t.draw(lists(integers()), label: 'xs');
        if (xs.length < 3) return;
        throw StateError('long');
      },
      runs: 40,
    );
    expect(failure.message, contains('  xs = [0, 0, 0]\n'));
    expect(failure.message, isNot(contains('shrunk 0 times')));
  });

  test('a sum that must be small shrinks to 0 and 1000', () async {
    final failure = await _fail(
      'small sum',
      (t) {
        final a = t.draw(integers(), label: 'a');
        final b = t.draw(integers(), label: 'b');
        if (a + b < 1000) return;
        throw StateError('big');
      },
      runs: 30,
    );
    expect(failure.message, contains('  a = 0\n'));
    expect(failure.message, contains('  b = 1000\n'));
  });

  test('the reported error matches the shrunk value', () async {
    final failure = await _fail(
      'even',
      (t) {
        final n = t.draw(integers(min: 0, max: 50), label: 'n');
        if (n.isEven) throw StateError('saw $n');
      },
      runs: 20,
    );
    expect(failure.message, startsWith('Bad state: saw 0\n'));
  });

  test('the only failing integer is kept', () async {
    final failure = await _fail(
      'not seven',
      (t) {
        final x = t.draw(integers(min: 0, max: 100), label: 'x');
        if (x != 7) return;
        throw StateError('seven');
      },
      runs: 2000,
    );
    expect(failure.message, contains('  x = 7\n'));
  });

  test('maxShrinks 0 reports the original case', () async {
    final failure = await _fail(
      'unshrunk',
      (t) {
        final n = t.draw(integers(min: 0, max: 20), label: 'n');
        if (n == 0) return;
        throw StateError('nonzero');
      },
      runs: 20,
      maxShrinks: 0,
    );
    expect(failure.message, contains('shrunk 0 times.'));
    expect(failure.message, isNot(contains('  n = 0')));
  });

  // Edge bias often starts a failing case at the smallest int. Measuring the
  // gap to the simplest value (0) as `best - other` overflows there, so the
  // search must not subtract values of opposite sign. Seed 9 starts at the
  // smallest int.
  test('an integer that starts at the smallest int still shrinks', () async {
    for (var seed = 1; seed <= 40; seed++) {
      final failure = await _fail(
        'below a large negative bound',
        (t) {
          final x = t.draw(integers(), label: 'x');
          if (x > -1000000) return;
          throw StateError('too small');
        },
        runs: 200,
        seed: seed,
      );
      expect(
        failure.message,
        contains('  x = -1000000\n'),
        reason: 'seed $seed',
      );
    }
  });
}

Future<PropertyFailure> _fail(
  String description,
  void Function(TestCase t) body, {
  required int runs,
  int maxShrinks = 500,
  int seed = 1,
}) async {
  try {
    await runProperty(
      description: description,
      declarer: 'property',
      settings: Settings(seed: seed, runs: runs, maxShrinks: maxShrinks),
      overrides: _quiet,
      body: body,
    );
  } on PropertyFailure catch (failure) {
    return failure;
  }
  fail('$description did not fail');
}
