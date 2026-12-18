// Settings and Exhaustive are plain const classes, not stubs: their defaults
// are part of the contract in spec §2.3. Exhaustive isn't exported until
// ticket A12 (D33), so it comes from lib/src.
import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/api/settings.dart' show Exhaustive;
import 'package:test/test.dart';

void main() {
  test('Settings defaults match spec §2.3', () {
    const settings = Settings();
    expect(settings.runs, 100);
    expect(settings.seed, isNull);
    expect(settings.maxShrinks, 500);
    expect(settings.phases, Phase.values);
    expect(settings.verbosity, Verbosity.normal);
  });

  test('Exhaustive defaults match spec §2.3', () {
    const exhaustive = Exhaustive();
    expect(exhaustive.budget, 100000);
    expect(exhaustive.maxSteps, 5);
    expect(exhaustive.mergeStates, isTrue);
  });

  test('phases are listed in the order they run (spec §3.3)', () {
    // Phase.exhaust joins between reproduce and generate with A12.
    expect(Phase.values, [Phase.reproduce, Phase.generate, Phase.shrink]);
  });

  test('verbosity runs from quiet to verbose', () {
    expect(Verbosity.values,
        [Verbosity.quiet, Verbosity.normal, Verbosity.verbose]);
  });

  test('the failures are TestFailures carrying their message', () {
    expect(PropertyFailure('falsified'),
        isA<TestFailure>().having((f) => f.message, 'message', 'falsified'));
    expect(HealthCheckFailure('filtered'),
        isA<TestFailure>().having((f) => f.message, 'message', 'filtered'));
  });
}
