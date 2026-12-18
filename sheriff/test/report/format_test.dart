import 'package:sheriff/src/report/format.dart';
import 'package:test/test.dart';

void main() {
  test('seed text is the low 32 bits, 8 lowercase hex digits', () {
    expect(seedText(0x4f2a9c11), '4f2a9c11');
    expect(seedText(0), '00000000');
    expect(seedText(0xff), '000000ff');
    expect(seedText(-1), 'ffffffff');
    expect(seedText(0x1000000ff), '000000ff');
  });

  test('case counts use thousands separators', () {
    expect(grouped(0), '0');
    expect(grouped(999), '999');
    expect(grouped(1000), '1,000');
    expect(grouped(33684), '33,684');
    expect(grouped(1000000), '1,000,000');
  });

  test('percentages use two significant figures', () {
    expect(twoSignificantFigures(3), '3.0');
    expect(twoSignificantFigures(30), '30');
    expect(twoSignificantFigures(300), '300');
    expect(twoSignificantFigures(0.3), '0.30');
    expect(twoSignificantFigures(300 / 33684), '0.0089');
    expect(twoSignificantFigures(3e-6), '0.0000030');
  });

  test('the tested wording is the spec §4.3 sentence', () {
    expect(
      testedWording(100, 0x4f2a9c11),
      'held on 100 random cases (seed 4f2a9c11). '
      'With 95% confidence, fewer than 3.0% of generated inputs break it.',
    );
    expect(
      testedWording(33684, 0x4f2a9c11),
      'held on 33,684 random cases (seed 4f2a9c11). '
      'With 95% confidence, fewer than 0.0089% of generated inputs break it.',
    );
  });

  test('a failure report uses the spec §4.1 prefixes', () {
    final text = formatFailure(
      error: 'Expected: <= 5 Actual: 6',
      cases: 37,
      shrinks: 112,
      draws: [
        (label: 'xs', value: '[0, -1]', depth: 0),
        (label: 'inner', value: '0', depth: 1),
      ],
      reproduce: 'sheriff1:AAEC',
      declarer: 'property',
      description: 'reverse twice is identity',
    );

    expect(
      text,
      'Expected: <= 5 Actual: 6\n'
      '\n'
      'Falsified after 37 cases, shrunk 112 times.\n'
      '  xs = [0, -1]\n'
      "Reproduce: add reproduce: 'sheriff1:AAEC' to "
      "property('reverse twice is identity')",
    );
  });

  test('one case and one shrink use the singular', () {
    final text = formatFailure(
      error: 'nope',
      cases: 1,
      shrinks: 1,
      draws: [(label: 'n', value: '7', depth: 0)],
      reproduce: 'sheriff1:AA',
      declarer: 'forAll1',
      description: 'not seven',
    );
    expect(text, contains('Falsified after 1 case, shrunk 1 time.'));
    expect(
      text,
      contains(
        "Reproduce: add reproduce: 'sheriff1:AA' to forAll1('not seven')",
      ),
    );
  });

  test('a quote in the description is escaped in the reproduce line', () {
    final text = formatFailure(
      error: 'nope',
      cases: 2,
      shrinks: 0,
      draws: [(label: 'n', value: '1', depth: 0)],
      reproduce: 'sheriff1:AA',
      declarer: 'property',
      description: "it's ready",
    );
    expect(text, contains(r"property('it\'s ready')"));
  });

  test('values are cut at 500 characters and steps at 50', () {
    final value = formatFailure(
      error: 'nope',
      cases: 1,
      shrinks: 0,
      draws: [(label: 's', value: 'a' * 600, depth: 0)],
      reproduce: 'sheriff1:AA',
      declarer: 'property',
      description: 'long',
    );
    expect(value, contains('${'a' * 500}… (100 more characters)'));
    expect(value, isNot(contains('a' * 501)));

    final steps = [for (var i = 1; i <= 52; i++) 'step-$i'];
    final listed = formatFailure(
      error: 'nope',
      cases: 12,
      shrinks: 40,
      draws: [(label: 's', value: 'hidden', depth: 0)],
      reproduce: 'sheriff1:AA',
      declarer: 'property',
      description: 'steps',
      steps: steps,
    );
    expect(listed, contains('Falsified after 12 cases, shrunk 40 times.'));
    expect(listed, contains('  1. step-1'));
    expect(listed, contains('  50. step-50'));
    expect(listed, contains('… (2 more steps)'));
    expect(listed, isNot(contains('step-51')));
    expect(listed, isNot(contains('hidden')));
  });
}
