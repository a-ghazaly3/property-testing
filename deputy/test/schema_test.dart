import 'dart:convert';
import 'dart:io';

import 'package:deputy/src/errors.dart';
import 'package:deputy/src/host.dart';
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
  'init-skills': () async {
    final dir = package(flutterPubspec);
    resolveFakeSheriff(dir);
    return _normalized(
      await deputy(
        ['init', '--skills', '--json'],
        directory: dir.path,
        processes: skillsRunner(dartRun: false),
      ),
      dir,
    );
  },
  'error-command-not-implemented': () =>
      deputy(['prove', 'test/sheriff/discount_test.dart', '--json']),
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
  'generate-custom': () async {
    final dir = _cartRepo();
    return _normalized(
      await deputy(
        ['generate', 'lib/cart.dart', '--json'],
        directory: dir.path,
        processes: _fakeAgent({
          'test/sheriff/cart_test.dart': 'void main() {}\n',
        }),
      ),
      dir,
    );
  },
  'generate-print': () async {
    final dir = _cartRepo();
    return _normalized(
      await deputy([
        'generate',
        'lib/cart.dart',
        '--agent',
        'print',
        '--json',
      ], directory: dir.path),
      dir,
    );
  },
  'error-guard-outside-test': () async {
    final dir = _cartRepo();
    return _normalized(
      await deputy(
        ['generate', 'lib/cart.dart', '--json'],
        directory: dir.path,
        processes: _fakeAgent({'lib/cart.dart': 'int total() => 0;\n'}),
      ),
      dir,
    );
  },
  'error-git-uncommitted-changes': () async {
    final dir = _cartRepo();
    writeFiles(dir, {'lib/cart.dart': '// not committed\n'});
    return _normalized(
      await deputy(
        ['generate', 'lib/cart.dart', '--json'],
        directory: dir.path,
        processes: _fakeAgent({}),
      ),
      dir,
    );
  },
  'help-generate': () => deputy(['generate', '--help', '--json']),
  'verify-passed': () => _verify([('passing', 0)]),
  'verify-failed': () => _verify([('failing', 1)]),
  'verify-load-error': () => _verify([('load_error', 1)]),
  'verify-compile-errors': () => _verify(const [], analyses: [(_typeError, 3)]),
  'verify-fixed-by-agent': () async {
    final dir = _codecRepo();
    return _normalized(
      await deputy(
        ['verify', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: FakeTools(
          dir,
          analyses: [(_typeError, 3)],
          tests: [('passing', 0)],
          agent: (call) async {
            writeFiles(Directory(call.arguments.last), {
              'test/sheriff/codec_test.dart': '// fixed\nvoid main() {}\n',
            });
            return const ProcessOutput(0, stdout: 'Fixed the type error.\n');
          },
        ).runner,
      ),
      dir,
    );
  },
  'verify-gave-up': () async {
    final dir = _codecRepo();
    return _normalized(
      await deputy(
        ['verify', '--agent', 'custom', '--rounds', '1', '--json'],
        directory: dir.path,
        processes: FakeTools(
          dir,
          analyses: [(_typeError, 3), (_typeError, 3)],
          agent: (call) async => const ProcessOutput(0, stdout: 'Tried.\n'),
        ).runner,
      ),
      dir,
    );
  },
  'error-tool-timed-out': () async {
    final dir = package(dartPubspec);
    writeFiles(dir, {'test/sheriff/cart_test.dart': 'void main() {}\n'});
    final partial = fixtureStream(
      'failing',
      dir.path,
    ).split('\n').take(14).join('\n');
    return _normalized(
      await deputy(
        ['verify', '--json'],
        directory: dir.path,
        processes: FakeTools(
          dir,
          testOutputs: [ProcessOutput(-15, stdout: partial, timedOut: true)],
        ).runner,
      ),
      dir,
    );
  },
  'error-verify-no-tests': () async {
    final dir = package(dartPubspec);
    return _normalized(
      await deputy(['verify', '--json'], directory: dir.path),
      dir,
    );
  },
  'verify-handed-off': () async {
    final dir = package(dartPubspec);
    writeFiles(dir, {'test/sheriff/codec_test.dart': 'void main() {}\n'});
    return _normalized(
      await deputy(
        ['verify', '--agent', 'print', '--json'],
        directory: dir.path,
        processes: FakeTools(dir, analyses: [(_typeError, 3)]).runner,
      ),
      dir,
    );
  },
  'error-package-no-lockfile': () async {
    final dir = gitPackage(
      {'test/sheriff/codec_test.dart': 'void main() {}\n'},
      deputyYaml: 'agent: custom\ncommand: fake-agent {brief} {project}\n',
      lockfile: false,
    );
    return _normalized(
      await deputy(
        ['verify', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: FakeProcessRunner.withGit(
          (call) async => const ProcessOutput(0),
        ),
      ),
      dir,
    );
  },
  'help-verify': () => deputy(['verify', '--help', '--json']),
  'doctor-ready': () async {
    final dir = readyPackage();
    return _normalized(
      await deputy(
        ['doctor', '--json'],
        directory: dir.path,
        processes: doctorTools(),
      ),
      dir,
    );
  },
  'doctor-blocked': () async {
    final dir = readyPackage(skills: const [], resolved: false);
    writeFiles(dir, {'lib/cart.dart': '// not committed\n'});
    return _normalized(
      await deputy(
        ['doctor', '--json'],
        directory: dir.path,
        processes: doctorTools(missing: {'claude'}),
      ),
      dir,
    );
  },
  'help-doctor': () => deputy(['doctor', '--help', '--json']),
  'brief-cart': () async {
    final dir = fixturePackage(['cart.dart']);
    final run = _normalized(
      await deputy(['brief', 'lib/cart.dart', '--json'], directory: dir.path),
      dir,
    );
    // The brief embeds the API sheet and the pattern catalogue, which
    // test/brief_test.dart checks. Recording them here would tie this
    // recording to every edit of the skill, so it keeps the first line.
    final json = run.json;
    final brief = json['brief']! as String;
    json['brief'] = '${brief.split('\n').first}\n… (the rest of the brief)';
    return Run(run.exitCode, jsonEncode(json), run.stderr, run.calls);
  },
  'help-brief': () => deputy(['brief', '--help', '--json']),
};

const _typeError =
    'ERROR|COMPILE_TIME_ERROR|INVALID_ASSIGNMENT|{root}/test/sheriff/'
    "codec_test.dart|11|28|10|A value of type 'Uint8List' can't be assigned "
    "to a variable of type 'int'.";

/// `deputy verify --json` without an agent, on a package with one test
/// file, with each test run replaying one of [tests].
Future<Run> _verify(
  List<(String, int)> tests, {
  List<(String, int)> analyses = const [],
}) async {
  final dir = package(dartPubspec);
  writeFiles(dir, {'test/sheriff/codec_test.dart': 'void main() {}\n'});
  return _normalized(
    await deputy(
      ['verify', '--json'],
      directory: dir.path,
      processes: FakeTools(dir, analyses: analyses, tests: tests).runner,
    ),
    dir,
  );
}

/// A committed package with `lib/codec.dart` and a test file, set up for
/// the custom agent.
Directory _codecRepo() => gitPackage({
  'lib/codec.dart': 'int twice(int x) => x * 2;\n',
  'test/sheriff/codec_test.dart': 'void main() {}\n',
  '.gitignore': '.dart_tool/\n',
}, deputyYaml: 'agent: custom\ncommand: fake-agent {brief} {project}\n');

/// A committed package with `lib/cart.dart`, set up for the custom agent.
Directory _cartRepo() => gitPackage({
  'lib/cart.dart': 'int total() => 1;\n',
  '.gitignore': '.dart_tool/\n',
}, deputyYaml: 'agent: custom\ncommand: fake-agent {brief} {project}\n');

/// A custom agent that writes [files] into the package, and real git.
FakeProcessRunner _fakeAgent(Map<String, String> files) =>
    FakeProcessRunner.withGit((call) async {
      writeFiles(Directory(call.arguments.last), files);
      return const ProcessOutput(0, stdout: 'Wrote the properties.\n');
    });

/// [run] with the temporary package root replaced by [_root].
Run _normalized(Run run, Directory dir) => Run(
  run.exitCode,
  run.stdout
      .replaceAll(p.normalize(dir.path), _root)
      // The guard names the directory it moves undone files to by the time.
      .replaceAll(
        RegExp(r'\.dart_tool/deputy/undone/[0-9-]+'),
        '.dart_tool/deputy/undone/20261224-120000-000',
      ),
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
        'deputy.generate/1',
        'deputy.verify/1',
        'deputy.doctor/1',
        'deputy.brief/1',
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

    group('reject a generate result', () {
      Map<String, Object?> recorded(String name) =>
          jsonDecode(
                File(p.join(_recorded.path, '$name.json')).readAsStringSync(),
              )
              as Map<String, Object?>;
      Map<String, Object?> firstTarget(Map<String, Object?> document) =>
          (document['targets']! as List).first as Map<String, Object?>;
      bool valid(Map<String, Object?> document) =>
          schemaFor('deputy.generate/1').validate(document).isValid;

      test('that is recorded as valid', () {
        expect(valid(recorded('generate-custom')), isTrue);
        expect(valid(recorded('generate-print')), isTrue);
      });

      test('with a change outside test/', () {
        final document = recorded('generate-custom');
        firstTarget(document)['changes'] = [
          {'path': 'lib/cart.dart', 'change': 'modified'},
        ];
        expect(valid(document), isFalse);
      });

      test('that handed off but lists changes', () {
        final document = recorded('generate-print');
        firstTarget(document)['changes'] = [];
        expect(valid(document), isFalse);
      });

      test('with a failed run', () {
        final document = recorded('generate-custom');
        final run = firstTarget(document)['run']! as Map<String, Object?>;
        run['status'] = 'failed';
        run['error'] = 'boom';
        expect(valid(document), isFalse);
      });
    });

    group('reject a verify result', () {
      Map<String, Object?> recorded(String name) =>
          jsonDecode(
                File(p.join(_recorded.path, '$name.json')).readAsStringSync(),
              )
              as Map<String, Object?>;
      bool valid(Map<String, Object?> document) =>
          schemaFor('deputy.verify/1').validate(document).isValid;
      Map<String, Object?> firstProperty(Map<String, Object?> document) =>
          ((document['tests']! as List).first as Map)['property']!
              as Map<String, Object?>;

      test('that is recorded as valid', () {
        for (final name in [
          'verify-passed',
          'verify-failed',
          'verify-load-error',
          'verify-compile-errors',
          'verify-fixed-by-agent',
          'verify-gave-up',
          'verify-handed-off',
        ]) {
          expect(valid(recorded(name)), isTrue, reason: name);
        }
      });

      test('that passed with analysis errors', () {
        final document = recorded('verify-passed');
        document['diagnostics'] = recorded(
          'verify-compile-errors',
        )['diagnostics'];
        expect(valid(document), isFalse);
      });

      test('that has compile errors and no error listed', () {
        final document = recorded('verify-compile-errors');
        document['diagnostics'] = [];
        expect(valid(document), isFalse);
      });

      test('with a failed property that has a verdict', () {
        final document = recorded('verify-failed');
        firstProperty(document)['verdict'] = 'tested';
        expect(valid(document), isFalse);
      });

      test('with a guard violation in a round', () {
        final document = recorded('verify-fixed-by-agent');
        final round = (document['agentRounds']! as List).first as Map;
        (round['guard']! as Map)['violations'] = [
          {'path': 'lib/codec.dart', 'change': 'modified'},
        ];
        expect(valid(document), isFalse);
      });

      test('embedded in a generate result', () {
        final document = recorded('generate-custom');
        final verify = document['verify']! as Map<String, Object?>;
        expect(
          schemaFor('deputy.generate/1').validate(document).isValid,
          isTrue,
        );
        verify['status'] = 'bogus';
        expect(
          schemaFor('deputy.generate/1').validate(document).isValid,
          isFalse,
        );
      });

      test('in a generate result whose next does not match it', () {
        bool valid(Map<String, Object?> document) =>
            schemaFor('deputy.generate/1').validate(document).isValid;
        final document = recorded('generate-custom');
        expect((document['verify']! as Map)['status'], 'passed');
        expect(document['next'], isNull);
        document['next'] = 'deputy verify test/sheriff/cart_test.dart';
        expect(valid(document), isFalse, reason: 'passed, with a next');
        document['verify'] = null;
        expect(valid(document), isTrue, reason: 'no verify, with a next');
        document['next'] = null;
        expect(valid(document), isFalse, reason: 'no verify and no next');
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
