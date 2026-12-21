import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  Directory cart() {
    final dir = package(dartPubspec);
    writeFiles(dir, {
      for (final name in ['cart', 'codec', 'counter', 'discount'])
        'properties/${name}_test.dart': File(
          p.join(
            'test',
            'fixtures',
            'verify',
            'properties',
            '${name}_test.dart.txt',
          ),
        ).readAsStringSync(),
    });
    return dir;
  }

  test('lists the four bugs with counterexamples and reproduce '
      'strings', () async {
    final dir = cart();
    final run = await deputy(
      ['verify', 'properties', '--json'],
      directory: dir.path,
      processes: FakeTools(dir, tests: [('failing', 1)]).runner,
    );
    expect(run.exitCode, 1, reason: run.stderr);
    expect(run.stderr, contains('wrote the report'));

    final report = readReport(dir);
    expect(report['status'], 'failed');
    final bugs = (report['bugs']! as List).cast<Map<String, Object?>>();
    expect(bugs, hasLength(4));
    for (final bug in bugs) {
      final failure = bug['failure']! as Map<String, Object?>;
      expect(failure['reproduce'], startsWith('sheriff1:'));
      expect(bug['lockId'], matches(RegExp(r'^[0-9a-f]{8}$')));
    }
    final counter = bugs.singleWhere(
      (b) => b['file'] == 'properties/counter_test.dart',
    );
    expect((counter['failure']! as Map)['steps'], hasLength(12));
    expect((report['lock']! as Map)['added'], hasLength(4));

    final md = readFile(dir, '.dart_tool/deputy/report.md')!;
    expect(md, contains('## Failed properties'));
    expect(md, contains('a bug in the code under test or a wrong property'));
    expect(md, contains('### encode and decode decode undoes encode'));
    expect(md, contains('xs = [-1]'));
    expect(md, contains('Reproduce string: `sheriff1:AgABAQ`.'));
    expect(md, contains('in a copy of the property'));
    expect(md, contains('`SHERIFF_SEED=00000396`'));
    expect(md, isNot(contains('to the property')));
    expect(
      md,
      contains("invariant 'count matches model' failed after step 12"),
    );
    expect(md, isNot(contains('proposal')));
    expect(md, contains('No agent ran under the guard.'));
  });

  test('a passing run lists each property with its verdict and fixed '
      'wording, and claims nothing more', () async {
    final dir = package(dartPubspec);
    writeFiles(dir, {'test/sheriff/passing_test.dart': 'void main() {}\n'});
    final run = await deputy(
      ['verify'],
      directory: dir.path,
      processes: FakeTools(dir, tests: [('passing', 0)]).runner,
    );
    expect(run.exitCode, 0, reason: run.stderr);
    final report = readReport(dir);
    final target = (report['targets']! as List).single as Map;
    expect(target['file'], 'test/sheriff/passing_test.dart');
    final property = (target['properties']! as List).first as Map;
    expect(property, containsPair('line', 7));
    expect(property, containsPair('pattern', 'forAll'));
    expect(property, containsPair('verdict', 'tested'));
    expect(property['wording'], startsWith('held on 100 random cases'));

    final md = readFile(dir, '.dart_tool/deputy/report.md')!;
    expect(md, contains('No property found a counterexample.'));
    expect(
      md,
      contains('## Properties\n\n### test/sheriff/passing_test.dart\n'),
    );
    expect(md, isNot(contains('\n\n\n')));
    expect(md, contains('tested. held on 100 random cases (seed 00000396)'));
    // Verdict wording (spec §4.3, §8.9): only sheriff's own sentences.
    final lower = md.toLowerCase();
    expect(lower, isNot(contains('bug-free')));
    expect(lower, isNot(contains('verified')));
    final withoutWording = md.replaceAll(
      RegExp(r'held on [^\n]*break it\.'),
      '',
    );
    expect(withoutWording, isNot(contains('%')));
  });

  test('a lock violation still writes the report, with the change', () async {
    final dir = cart();
    final fail = FakeTools(dir, tests: [('failing', 1), ('failing', 1)]);
    await deputy(
      ['verify', 'properties'],
      directory: dir.path,
      processes: fail.runner,
    );
    final codec = p.join(dir.path, 'properties', 'codec_test.dart');
    File(codec).writeAsStringSync(
      File(
        codec,
      ).readAsStringSync().replaceFirst('integers()', 'integers(min: 0)'),
    );
    final run = await deputy(
      ['verify', 'properties'],
      directory: dir.path,
      processes: fail.runner,
    );
    expect(run.exitCode, 3);
    final report = readReport(dir);
    expect(report['status'], 'error');
    final changed =
        ((report['lock']! as Map)['changed']! as List).single as Map;
    expect(changed['file'], 'properties/codec_test.dart');
    expect(
      readFile(dir, '.dart_tool/deputy/report.md'),
      contains('A person must run `deputy approve'),
    );
  });

  test('report.json matches deputy.report/1 (report-1.schema.json), also '
      'on the error path', () async {
    final schema = schemaFor('deputy.report/1');
    Map<String, Object?> json(Directory dir) =>
        jsonDecode(readFile(dir, '.dart_tool/deputy/report.json')!)
            as Map<String, Object?>;

    final dir = cart();
    final tools = FakeTools(dir, tests: [('failing', 1), ('failing', 1)]);
    await deputy(
      ['verify', 'properties'],
      directory: dir.path,
      processes: tools.runner,
    );
    final failed = json(dir);
    expect(failed['status'], 'failed');
    expectMatchesSchema(failed);

    // The error path: a lock violation ends the run.
    final codec = p.join(dir.path, 'properties', 'codec_test.dart');
    File(codec).writeAsStringSync(
      File(
        codec,
      ).readAsStringSync().replaceFirst('integers()', 'integers(min: 0)'),
    );
    final run = await deputy(
      ['verify', 'properties'],
      directory: dir.path,
      processes: tools.runner,
    );
    expect(run.exitCode, 3);
    final error = json(dir);
    expect(error['status'], 'error');
    expectMatchesSchema(error);

    // The schema does check: a report without its bugs is rejected.
    expect(schema.validate({...error}..remove('bugs')).isValid, isFalse);
  });
}
