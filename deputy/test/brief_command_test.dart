import 'dart:io';

import 'package:deputy/src/brief/brief.dart';
import 'package:deputy/src/config.dart';
import 'package:deputy/src/package.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('deputy brief <file>', () {
    test('prints the brief on stdout, and the next step on stderr', () async {
      final dir = fixturePackage(['cart.dart']);
      final run = await deputy(['brief', 'lib/cart.dart'], directory: dir.path);
      expect(run.exitCode, 0);
      final expected = await buildBrief(
        package: DartPackage.read(dir.path),
        config: const DeputyConfig(),
        target: 'lib/cart.dart',
      );
      expect(run.stdout, '${expected.trimRight()}\n');
      expect(
        run.stderr,
        'deputy: write the tests in test/sheriff/cart_test.dart, then run '
        '`deputy verify test/sheriff/cart_test.dart`.\n',
      );
    });

    test('with --json, prints a deputy.brief/1 document', () async {
      final dir = fixturePackage(['cart.dart']);
      final run = await deputy([
        'brief',
        'lib/cart.dart',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 0);
      expect(run.stderr, isEmpty);
      final json = run.json;
      expect(json['schema'], 'deputy.brief/1');
      expect(json['package'], {
        'name': 'fixtures',
        'root': p.normalize(dir.path),
        'flutter': false,
      });
      expect(json['target'], 'lib/cart.dart');
      expect(json['testFile'], 'test/sheriff/cart_test.dart');
      expect(json['next'], 'deputy verify test/sheriff/cart_test.dart');
      final brief = json['brief']! as String;
      for (final section in briefSections) {
        expect(brief, contains('## $section'));
      }
    });

    test('is the brief generate --agent print writes', () async {
      final dir = fixturePackage(['cart.dart']);
      final printed = await deputy([
        'brief',
        'lib/cart.dart',
        '--json',
      ], directory: dir.path);
      final generated = await deputy([
        'generate',
        'lib/cart.dart',
        '--agent',
        'print',
      ], directory: dir.path);
      expect(generated.exitCode, 0);
      expect(
        printed.json['brief'],
        readFile(dir, '.dart_tool/deputy/briefs/cart.md'),
      );
    });

    test('names the test file under tests from deputy.yaml', () async {
      final dir = fixturePackage(['cart.dart']);
      writeFiles(dir, {'deputy.yaml': 'tests: test/props\n'});
      final run = await deputy([
        'brief',
        './lib/cart.dart',
        '--json',
      ], directory: dir.path);
      expect(run.json['target'], 'lib/cart.dart');
      expect(run.json['testFile'], 'test/props/cart_test.dart');
      expect(run.json['brief'], contains('`test/props/cart_test.dart`'));
    });

    test('changes nothing in the package and runs no tool', () async {
      final dir = fixturePackage(['cart.dart']);
      final before = _listing(dir);
      final run = await deputy(['brief', 'lib/cart.dart'], directory: dir.path);
      expect(run.exitCode, 0);
      expect(run.calls, isEmpty);
      expect(_listing(dir), before);
    });
  });

  group('deputy brief errors', () {
    test('no file: usage.invalid', () async {
      final run = await deputy(['brief', '--json']);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'usage.invalid');
      expect(run.error['message'], '`deputy brief` needs one Dart file.');
      expect(run.error['hint'], contains('`deputy brief lib/cart.dart`'));
    });

    test('two files: usage.invalid', () async {
      final dir = fixturePackage(['cart.dart', 'pure.dart']);
      final run = await deputy([
        'brief',
        'lib/cart.dart',
        'lib/pure.dart',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'usage.invalid');
      expect(run.error['message'], contains('it was given 2'));
      expect(run.error['hint'], contains('`deputy brief lib/cart.dart`'));
    });

    test('a directory: usage.invalid, pointing at scan', () async {
      final dir = fixturePackage(['cart.dart']);
      final run = await deputy(['brief', 'lib', '--json'], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'usage.invalid');
      expect(run.error['message'], contains('`lib` is a directory'));
      expect(run.error['hint'], contains('`deputy scan lib`'));
    });

    test('a missing file: target.not_found', () async {
      final dir = fixturePackage(['cart.dart']);
      final run = await deputy([
        'brief',
        'lib/crat.dart',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'target.not_found');
      expect(
        run.error['hint'],
        'Pass a Dart file, relative to the package root, e.g. '
        '`deputy brief lib/cart.dart`.',
      );
    });

    test('not a Dart file: target.not_dart', () async {
      final dir = fixturePackage(['cart.dart']);
      final run = await deputy([
        'brief',
        'pubspec.yaml',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'target.not_dart');
    });

    test('a file outside the package: target.outside_package', () async {
      final dir = fixturePackage(['cart.dart']);
      final outside = File(p.join(p.dirname(dir.path), 'outside.dart'))
        ..writeAsStringSync('int f() => 1;\n');
      addTearDown(outside.deleteSync);
      final run = await deputy([
        'brief',
        '../outside.dart',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'target.outside_package');
    });

    test('a file that does not parse: target.syntax_error', () async {
      final dir = package('name: broken\n');
      writeFiles(dir, {'lib/broken.dart': 'int f( => 1;\n'});
      final run = await deputy([
        'brief',
        'lib/broken.dart',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 4);
      expect(run.error['code'], 'target.syntax_error');
    });

    test('no package: package.not_found', () async {
      final dir = Directory.systemTemp.createTempSync('deputy_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final run = await deputy([
        'brief',
        'lib/cart.dart',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 4);
      expect(run.error['code'], 'package.not_found');
    });

    test('an invalid deputy.yaml: its config error', () async {
      final dir = fixturePackage(['cart.dart']);
      writeFiles(dir, {'deputy.yaml': 'round: 3\n'});
      final run = await deputy([
        'brief',
        'lib/cart.dart',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'config.unknown_key');
    });
  });
}

/// Every path under [dir], sorted.
List<String> _listing(Directory dir) => [
  for (final entity in dir.listSync(recursive: true))
    p.relative(entity.path, from: dir.path),
]..sort();
