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
  'error-command-not-implemented': () => deputy(['scan', 'lib/', '--json']),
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
      for (final id in ['deputy.error/1', 'deputy.help/1', 'deputy.init/1']) {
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
      final document = jsonDecode(
        File(p.join(_recorded.path, 'init-created.json')).readAsStringSync(),
      ) as Map<String, Object?>;
      (document['sheriff'] as Map<String, Object?>)['command'] = null;
      expect(schemaFor('deputy.init/1').validate(document).isValid, isFalse);
    });

    test('reject unknown fields', () {
      final document = jsonDecode(
        File(p.join(_recorded.path, 'init-unchanged.json')).readAsStringSync(),
      ) as Map<String, Object?>;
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
