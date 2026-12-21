import 'dart:io';

import 'package:deputy/src/host.dart';
import 'package:deputy/src/package.dart';
import 'package:deputy/src/verify/tools.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

/// A test file's content. The fake tools never read it.
const _testFile = 'void main() {}\n';

const _customYaml = 'agent: custom\ncommand: fake-agent {brief} {project}\n';

const _workspacePubspec = '''
name: workspace
environment:
  sdk: ^3.6.0
workspace:
  - packages/app
''';

const _memberPubspec = '''
name: app
environment:
  sdk: ^3.6.0
resolution: workspace
dev_dependencies:
  test: ^1.25.6
''';

const _typeError =
    'ERROR|COMPILE_TIME_ERROR|INVALID_ASSIGNMENT|{root}/test/sheriff/'
    "codec_test.dart|11|28|10|A value of type 'Uint8List' can't be assigned "
    "to a variable of type 'int'.";

void main() {
  group('without --agent', () {
    test('a passing run exits 0 and lists each test', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/passing_test.dart': _testFile});
      final tools = FakeTools(dir, tests: [('passing', 0)]);
      final run = await deputy(
        ['verify', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(run.exitCode, 0, reason: run.stderr);
      final json = run.json;
      expect(json['status'], 'passed');
      expect(json['files'], ['test/sheriff/passing_test.dart']);
      expect(json['next'], isNull);
      expect(json['totals'], {
        'tests': 3,
        'properties': 2,
        'passed': 3,
        'failed': 0,
        'healthCheck': 0,
        'skipped': 0,
        'didNotFinish': 0,
      });
      final tests = (json['tests']! as List).cast<Map<String, Object?>>();
      expect(
        tests.first['name'],
        'encode the encoded list is as long as the input',
      );
      expect(tests.first['file'], 'test/sheriff/passing_test.dart');
      expect(tests.first['line'], 7);
      final property = tests.first['property']! as Map<String, Object?>;
      expect(property['verdict'], 'tested');
      expect(property['seed'], '00000396');
      expect(tests.last['property'], isNull);
    });

    test('runs pub get, format, analyze and the tests, each with a '
        'timeout', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/passing_test.dart': _testFile});
      final tools = FakeTools(dir, tests: [('passing', 0)]);
      await deputy(['verify'], directory: dir.path, processes: tools.runner);

      expect(tools.runner.calls.map((c) => c.command.join(' ')), [
        // pub get comes first, so a fresh clone's analysis resolves.
        'dart pub get',
        'dart format test/sheriff/passing_test.dart',
        'dart analyze --format=machine test/sheriff/passing_test.dart',
        'dart test --reporter json test/sheriff/passing_test.dart',
      ]);
      expect(tools.runner.calls.map((c) => c.timeout), everyElement(isNotNull));
      expect(tools.runner.calls.last.environment, {'SHERIFF_REPORT': 'json'});
      expect(
        tools.runner.calls.map((c) => c.workingDirectory),
        everyElement(p.normalize(dir.path)),
      );
    });

    test('deletes .dart_tool/pub and .dart_tool/test before pub get', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {
        'test/sheriff/passing_test.dart': _testFile,
        '.dart_tool/pub/bin/test/test.dart-3.11.snapshot': 'planted',
        '.dart_tool/test/incremental_kernel.x': 'planted',
        '.dart_tool/deputy/scan.json': '{}',
      });
      final seen = <String, bool>{};
      final tools = FakeTools(
        dir,
        tests: [('passing', 0)],
        before: (call) {
          if (call.arguments.take(2).join(' ') == 'pub get') {
            seen['pub'] = Directory(
              p.join(dir.path, '.dart_tool', 'pub'),
            ).existsSync();
            seen['test'] = Directory(
              p.join(dir.path, '.dart_tool', 'test'),
            ).existsSync();
          }
        },
      );
      final run = await deputy(
        ['verify'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 0, reason: run.stderr);
      expect(seen, {'pub': false, 'test': false});
      expect(readFile(dir, '.dart_tool/deputy/scan.json'), '{}');
    });

    test("in a workspace member, also deletes the workspace root's "
        '.dart_tool/pub/bin', () async {
      final root = package(_workspacePubspec);
      writeFiles(root, {
        'packages/app/pubspec.yaml': _memberPubspec,
        'packages/app/test/sheriff/passing_test.dart': _testFile,
        '.dart_tool/pub/bin/test/test.dart-3.11.snapshot': 'planted',
        '.dart_tool/package_config.json': '{}',
      });
      final app = Directory(p.join(root.path, 'packages', 'app'));
      bool? seen;
      final tools = FakeTools(
        app,
        tests: [('passing', 0)],
        before: (call) {
          if (call.arguments.take(2).join(' ') == 'pub get') {
            seen = Directory(
              p.join(root.path, '.dart_tool', 'pub', 'bin'),
            ).existsSync();
          }
        },
      );
      final run = await deputy(
        ['verify'],
        directory: app.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 0, reason: run.stderr);
      expect(seen, isFalse);
      expect(readFile(root, '.dart_tool/package_config.json'), '{}');
    });

    test('failed properties exit 1, with counterexamples and steps', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/cart_test.dart': _testFile});
      final tools = FakeTools(dir, tests: [('failing', 1)]);
      final run = await deputy(
        ['verify', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(run.exitCode, 1, reason: run.stderr);
      final json = run.json;
      expect(json['status'], 'failed');
      expect(json['next'], 'deputy verify');
      final tests = {
        for (final t in (json['tests']! as List).cast<Map<String, Object?>>())
          t['file']: t,
      };
      final counter = tests['properties/counter_test.dart']!;
      expect(counter['status'], 'failed');
      final failure =
          (counter['property']! as Map<String, Object?>)['failure']!
              as Map<String, Object?>;
      expect(failure['counterexample'], isEmpty);
      expect(failure['steps'], hasLength(12));
      expect(
        failure['stepFailure'],
        "invariant 'count matches model' failed after step 12",
      );
      final codec =
          (tests['properties/codec_test.dart']!['property']!
                  as Map<String, Object?>)['failure']!
              as Map<String, Object?>;
      expect(codec['counterexample'], [
        {'label': 'xs', 'value': '[-1]'},
      ]);
      expect(codec['reproduce'], 'sheriff1:AgABAQ');
    });

    test('a test that fails after it completed exits 1', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/late_test.dart': _testFile});
      final tools = FakeTools(dir, tests: [('late', 1)]);
      final run = await deputy(
        ['verify', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(run.exitCode, 1, reason: run.stderr);
      expect(run.json['status'], 'failed');
      final tests = (run.json['tests']! as List).cast<Map<String, Object?>>();
      expect(tests.map((t) => t['status']), ['failed', 'failed', 'passed']);
      expect(
        tests.first['error'],
        startsWith('Bad state: late from the property'),
      );
      expect(
        (tests.first['property']! as Map)['verdict'],
        'tested',
        reason: 'the record says the property held; the error came later',
      );
    });

    test('a run that failed with no failed test is tool.failed', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/passing_test.dart': _testFile});
      final stream = fixtureStream('passing', dir.path).replaceFirst(
        '{"success":true,"type":"done"',
        '{"success":false,"type":"done"',
      );
      final tools = FakeTools(
        dir,
        testOutputs: [
          ProcessOutput(1, stdout: stream, stderr: 'Some tests failed.'),
        ],
      );
      final run = await deputy(
        ['verify', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'tool.failed');
      expect(
        run.error['message'],
        contains('no test or test file it ran failed'),
      );
    });

    test('prints failures for a person', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/cart_test.dart': _testFile});
      final tools = FakeTools(dir, tests: [('failing', 1)]);
      final run = await deputy(
        ['verify'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(run.exitCode, 1);
      expect(
        run.stdout,
        contains(
          'FAILED encode and decode decode undoes encode '
          '(properties/codec_test.dart:10)\n'
          '  xs = [-1]\n',
        ),
      );
      expect(run.stdout, contains('  Reproduce: sheriff1:AgABAQ\n'));
      expect(run.stdout, contains('  12. reset()\n'));
      expect(run.stdout, contains('4 properties: 4 failed.\n'));
      expect(run.stdout, contains("Don't change a failed property"));
    });

    test('counts skipped tests apart from the ones that passed', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/later_test.dart': _testFile});
      final tools = FakeTools(
        dir,
        testOutputs: [ProcessOutput(0, stdout: _skippedStream(dir))],
      );
      final run = await deputy(
        ['verify'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 0, reason: run.stderr);
      expect(run.stdout.trimRight().split('\n'), [
        'skipped later (test/sheriff/later_test.dart:3)',
        'No tests ran (1 test skipped).',
      ]);
    });

    test('analysis errors exit 2 and run no tests', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/codec_test.dart': _testFile});
      final tools = FakeTools(dir, analyses: [(_typeError, 3)]);
      final run = await deputy(
        ['verify', 'test/sheriff/codec_test.dart', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(run.exitCode, 2, reason: run.stderr);
      expect(run.json['status'], 'compile-errors');
      expect(run.json['diagnostics'], [
        {
          'file': 'test/sheriff/codec_test.dart',
          'line': 11,
          'column': 28,
          'code': 'invalid_assignment',
          'message':
              "A value of type 'Uint8List' can't be assigned to a variable of "
              "type 'int'.",
        },
      ]);
      expect(run.json['next'], 'deputy verify test/sheriff/codec_test.dart');
      expect(
        tools.runner.calls.where((c) => c.arguments.first == 'test'),
        isEmpty,
      );
    });

    test('a load error exits 2, as a compile error, not a failure', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/load_error_test.dart': _testFile});
      final tools = FakeTools(dir, tests: [('load_error', 1)]);
      final run = await deputy(
        ['verify', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(run.exitCode, 2, reason: run.stderr);
      expect(run.json['status'], 'compile-errors');
      expect(run.json['tests'], isEmpty);
      final error = (run.json['loadErrors']! as List).single as Map;
      expect(error['file'], 'test/sheriff/load_error_test.dart');
      expect(error['message'], contains('min is greater than max'));
    });

    test('a flutter package runs flutter analyze, pub and test', () async {
      final dir = package(flutterPubspec);
      writeFiles(dir, {
        'test/sheriff/a_test.dart': _testFile,
        'test/sheriff/b_test.dart': _testFile,
      });
      final tools = FakeTools(
        dir,
        streamRoot: '/home/me/fl_app',
        tests: [('flutter_mixed', 1)],
      );
      final run = await deputy(
        ['verify', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(tools.runner.calls.map((c) => c.command.join(' ')), [
        'flutter pub get',
        'dart format test/sheriff/a_test.dart test/sheriff/b_test.dart',
        'flutter analyze --no-pub --no-fatal-infos --no-fatal-warnings '
            'test/sheriff/a_test.dart test/sheriff/b_test.dart',
        'flutter test --no-pub --reporter json '
            '--dart-define=SHERIFF_REPORT=json test/sheriff/a_test.dart '
            'test/sheriff/b_test.dart',
      ]);
      expect(run.exitCode, 2);
      expect(run.json['status'], 'compile-errors');
      expect((run.json['loadErrors']! as List).map((e) => (e as Map)['file']), [
        'test/sheriff/a_test.dart',
        'test/sheriff/b_test.dart',
      ]);
      expect((run.json['package']! as Map)['flutter'], isTrue);
    });

    test("reads flutter analyze's errors", () async {
      final dir = package(flutterPubspec);
      writeFiles(dir, {'test/sheriff/b_test.dart': _testFile});
      final tools = FakeTools(
        dir,
        analyses: [
          (
            "  error • A value of type 'String' can't be assigned to a "
                "variable of type 'int' • test/sheriff/b_test.dart:6:19 • "
                'invalid_assignment\n\n1 issue found.\n',
            1,
          ),
        ],
      );
      final run = await deputy(
        ['verify', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 2);
      expect(
        (run.json['diagnostics']! as List).single,
        containsPair('file', 'test/sheriff/b_test.dart'),
      );
    });

    test('a test run past its timeout is stopped, naming the tests still '
        'running', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/cart_test.dart': _testFile});
      final partial = fixtureStream(
        'failing',
        dir.path,
      ).split('\n').take(14).join('\n');
      final tools = FakeTools(
        dir,
        testOutputs: [ProcessOutput(-15, stdout: partial, timedOut: true)],
      );
      final run = await deputy(
        ['verify', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(run.exitCode, 4);
      expect(run.error['code'], 'tool.timed_out');
      expect(
        run.error['message'],
        startsWith(
          '`dart test test/sheriff/cart_test.dart` did not finish within 30 '
          'minutes, so deputy stopped it. Still running: "Counter add and '
          'reset match a plain running sum"',
        ),
      );
    });

    test('a failing pub get is tool.failed', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/cart_test.dart': _testFile});
      final tools = FakeTools(
        dir,
        pub: const ProcessOutput(
          65,
          stderr: 'Unable to satisfy `pubspec.yaml` using `pubspec.lock`.',
        ),
      );
      final run = await deputy(
        ['verify', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'tool.failed');
      expect(
        run.error['message'],
        startsWith('`dart pub get` failed with exit code 65: Unable to'),
      );
      expect(run.error['hint'], contains('Run `dart pub get` yourself'));
    });

    test('no test files is verify.no_tests', () async {
      final dir = package(dartPubspec);
      final run = await deputy(['verify', '--json'], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'verify.no_tests');
      expect(run.error['hint'], contains('deputy generate lib/<file>.dart'));
      expect(run.calls, isEmpty);
    });

    test('test files that declare no tests are verify.no_tests', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/empty_test.dart': _testFile});
      final tools = FakeTools(
        dir,
        testOutputs: [
          const ProcessOutput(
            79,
            stdout: '{"success":true,"type":"done","time":1}\n',
            stderr: 'No tests were found.',
          ),
        ],
      );
      final run = await deputy(
        ['verify', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 64);
      expect(run.error['code'], 'verify.no_tests');
    });

    test('a missing test file is target.not_found', () async {
      final dir = package(dartPubspec);
      final run = await deputy([
        'verify',
        'test/nope_test.dart',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'target.not_found');
    });

    test('a directory stands for its _test.dart files', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {
        'test/a_test.dart': _testFile,
        'test/sheriff/b_test.dart': _testFile,
        'test/helpers.dart': '',
        'test/.hidden/c_test.dart': _testFile,
      });
      final tools = FakeTools(dir, tests: [('passing', 0)]);
      final run = await deputy(
        ['verify', 'test', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.json['files'], [
        'test/a_test.dart',
        'test/sheriff/b_test.dart',
      ]);
    });

    test('needs no git', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/passing_test.dart': _testFile});
      final tools = FakeTools(dir, tests: [('passing', 0)]);
      final run = await deputy(
        ['verify'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 0);
      expect(tools.runner.calls.where((c) => c.executable == 'git'), isEmpty);
    });
  });

  group('VerifyTools.workspaceRoot', () {
    test('is the nearest directory above a member that declares the '
        'workspace', () {
      final root = package(_workspacePubspec);
      writeFiles(root, {
        'packages/pubspec.yaml': 'name: not_a_workspace\n',
        'packages/app/pubspec.yaml': _memberPubspec,
      });
      final app = DartPackage.read(p.join(root.path, 'packages', 'app'));
      expect(VerifyTools.workspaceRoot(app), p.join(root.path));
      expect(VerifyTools.lockfilePath(app), p.join(root.path, 'pubspec.lock'));
    });

    test('is null for a package on its own, even inside a workspace', () {
      final root = package(_workspacePubspec);
      writeFiles(root, {'tools/gen/pubspec.yaml': 'name: gen\n'});
      final gen = DartPackage.read(p.join(root.path, 'tools', 'gen'));
      expect(VerifyTools.workspaceRoot(gen), isNull);
      expect(
        VerifyTools.lockfilePath(gen),
        p.join(root.path, 'tools', 'gen', 'pubspec.lock'),
      );
    });

    test('is null for a member with no workspace above it', () {
      final dir = package(_memberPubspec);
      expect(VerifyTools.workspaceRoot(DartPackage.read(dir.path)), isNull);
    });
  });

  group('with --agent', () {
    Directory repo({Map<String, String> files = const {}}) => gitPackage({
      'lib/codec.dart': 'int twice(int x) => x * 2;\n',
      'test/sheriff/codec_test.dart': _testFile,
      '.gitignore': '.dart_tool/\n',
      ...files,
    }, deputyYaml: _customYaml);

    test('sends analysis errors to the agent, and retries', () async {
      final dir = repo();
      final tools = FakeTools(
        dir,
        analyses: [(_typeError, 3), ('', 0)],
        tests: [('passing', 0)],
        agent: (call) async {
          writeFiles(Directory(call.arguments.last), {
            'test/sheriff/codec_test.dart': '// fixed\n$_testFile',
          });
          return const ProcessOutput(0, stdout: 'Fixed the type error.\n');
        },
      );
      final run = await deputy(
        ['verify', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(run.exitCode, 0, reason: run.stderr);
      expect(run.json['status'], 'passed');
      expect(run.json['agent'], 'custom');
      expect(run.json['rounds'], {'used': 1, 'limit': 3});
      final round = (run.json['agentRounds']! as List).single as Map;
      expect(round['round'], 1);
      expect(round['reason'], 'analysis');
      expect(round['brief'], '.dart_tool/deputy/briefs/verify-round-1.md');
      expect((round['run']! as Map)['status'], 'succeeded');
      expect((round['guard']! as Map)['phase'], 'compile-fix');
      expect((round['guard']! as Map)['allowed'], [
        {'path': 'test/sheriff/codec_test.dart', 'change': 'modified'},
      ]);

      final brief = readFile(
        dir,
        '.dart_tool/deputy/briefs/verify-round-1.md',
      )!;
      expect(brief, startsWith('# Fix the property tests: round 1 of 3\n'));
      expect(
        brief,
        contains(
          "- `test/sheriff/codec_test.dart:11:28`: A value of type "
          "'Uint8List' can't be assigned to a variable of type 'int'. "
          '(`invalid_assignment`)',
        ),
      );
      expect(brief, contains("don't weaken or delete a property"));
    });

    test('runs pub get --enforce-lockfile', () async {
      final dir = repo();
      final tools = FakeTools(dir, tests: [('passing', 0)]);
      final run = await deputy(
        ['verify', '--agent', 'custom'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 0, reason: run.stderr);
      expect(
        tools.runner.calls.map((c) => c.command.join(' ')),
        contains('dart pub get --enforce-lockfile'),
      );
    });

    test('needs a pubspec.lock', () async {
      final dir = gitPackage(
        {'test/sheriff/codec_test.dart': _testFile},
        deputyYaml: _customYaml,
        lockfile: false,
      );
      final tools = FakeTools(dir, tests: [('passing', 0)]);
      final run = await deputy(
        ['verify', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'package.no_lockfile');
      expect(
        run.error['hint'],
        'Run `dart pub get` and commit pubspec.lock first. Then run '
        '`deputy verify --agent custom` again.',
      );
      expect(tools.runner.calls.where((c) => c.executable != 'git'), isEmpty);
    });

    test('checks the work tree again before running the tests', () async {
      final dir = repo();
      final tools = FakeTools(
        dir,
        analyses: [(_typeError, 3), ('', 0)],
        tests: [('passing', 0)],
        agent: (call) async => const ProcessOutput(0),
      );
      await deputy(
        ['verify', '--agent', 'custom'],
        directory: dir.path,
        processes: tools.runner,
      );
      final calls = tools.runner.calls.map((c) => c.command.join(' ')).toList();
      final agent = calls.lastIndexWhere((c) => c.startsWith('fake-agent'));
      final testRun = calls.indexWhere((c) => c.startsWith('dart test'));
      expect(
        calls.sublist(agent, testRun).where((c) => c.contains(' status ')),
        isNotEmpty,
      );
    });

    test('sends load errors to the agent', () async {
      final dir = repo();
      final tools = FakeTools(
        dir,
        tests: [('load_error', 1), ('passing', 0)],
        agent: (call) async => const ProcessOutput(0),
      );
      final run = await deputy(
        ['verify', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 0, reason: run.stderr);
      final round = (run.json['agentRounds']! as List).single as Map;
      expect(round['reason'], 'load');
      expect(
        readFile(dir, '.dart_tool/deputy/briefs/verify-round-1.md'),
        contains('integers(min: 63, max: 0): min is greater than max.'),
      );
    });

    test('stops with 2 when the errors outlast the rounds', () async {
      final dir = repo();
      var runs = 0;
      final tools = FakeTools(
        dir,
        analyses: [for (var i = 0; i < 3; i++) (_typeError, 3)],
        agent: (call) async {
          runs++;
          return const ProcessOutput(0, stdout: 'Tried.\n');
        },
      );
      final run = await deputy(
        ['verify', '--agent', 'custom', '--rounds', '2', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(run.exitCode, 2, reason: run.stderr);
      expect(runs, 2);
      expect(run.json['status'], 'compile-errors');
      expect(run.json['rounds'], {'used': 2, 'limit': 2});
      expect(run.json['agentRounds'], hasLength(2));
      expect(run.json['diagnostics'], hasLength(1));
      expect(run.json['next'], 'deputy verify --agent custom --rounds 2');
      expect(
        run.stderr,
        contains('the custom agent had 2 rounds to fix the errors'),
      );
    });

    test('--rounds 0 calls no agent', () async {
      final dir = repo();
      final tools = FakeTools(dir, analyses: [(_typeError, 3)]);
      final run = await deputy(
        ['verify', '--agent', 'custom', '--rounds', '0'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 2);
      expect(
        tools.runner.agentCalls.where((c) => c.executable == 'fake-agent'),
        isEmpty,
      );
      expect(run.stdout, contains('after 0 of 0 rounds with the custom agent'));
    });

    test('a compile-fix agent that edits lib/ is undone, exit 3', () async {
      final dir = repo();
      final tools = FakeTools(
        dir,
        analyses: [(_typeError, 3)],
        agent: (call) async {
          writeFiles(Directory(call.arguments.last), {
            'lib/codec.dart': 'int twice(int x) => 0;\n',
          });
          return const ProcessOutput(0);
        },
      );
      final run = await deputy(
        ['verify', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 3);
      expect(run.error['code'], 'guard.outside_test');
      expect(run.error['message'], contains('During compile-fix'));
      expect(readFile(dir, 'lib/codec.dart'), 'int twice(int x) => x * 2;\n');
      // The report keeps the violation, though the error ended the run.
      final report = readReport(dir);
      expect(report['status'], 'error');
      expect((report['error']! as Map)['code'], 'guard.outside_test');
      final guard = (report['guard']! as List).single as Map;
      expect(guard['phase'], 'compile-fix');
      expect(
        (guard['violations']! as List).single,
        containsPair('path', 'lib/codec.dart'),
      );
      expect(
        readFile(dir, '.dart_tool/deputy/report.md'),
        contains('lib/codec.dart (modified) (outside): undone'),
      );
    });

    test('an agent that deletes a test file stops the run, exit 3', () async {
      final dir = repo();
      final tools = FakeTools(
        dir,
        analyses: [(_typeError, 3)],
        agent: (call) async {
          File(
            p.join(call.arguments.last, 'test', 'sheriff', 'codec_test.dart'),
          ).deleteSync();
          return const ProcessOutput(0, stdout: 'Removed the broken file.\n');
        },
      );
      final run = await deputy(
        ['verify', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 3, reason: run.stderr);
      expect(run.error['code'], 'guard.test_deleted');
      expect(
        run.error['message'],
        contains(
          'deleted a test file deputy was verifying: '
          'test/sheriff/codec_test.dart',
        ),
      );
      expect(
        run.error['hint'],
        startsWith(
          'Bring it back with `git checkout -- test/sheriff/codec_test.dart`.',
        ),
      );
      expect(
        tools.runner.calls.where((c) => c.arguments.first == 'analyze'),
        hasLength(1),
        reason: 'verify stops before analyzing a missing file',
      );
    });

    test('an uncommitted test file the agent deleted cannot come back from '
        'git', () async {
      final dir = repo();
      writeFiles(dir, {'test/sheriff/new_test.dart': _testFile});
      final tools = FakeTools(
        dir,
        analyses: [(_typeError, 3)],
        agent: (call) async {
          File(
            p.join(call.arguments.last, 'test', 'sheriff', 'new_test.dart'),
          ).deleteSync();
          return const ProcessOutput(0);
        },
      );
      final run = await deputy(
        ['verify', 'test/sheriff/new_test.dart', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 3);
      expect(
        run.error['hint'],
        startsWith(
          'test/sheriff/new_test.dart was never committed, so git can\'t '
          'bring it back',
        ),
      );
    });

    test('locks the file of a property that failed while another file did '
        'not load', () async {
      final dir = gitPackage(
        {
          'lib/twice.dart': 'int twice(int x) => x * 2;\n',
          'test/sheriff/a_test.dart': _testFile,
          'test/sheriff/b_test.dart': _testFile,
          '.gitignore': '.dart_tool/\n',
        },
        deputyYaml: _customYaml,
        pubspec: flutterPubspec,
      );
      final tools = FakeTools(
        dir,
        streamRoot: '/home/me/fl_app',
        tests: [('flutter_mixed', 1)],
        agent: (call) async {
          writeFiles(Directory(call.arguments.last), {
            'test/sheriff/a_test.dart': '// weakened\n$_testFile',
          });
          return const ProcessOutput(0);
        },
      );
      final run = await deputy(
        ['verify', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      final brief = readFile(
        dir,
        '.dart_tool/deputy/briefs/verify-round-1.md',
      )!;
      expect(
        brief,
        contains(
          "- Don't change these files: each holds a property that failed, and "
          'only a\n  person may change it (`deputy approve`):\n'
          '  - `test/sheriff/a_test.dart`\n- Fix only',
        ),
      );
      expect(run.exitCode, 3, reason: run.stderr);
      expect(run.error['code'], 'guard.protected_file');
      expect(readFile(dir, 'test/sheriff/a_test.dart'), _testFile);
    });

    test('a failing agent is agent.failed', () async {
      final dir = repo();
      final tools = FakeTools(
        dir,
        analyses: [(_typeError, 3)],
        agent: (call) async => const ProcessOutput(1, stderr: 'quota\n'),
      );
      final run = await deputy(
        ['verify', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'agent.failed');
      expect(run.error['message'], contains('compile-fix round 1'));
    });

    test('needs a clean work tree', () async {
      final dir = repo();
      writeFiles(dir, {'lib/codec.dart': '// not committed\n'});
      final run = await deputy(
        ['verify', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: FakeTools(dir).runner,
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'git.uncommitted_changes');
      expect(run.error['hint'], contains('`deputy verify --agent custom`'));
    });

    test('needs the test files under test/', () async {
      final dir = repo(files: {'properties/codec_test.dart': _testFile});
      final run = await deputy([
        'verify',
        'properties/codec_test.dart',
        '--agent',
        'custom',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'usage.invalid');
      expect(run.error['message'], contains('properties/codec_test.dart'));
    });

    test('print tells a person to hand over the brief', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/codec_test.dart': _testFile});
      final tools = FakeTools(dir, analyses: [(_typeError, 3)]);
      final run = await deputy(
        ['verify', '--agent', 'print', '--rounds', '2'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 2);
      expect(
        run.stdout.trimRight().split('\n').last,
        'Next: give your agent the brief at '
        '.dart_tool/deputy/briefs/verify-round-1.md, or fix the errors '
        'yourself, then check the tests with `deputy verify`.',
      );
    });

    test('print writes the brief and stops, without git', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'test/sheriff/codec_test.dart': _testFile});
      final tools = FakeTools(dir, analyses: [(_typeError, 3)]);
      final run = await deputy(
        ['verify', '--agent', 'print', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 2);
      final round = (run.json['agentRounds']! as List).single as Map;
      expect((round['run']! as Map)['status'], 'handed-off');
      expect(round['guard'], isNull);
      expect(run.json['rounds'], {'used': 0, 'limit': 3});
      expect(readFile(dir, round['brief']! as String), contains('round 1'));
      // Whoever takes the brief checks the fix without an agent.
      expect(run.json['next'], 'deputy verify');
      expect(tools.runner.calls.where((c) => c.executable == 'git'), isEmpty);
      // Without an agent that runs, there's no pubspec.lock to keep to.
      expect(
        tools.runner.calls.map((c) => c.command.join(' ')),
        isNot(contains('dart pub get --enforce-lockfile')),
      );
    });
  });

  group('generate', () {
    Directory repo() => gitPackage({
      'lib/codec.dart': 'int twice(int x) => x * 2;\n',
      '.gitignore': '.dart_tool/\n',
    }, deputyYaml: _customYaml);

    FakeTools tools(Directory dir, List<(String, int)> tests) => FakeTools(
      dir,
      tests: tests,
      agent: (call) async {
        writeFiles(Directory(call.arguments.last), {
          'test/sheriff/codec_test.dart': _testFile,
        });
        return const ProcessOutput(0, stdout: 'Wrote the properties.\n');
      },
    );

    test('verifies the test files the agent wrote', () async {
      final dir = repo();
      final fake = tools(dir, [('passing', 0)]);
      final run = await deputy(
        ['generate', 'lib/codec.dart', '--json'],
        directory: dir.path,
        processes: fake.runner,
      );
      expect(run.exitCode, 0, reason: run.stderr);
      final verify = run.json['verify']! as Map<String, Object?>;
      expect(verify['status'], 'passed');
      expect(verify['files'], ['test/sheriff/codec_test.dart']);
      expect(verify['agent'], 'custom');
      expect(
        fake.runner.calls.map((c) => c.command.join(' ')),
        contains('dart test --reporter json test/sheriff/codec_test.dart'),
      );
    });

    test('needs a pubspec.lock before the agent writes anything', () async {
      final dir = gitPackage(
        {'lib/codec.dart': 'int twice(int x) => x * 2;\n'},
        deputyYaml: _customYaml,
        lockfile: false,
      );
      final fake = tools(dir, [('passing', 0)]);
      final run = await deputy(
        ['generate', 'lib/codec.dart', '--json'],
        directory: dir.path,
        processes: fake.runner,
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'package.no_lockfile');
      expect(fake.runner.agentCalls, isEmpty);
      expect(readFile(dir, 'test/sheriff/codec_test.dart'), isNull);
    });

    test('exits 1 when a property fails', () async {
      final dir = repo();
      final run = await deputy(
        ['generate', 'lib/codec.dart', '--json'],
        directory: dir.path,
        processes: tools(dir, [('failing', 1)]).runner,
      );
      expect(run.exitCode, 1, reason: run.stderr);
      expect((run.json['verify']! as Map)['status'], 'failed');
      expect(run.json['next'], 'deputy verify test/sheriff/codec_test.dart');
    });

    test('print verifies nothing', () async {
      final dir = repo();
      final fake = FakeTools(dir);
      final run = await deputy(
        ['generate', 'lib/codec.dart', '--agent', 'print', '--json'],
        directory: dir.path,
        processes: fake.runner,
      );
      expect(run.exitCode, 0);
      expect(run.json['verify'], isNull);
      expect(fake.runner.calls, isEmpty);
    });
  });
}

/// A `dart test --reporter json` stream for one file whose only test is
/// skipped.
String _skippedStream(Directory dir) {
  final url = Uri.file(p.join(dir.path, 'test/sheriff/later_test.dart'));
  return [
    '{"suite":{"id":0,"platform":"vm","path":"test/sheriff/later_test.dart"},'
        '"type":"suite","time":0}',
    '{"test":{"id":1,"name":"loading test/sheriff/later_test.dart",'
        '"suiteID":0,"groupIDs":[],"metadata":{"skip":false,"skipReason":null},'
        '"line":null,"column":null,"url":null},"type":"testStart","time":0}',
    '{"testID":1,"result":"success","skipped":false,"hidden":true,'
        '"type":"testDone","time":1}',
    '{"test":{"id":2,"name":"later","suiteID":0,"groupIDs":[3],'
        '"metadata":{"skip":true,"skipReason":"not yet"},"line":3,"column":3,'
        '"url":"$url"},"type":"testStart","time":2}',
    '{"testID":2,"result":"success","skipped":true,"hidden":false,'
        '"type":"testDone","time":3}',
    '{"success":true,"type":"done","time":4}',
  ].join('\n');
}
