import 'package:sheriff/src/api/settings.dart';
import 'package:sheriff/src/gen/misuse.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:test/test.dart';

void main() {
  test('SHERIFF_SEED is hex, with an optional 0x', () {
    expect(parseOverrides(seed: '4f2a9c11').seed, 0x4f2a9c11);
    expect(parseOverrides(seed: '0x10').seed, 16);
    expect(parseOverrides(seed: '0Xff').seed, 255);
    expect(parseOverrides(seed: '  ab ').seed, 0xab);
    expect(parseOverrides().seed, isNull);
    expect(parseOverrides(seed: '').seed, isNull);
    expect(parseOverrides(seed: '   ').seed, isNull);
    expect(() => parseOverrides(seed: 'zz'), throwsArgumentError);
    expect(() => parseOverrides(seed: '0x'), throwsArgumentError);
  });

  test('SHERIFF_RUNS is a positive integer and SHERIFF_REPORT is json', () {
    expect(parseOverrides(runs: '25').runs, 25);
    expect(parseOverrides(runs: '  12 ').runs, 12);
    expect(() => parseOverrides(runs: '0'), throwsArgumentError);
    expect(() => parseOverrides(runs: '-3'), throwsArgumentError);
    expect(() => parseOverrides(runs: '1.5'), throwsArgumentError);
    expect(parseOverrides(report: 'json').reportJson, isTrue);
    expect(parseOverrides().reportJson, isFalse);
    expect(parseOverrides(report: '').reportJson, isFalse);
    expect(() => parseOverrides(report: 'JSON'), throwsArgumentError);
    expect(() => parseOverrides(report: 'text'), throwsArgumentError);
  });

  test('an environment variable wins over a dart-define', () {
    final both = overridesFrom(
      envSeed: 'ff',
      defineSeed: '1',
      envRuns: '4',
      defineRuns: '9',
      envReport: 'json',
    );
    expect(both.seed, 0xff);
    expect(both.runs, 4);
    expect(both.reportJson, isTrue);

    final defines = overridesFrom(
      defineSeed: 'a',
      defineRuns: '3',
      defineReport: 'json',
    );
    expect(defines.seed, 0xa);
    expect(defines.runs, 3);
    expect(defines.reportJson, isTrue);

    final blank = overridesFrom(envSeed: '  ', defineSeed: 'b');
    expect(blank.seed, 0xb);
  });

  test('overrides replace the settings, and a missing seed is the time', () {
    final over = resolveSettings(
      const Settings(runs: 10, seed: 1, verbosity: Verbosity.verbose),
      const SheriffOverrides(seed: 9, runs: 4, reportJson: true),
    );
    expect(over.seed, 9);
    expect(over.runs, 4);
    expect(over.reportJson, isTrue);
    expect(over.verbosity, Verbosity.verbose);

    final before = DateTime.now().microsecondsSinceEpoch;
    final fresh = resolveSettings(const Settings(), const SheriffOverrides());
    final after = DateTime.now().microsecondsSinceEpoch;
    expect(fresh.seed, inInclusiveRange(before, after));
    expect(fresh.runs, 100);

    expect(
      () => resolveSettings(const Settings(runs: 0), const SheriffOverrides()),
      throwsA(isA<MisuseError>()),
    );
  });
}
