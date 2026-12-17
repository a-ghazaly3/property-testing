import 'dart:io';

import 'package:deputy/src/config.dart';
import 'package:deputy/src/host.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

String _pubAddArgument(String ref) =>
    'dev:sheriff@{"git":{"url":"https://github.com/a-ghazaly3/property-testing.git",'
    '"path":"sheriff","ref":"$ref"}}';

String _read(Directory dir, String name) =>
    File(p.join(dir.path, name)).readAsStringSync();

bool _exists(Directory dir, String name) =>
    File(p.join(dir.path, name)).existsSync();

void main() {
  group('a fresh Dart package', () {
    test('gets deputy.yaml and sheriff through dart pub add', () async {
      final dir = package(dartPubspec);
      final run = await deputy(['init', '--json'], directory: dir.path);

      expect(run.exitCode, 0);
      expect(run.calls, hasLength(1));
      expect(run.calls.single.command, [
        'dart',
        'pub',
        'add',
        _pubAddArgument('main'),
      ]);
      expect(run.calls.single.workingDirectory, p.normalize(dir.path));

      expect(_read(dir, 'deputy.yaml'), DeputyConfig.template());
      expect(_read(dir, 'pubspec.yaml'), contains('sheriff:'));

      final json = run.json;
      expect(json['package'], {
        'name': 'my_app',
        'root': p.normalize(dir.path),
        'flutter': false,
      });
      expect(json['config'], {
        'path': 'deputy.yaml',
        'status': 'created',
        'agent': 'claude',
      });
      final sheriff = json['sheriff'] as Map<String, Object?>;
      expect(sheriff['status'], 'added');
      expect(sheriff['command'], run.calls.single.command);
      expect(sheriff['dependency'], {
        'section': 'dev_dependencies',
        'source': 'git',
        'url': 'https://github.com/a-ghazaly3/property-testing.git',
        'path': 'sheriff',
        'ref': 'main',
        'version': null,
      });
      expect(json['changed'], isTrue);
      expect(run.stderr, contains('deputy: adding sheriff: dart pub add'));
    });

    test('says what it did, without --json', () async {
      final dir = package(dartPubspec);
      final run = await deputy(['init'], directory: dir.path);
      expect(run.exitCode, 0);
      expect(run.stdout, '''
deputy.yaml: created (agent: claude)
sheriff: added (git ref main, in dev_dependencies) with `dart pub add`
Next: write sheriff properties under test/sheriff/ and run them with `dart test`.
''');
      expect(run.stdout, isNot(contains('\x1B[')));
    });

    test('--ref and --agent are used', () async {
      final dir = package(dartPubspec);
      final run = await deputy([
        'init',
        '--ref',
        'v0.1.0',
        '--agent',
        'print',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 0);
      expect(run.calls.single.arguments.last, _pubAddArgument('v0.1.0'));
      expect(
        DeputyConfig.parse(_read(dir, 'deputy.yaml')).agent,
        AgentName.print,
      );
      expect((run.json['config'] as Map)['agent'], 'print');
    });

    test('--agent custom reminds the user to set command', () async {
      final dir = package(dartPubspec);
      final run = await deputy([
        'init',
        '--agent',
        'custom',
      ], directory: dir.path);
      expect(run.exitCode, 0);
      expect(run.stderr, contains('set `command` in deputy.yaml'));
    });

    test('a pubspec without dev_dependencies', () async {
      final dir = package('name: tiny\nenvironment:\n  sdk: ^3.5.0\n');
      final run = await deputy(['init', '--json'], directory: dir.path);
      expect(run.exitCode, 0);
      expect((run.json['sheriff'] as Map)['status'], 'added');
    });
  });

  group('running init again', () {
    test('changes nothing, runs nothing, and says so', () async {
      final dir = package(dartPubspec);
      expect((await deputy(['init'], directory: dir.path)).exitCode, 0);
      final pubspec = _read(dir, 'pubspec.yaml');
      final config = _read(dir, 'deputy.yaml');

      final again = await deputy(['init', '--json'], directory: dir.path);
      expect(again.exitCode, 0);
      expect(again.calls, isEmpty);
      expect(_read(dir, 'pubspec.yaml'), pubspec);
      expect(_read(dir, 'deputy.yaml'), config);
      expect((again.json['config'] as Map)['status'], 'unchanged');
      expect((again.json['sheriff'] as Map)['status'], 'unchanged');
      expect((again.json['sheriff'] as Map)['command'], isNull);
      expect(again.json['changed'], isFalse);

      final human = await deputy(['init'], directory: dir.path);
      expect(human.stdout, '''
deputy.yaml: already there (agent: claude), unchanged
sheriff: already a dependency (git ref main, in dev_dependencies), unchanged
Already set up: nothing changed.
''');
    });

    test('with the same --ref and --agent is still a no-op', () async {
      final dir = package(dartPubspec);
      final args = ['init', '--ref', 'main', '--agent', 'claude'];
      await deputy(args, directory: dir.path);
      final again = await deputy([...args, '--json'], directory: dir.path);
      expect(again.exitCode, 0);
      expect(again.json['changed'], isFalse);
      expect(again.calls, isEmpty);
    });

    test('keeps an existing deputy.yaml, comments and all', () async {
      const custom = '# ours\nagent: print\nrounds: 1\n';
      final dir = package(dartPubspec, deputyYaml: custom);
      final run = await deputy(['init', '--json'], directory: dir.path);
      expect(run.exitCode, 0);
      expect(_read(dir, 'deputy.yaml'), custom);
      expect(run.json['config'], {
        'path': 'deputy.yaml',
        'status': 'unchanged',
        'agent': 'print',
      });
      expect((run.json['sheriff'] as Map)['status'], 'added');
    });

    test(
      'keeps any existing sheriff dependency when --ref is not given',
      () async {
        final dir = package(
          dartPubspec.replaceFirst(
            'dev_dependencies:\n',
            'dev_dependencies:\n  sheriff:\n    path: ../sheriff\n',
          ),
        );
        final run = await deputy(['init', '--json'], directory: dir.path);
        expect(run.exitCode, 0);
        expect(run.calls, isEmpty);
        final sheriff = run.json['sheriff'] as Map<String, Object?>;
        expect(sheriff['status'], 'unchanged');
        expect((sheriff['dependency'] as Map)['source'], 'path');
        expect((run.json['config'] as Map)['status'], 'created');
      },
    );

    test('accepts sheriff in dependencies too', () async {
      final dir = package(
        dartPubspec.replaceFirst(
          'dependencies:\n  path',
          'dependencies:\n  sheriff: ^0.1.0\n  path',
        ),
      );
      final run = await deputy(['init', '--json'], directory: dir.path);
      expect(run.exitCode, 0);
      expect(run.calls, isEmpty);
      expect(
        (run.json['sheriff'] as Map)['dependency'],
        containsPair('section', 'dependencies'),
      );
    });
  });

  group('a Flutter package', () {
    test('gets flutter pub add', () async {
      final dir = package(flutterPubspec);
      final run = await deputy(['init', '--json'], directory: dir.path);
      expect(run.exitCode, 0);
      expect(run.calls.single.command, [
        'flutter',
        'pub',
        'add',
        _pubAddArgument('main'),
      ]);
      expect((run.json['package'] as Map)['flutter'], isTrue);

      final again = await deputy(['init'], directory: dir.path);
      expect(again.calls, isEmpty);
      expect(again.stdout, contains('Already set up'));
    });

    test(
      'is detected from a dev_dependency on the flutter SDK alone',
      () async {
        final dir = package('''
name: logic_only
environment:
  sdk: ^3.5.0
dev_dependencies:
  flutter_test:
    sdk: flutter
''');
        final run = await deputy(['init', '--json'], directory: dir.path);
        expect(run.calls.single.executable, 'flutter');
      },
    );

    test('says flutter test in the next step', () async {
      final dir = package(flutterPubspec);
      final run = await deputy(['init'], directory: dir.path);
      expect(run.stdout, contains('`flutter test`'));
      expect(run.stdout, contains('with `flutter pub add`'));
    });
  });

  group('refuses, and changes nothing,', () {
    test('when --skills is given (ticket B12)', () async {
      final dir = package(dartPubspec);
      final run = await deputy([
        'init',
        '--skills',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'command.not_implemented');
      expect(run.error['hint'], 'Run `deputy init` without `--skills`.');
      expect(run.calls, isEmpty);
      expect(_exists(dir, 'deputy.yaml'), isFalse);
    });

    test('outside a package', () async {
      final dir = Directory.systemTemp.createTempSync('deputy_empty_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final run = await deputy(['init', '--json'], directory: dir.path);
      expect(run.exitCode, 4);
      expect(run.error['code'], 'package.not_found');
      expect(run.error['hint'], contains('cd my_app && deputy init'));
      expect(_exists(dir, 'deputy.yaml'), isFalse);
    });

    test('with an unreadable pubspec', () async {
      final dir = package('- not\n- a map\n');
      final run = await deputy(['init', '--json'], directory: dir.path);
      expect(run.exitCode, 4);
      expect(run.error['code'], 'package.invalid_pubspec');
    });

    test('when deputy.yaml is invalid', () async {
      final dir = package(dartPubspec, deputyYaml: 'agent: claude\nround: 3\n');
      final run = await deputy(['init', '--json'], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'config.unknown_key');
      expect(run.calls, isEmpty);
    });

    test('when --agent differs from deputy.yaml', () async {
      final dir = package(dartPubspec, deputyYaml: 'agent: print\n');
      final run = await deputy([
        'init',
        '--agent',
        'claude',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'init.agent_differs');
      expect(run.error['hint'], contains('`agent: claude`'));
      expect(run.calls, isEmpty);
      expect(_read(dir, 'deputy.yaml'), 'agent: print\n');
    });

    test('when --ref differs from the sheriff dependency', () async {
      final dir = package(dartPubspec);
      await deputy(['init', '--ref', 'main'], directory: dir.path);
      final pubspec = _read(dir, 'pubspec.yaml');
      final run = await deputy([
        'init',
        '--ref',
        'v0.1.0',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'init.sheriff_differs');
      expect(run.error['message'], contains('git ref main'));
      expect(
        run.error['hint'],
        "To switch, run `dart pub add '${_pubAddArgument('v0.1.0')}'`. To "
        'keep it, run `deputy init` without --ref.',
      );
      expect(run.calls, isEmpty);
      expect(_read(dir, 'pubspec.yaml'), pubspec);
    });

    test('when --ref is not a git ref', () async {
      final dir = package(dartPubspec);
      final run = await deputy([
        'init',
        '--ref',
        'main"}}',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'usage.invalid');
      expect(run.calls, isEmpty);
    });

    test('when pub fails, and shows what pub said', () async {
      final dir = package(dartPubspec);
      final pubspec = _read(dir, 'pubspec.yaml');
      final run = await deputy(
        ['init', '--json'],
        directory: dir.path,
        processes: FakeProcessRunner(
          onRun: (_) async => const ProcessOutput(
            69,
            stdout: 'Resolving dependencies...',
            stderr:
                'Because my_app depends on sheriff from git which '
                "doesn't exist (Could not find git ref 'v9'), version solving "
                'failed.\n',
          ),
        ),
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'tool.failed');
      expect(run.error['message'], contains('failed with exit code 69'));
      expect(run.error['message'], contains("Could not find git ref 'v9'"));
      expect(run.error['hint'], contains('deputy init'));
      expect(_exists(dir, 'deputy.yaml'), isFalse);
      expect(_read(dir, 'pubspec.yaml'), pubspec);
    });

    test('when the tool is missing', () async {
      final dir = package(flutterPubspec);
      final run = await deputy(
        ['init', '--json'],
        directory: dir.path,
        processes: FakeProcessRunner(
          onRun: (call) => throw ProcessException(
            call.executable,
            call.arguments,
            'No such file or directory',
            2,
          ),
        ),
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'tool.not_found');
      expect(run.error['message'], contains('Flutter package'));
      expect(run.error['hint'], contains('Install the Flutter SDK'));
      expect(_exists(dir, 'deputy.yaml'), isFalse);
    });

    test('when pub succeeds but adds nothing', () async {
      final dir = package(dartPubspec);
      final run = await deputy(
        ['init', '--json'],
        directory: dir.path,
        processes: FakeProcessRunner(
          onRun: (_) async => const ProcessOutput(0),
        ),
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'tool.failed');
      expect(_exists(dir, 'deputy.yaml'), isFalse);
    });
  });

  test('never prompts: works with no terminal at all', () async {
    final dir = package(dartPubspec);
    final run = await deputy(
      ['init'],
      directory: dir.path,
      terminal: false,
      stdinTerminal: false,
    );
    expect(run.exitCode, 0);
  });
}
