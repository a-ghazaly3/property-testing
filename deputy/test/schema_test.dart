import 'dart:convert';
import 'dart:io';

import 'package:deputy/src/errors.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

/// Where recorded `--json` outputs live. Rerun with `DEPUTY_RECORD=1` to
/// write them again after an intended change, and review the diff.
final _recorded = Directory(p.join('test', 'recorded'));

const _root = '/home/me/my_app';

/// Each recording: a name and the run that produces it.
final _scenarios = <String, Future<Run> Function()>{
  'init-created': () async {
    final dir = package(dartPubspec);
    return _normalized(
      await deputy(['init', '--json'], directory: dir.path),
      dir,
    );
  },
  'init-unchanged': () async {
    final dir = package(dartPubspec);
    await deputy(['init'], directory: dir.path);
    return _normalized(
      await deputy(['init', '--json'], directory: dir.path),
      dir,
    );
  },
  'init-flutter': () async {
    final dir = package(flutterPubspec);
    return _normalized(
      await deputy(['init', '--agent', 'print', '--json'], directory: dir.path),
      dir,
    );
  },
  'error-command-not-implemented': () =>
      deputy(['brief', 'lib/cart.dart', '--json']),
  'error-usage-invalid': () => deputy(['init', '--bogus', '--json']),
  'error-needs-terminal': () => deputy(['approve', 'abc123', '--json']),
  'error-config-unknown-key': () async {
    final dir = package(dartPubspec, deputyYaml: 'agent: claude\nround: 3\n');
    return _normalized(
      await deputy(['init', '--json'], directory: dir.path),
      dir,
    );
  },
  'help-init': () => deputy(['init', '--help', '--json']),
  'scan-cart': () async {
    final dir = fixturePackage(['cart.dart']);
    return _normalized(
      await deputy(['scan', 'lib/cart.dart', '--json'], directory: dir.path),
      dir,
    );
  },
  'scan-patterns': () async {
    final dir = fixturePackage([
      'round_trip.dart',
      'equality.dart',
      'ordering.dart',
      'model_based.dart',
    ]);
    return _normalized(
      await deputy(['scan', 'lib', '--json'], directory: dir.path),
      dir,
    );
  },
  'error-target-not-found': () async {
    final dir = fixturePackage(['cart.dart']);
    return _normalized(
      await deputy(['scan', 'lib/crat.dart', '--json'], directory: dir.path),
      dir,
    );
  },
  'error-target-syntax-error': () async {
    final dir = package('name: broken\n');
    Directory(p.join(dir.path, 'lib')).createSync();
    File(
      p.join(dir.path, 'lib', 'broken.dart'),
    ).writeAsStringSync('int f( => 1;\n');
    return _normalized(
      await deputy(['scan', 'lib', '--json'], directory: dir.path),
      dir,
    );
  },
  'help-scan': () => deputy(['scan', '--help', '--json']),
};

/// [run] with the temporary package root replaced by [_root].
Run _normalized(Run run, Directory dir) => Run(
  run.exitCode,
  run.stdout.replaceAll(p.normalize(dir.path), _root),
  run.stderr,
  run.calls,
);

String _pretty(Object? json) =>
    '${const JsonEncoder.withIndent('  ').convert(json)}\n';

void main() {
  group('recorded outputs', () {
    final record = Platform.environment['DEPUTY_RECORD'] == '1';

    _scenarios.forEach((name, scenario) {
      test(name, () async {
        final run = await scenario();
        final file = File(p.join(_recorded.path, '$name.json'));
        final actual = _pretty(run.json);
        if (record) {
          _recorded.createSync(recursive: true);
          file.writeAsStringSync(actual);
        }
        expect(
          actual,
          file.readAsStringSync(),
          reason:
              'The output changed. If that is intended, rerun with '
              'DEPUTY_RECORD=1 and review the diff.',
        );
      });
    });

    test('each one validates against its schema', () {
      final files = _recorded
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList();
      expect(files, hasLength(_scenarios.length));
      for (final file in files) {
        final document =
            jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
        expectMatchesSchema(document);
      }
    });
  });

  group('the schemas', () {
    test('exist for every document deputy prints today', () {
      for (final id in [
        'deputy.error/1',
        'deputy.help/1',
        'deputy.init/1',
        'deputy.scan/1',
      ]) {
        final schema = schemaFor(id);
        expect(schema.title, id);
      }
    });

    test('reject an error without a hint', () {
      final result = schemaFor('deputy.error/1').validate({
        'schema': 'deputy.error/1',
        'command': 'init',
        'error': {'code': 'tool.failed', 'message': 'pub failed.'},
      });
      expect(result.isValid, isFalse);
    });

    test('reject an error code in the wrong form', () {
      final result = schemaFor('deputy.error/1').validate({
        'schema': 'deputy.error/1',
        'command': null,
        'error': {'code': 'ToolFailed', 'message': 'm', 'hint': 'h'},
      });
      expect(result.isValid, isFalse);
    });

    test('reject an init result that says added but ran no command', () {
      final document =
          jsonDecode(
                File(
                  p.join(_recorded.path, 'init-created.json'),
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      (document['sheriff'] as Map<String, Object?>)['command'] = null;
      expect(schemaFor('deputy.init/1').validate(document).isValid, isFalse);
    });

    group('reject a scan result', () {
      Map<String, Object?> recorded() =>
          jsonDecode(
                File(
                  p.join(_recorded.path, 'scan-cart.json'),
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      Map<String, Object?> firstFile(Map<String, Object?> document) =>
          (document['files']! as List).first as Map<String, Object?>;
      bool valid(Map<String, Object?> document) =>
          schemaFor('deputy.scan/1').validate(document).isValid;

      test('that is recorded as valid', () {
        expect(valid(recorded()), isTrue);
      });

      test('with a likely-pure declaration that lists impurities', () {
        final document = recorded();
        final declaration = (firstFile(document)['declarations']! as List)
            .cast<Map<String, Object?>>()
            .firstWhere((d) => d['purity'] == 'likely');
        declaration['impurities'] = ['calls `print` (line 1)'];
        expect(valid(document), isFalse);
      });

      test('with purity on a class', () {
        final document = recorded();
        final declaration = (firstFile(document)['declarations']! as List)
            .cast<Map<String, Object?>>()
            .firstWhere((d) => d['kind'] == 'class');
        declaration['purity'] = 'likely';
        expect(valid(document), isFalse);
      });

      test('that is tested-only but provable', () {
        final document = recorded();
        final candidate = (firstFile(document)['candidates']! as List)
            .cast<Map<String, Object?>>()
            .firstWhere((c) => c['reach'] == 'tested-only');
        candidate['provable'] = true;
        expect(valid(document), isFalse);
      });

      test('with an unknown pattern', () {
        final document = recorded();
        final candidate =
            (firstFile(document)['candidates']! as List).first
                as Map<String, Object?>;
        candidate['pattern'] = 'oracle';
        expect(valid(document), isFalse);
      });
    });

    test('reject unknown fields', () {
      final document =
          jsonDecode(
                File(
                  p.join(_recorded.path, 'init-unchanged.json'),
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      document['extra'] = true;
      expect(schemaFor('deputy.init/1').validate(document).isValid, isFalse);
    });
  });

  test('the README lists every error code with its exit code', () {
    final readme = File('README.md').readAsStringSync();
    for (final code in ErrorCode.values) {
      expect(
        readme,
        contains('| `${code.code}` | ${code.exitCode} |'),
        reason: 'README.md must list ${code.code}',
      );
    }
  });
}
