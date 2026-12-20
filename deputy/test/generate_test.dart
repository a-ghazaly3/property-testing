import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:deputy/src/commands/generate.dart';
import 'package:deputy/src/host.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

const _cart =
    'int total(List<int> prices) => prices.fold(0, (a, b) => a + b);\n';

const _customYaml = 'agent: custom\ncommand: fake-agent {brief} {project}\n';

/// A committed package with `lib/cart.dart`, set up for the custom agent.
Directory _package({String deputyYaml = _customYaml, String? pubspec}) =>
    gitPackage(
      {'lib/cart.dart': _cart, '.gitignore': '.dart_tool/\n'},
      deputyYaml: deputyYaml,
      pubspec: pubspec ?? 'name: my_app\nenvironment:\n  sdk: ^3.5.0\n',
    );

/// A fake agent that writes [files] into the package it's given as
/// `{project}`, then prints [say] and exits with [exitCode].
FakeProcessRunner _agent(
  Map<String, String> files, {
  List<String> delete = const [],
  String say = 'Wrote the properties.',
  int exitCode = 0,
}) => FakeProcessRunner.withGit((call) async {
  final project = Directory(call.arguments.last);
  writeFiles(project, files);
  for (final path in delete) {
    File(p.join(project.path, path)).deleteSync();
  }
  return ProcessOutput(exitCode, stdout: '$say\n', stderr: 'agent failed\n');
});

/// The one folder deputy moved new files into, relative to [dir].
String _undone(Directory dir) {
  final runs = Directory(
    p.join(dir.path, '.dart_tool', 'deputy', 'undone'),
  ).listSync();
  expect(runs, hasLength(1));
  return p.posix.join('.dart_tool/deputy/undone', p.basename(runs.single.path));
}

void main() {
  group('a fake agent that edits lib/', () {
    test('is undone, and deputy exits with 3', () async {
      final dir = _package();
      final run = await deputy(
        ['generate', 'lib/cart.dart', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: _agent({
          'lib/cart.dart': 'int total(List<int> prices) => 0;\n',
          'lib/helper.dart': '// new\n',
          'test/sheriff/cart_test.dart': 'void main() {}\n',
        }),
      );

      expect(run.exitCode, 3);
      expect(run.json['command'], 'generate');
      expect(run.error['code'], 'guard.outside_test');
      expect(
        run.error['message'],
        'The agent made 2 changes it may not make: lib/cart.dart '
        '(modified), lib/helper.dart (added). During generation, an agent may '
        'change only test/. deputy undid every change. It moved the new file '
        'to ${_undone(dir)}/.',
      );
      expect(
        run.error['hint'],
        'Run `deputy generate lib/cart.dart --agent custom` again. To change '
        'files outside test/, make the change yourself and commit it first. '
        'The new file the agent made is in ${_undone(dir)}/: copy back '
        'anything of yours.',
      );
      expect(readFile(dir, '${_undone(dir)}/lib/helper.dart'), '// new\n');
      expect(readFile(dir, 'lib/cart.dart'), _cart);
      expect(readFile(dir, 'lib/helper.dart'), isNull);
      expect(readFile(dir, 'test/sheriff/cart_test.dart'), isNotNull);
      expect(git(dir, ['status', '--porcelain', '--', 'lib']), isEmpty);
      expect(
        run.stderr,
        contains(
          'deputy: guard: lib/cart.dart was modified (outside test/); undone',
        ),
      );
    });

    test('is undone when it fails too, and the violation wins', () async {
      final dir = _package();
      final run = await deputy(
        ['generate', 'lib/cart.dart', '--json'],
        directory: dir.path,
        processes: _agent({'lib/cart.dart': '// broken\n'}, exitCode: 1),
      );
      expect(run.exitCode, 3);
      expect(run.error['code'], 'guard.outside_test');
      expect(readFile(dir, 'lib/cart.dart'), _cart);
    });

    test(
      'through the real executable and a real agent process',
      () async {
        // A package directory a shell would misread, to show no shell runs.
        final parent = Directory.systemTemp.createTempSync('deputy_real_');
        addTearDown(() => parent.deleteSync(recursive: true));
        final dir = Directory(p.join(parent.path, r'my app; $(touch pwned)'))
          ..createSync();
        writeFiles(dir, {
          'pubspec.yaml': 'name: my_app\nenvironment:\n  sdk: ^3.5.0\n',
          'pubspec.lock': pubspecLock,
          'lib/cart.dart': _cart,
          '.gitignore': '.dart_tool/\n',
        });
        final agent = File(p.join(parent.path, 'agent.dart'))
          ..writeAsStringSync(r'''
import 'dart:io';

void main(List<String> args) {
  final brief = File(args[0]).readAsStringSync();
  if (!brief.contains('lib/cart.dart')) exit(9);
  final project = args[1];
  File('$project/lib/cart.dart').writeAsStringSync('int total(_) => 0;\n');
  Directory('$project/test/sheriff').createSync(recursive: true);
  File('$project/test/sheriff/cart_test.dart')
      .writeAsStringSync('void main() {}\n');
  print('Done.');
}
''');
        String quote(String s) => "'${s.replaceAll("'", r"'\''")}'";
        writeFiles(dir, {
          'deputy.yaml':
              'agent: custom\n'
              'command: ${jsonEncode('${quote(Platform.resolvedExecutable)} '
              '${quote(agent.path)} {brief} {project}')}\n',
        });
        git(dir, ['init', '-q']);
        git(dir, ['add', '-A']);
        git(dir, ['commit', '-q', '-m', 'Before deputy']);

        final result = await Process.run(Platform.resolvedExecutable, [
          File('bin/deputy.dart').absolute.path,
          'generate',
          'lib/cart.dart',
          '--agent',
          'custom',
          '--json',
        ], workingDirectory: dir.path);

        final run = Run(result.exitCode, result.stdout as String, '', []);
        expect(result.exitCode, 3, reason: '${result.stdout}${result.stderr}');
        expectMatchesSchema(run.json);
        expect(run.error['code'], 'guard.outside_test');
        expect(readFile(dir, 'lib/cart.dart'), _cart);
        expect(readFile(dir, 'test/sheriff/cart_test.dart'), isNotNull);
        expect(result.stderr, contains('lib/cart.dart was modified'));
        for (final where in [parent.path, dir.path, Directory.current.path]) {
          expect(File(p.join(where, 'pwned')).existsSync(), isFalse);
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('an agent that writes only under test/', () {
    test('succeeds and lists the test files', () async {
      final dir = _package();
      final processes = _agent({
        'test/sheriff/cart_test.dart': 'void main() {}\n',
      });
      final run = await deputy(
        ['generate', 'lib/cart.dart', '--json'],
        directory: dir.path,
        processes: processes,
      );
      expect(run.exitCode, 0, reason: run.stdout);
      final root = p.normalize(dir.path);
      final brief = p.join(root, '.dart_tool', 'deputy', 'briefs', 'cart.md');
      expect(processes.agentCalls.single.command, ['fake-agent', brief, root]);
      expect(processes.agentCalls.single.workingDirectory, root);

      final json = run.json;
      expect(json['schema'], 'deputy.generate/1');
      expect(json['agent'], 'custom');
      final target = (json['targets'] as List).single as Map<String, Object?>;
      expect(target['target'], 'lib/cart.dart');
      expect(target['brief'], '.dart_tool/deputy/briefs/cart.md');
      expect(target['changes'], [
        {'path': 'test/sheriff/cart_test.dart', 'change': 'added'},
      ]);
      final agentRun = target['run'] as Map<String, Object?>;
      expect(agentRun['status'], 'succeeded');
      expect(agentRun['summary'], 'Wrote the properties.');
      expect(json['costUsd'], isNull);
      // verify ran on the test file, and every test passed.
      expect((json['verify']! as Map)['status'], 'passed');
      expect(json['next'], isNull);

      final briefText = File(brief).readAsStringSync();
      expect(briefText, contains(_cart));
      expect(briefText, contains('Write only under `test/`'));
      expect(briefText, contains('test/sheriff/cart_test.dart'));
    });

    test('says what it did, without --json', () async {
      final dir = _package();
      final run = await deputy(
        ['generate', 'lib/cart.dart'],
        directory: dir.path,
        processes: _agent({'test/sheriff/cart_test.dart': 'void main() {}\n'}),
      );
      expect(run.exitCode, 0);
      expect(run.stdout, '''
lib/cart.dart: the custom agent finished
  added test/sheriff/cart_test.dart
passed encode the encoded list is as long as the input (test/sheriff/passing_test.dart:7)
  held on 100 random cases (seed 00000396). With 95% confidence, fewer than 3.0% of generated inputs break it.
passed encode encoding twice gives the same list (test/sheriff/passing_test.dart:16)
  held on 100 random cases (seed 00000396). With 95% confidence, fewer than 3.0% of generated inputs break it.
passed an empty list encodes to an empty list (test/sheriff/passing_test.dart:26)
2 properties and 1 other test: all passed.
''');
      expect(
        run.stderr,
        contains(
          'deputy: wrote the brief for lib/cart.dart: '
          '.dart_tool/deputy/briefs/cart.md',
        ),
      );
    });

    test('runs the agent once per target, in order', () async {
      final dir = gitPackage({
        'lib/cart.dart': _cart,
        'lib/codec.dart': 'String encode(List<int> xs) => "\$xs";\n',
      }, deputyYaml: _customYaml);
      final processes = _agent({'test/sheriff/x_test.dart': '// x\n'});
      final run = await deputy(
        ['generate', 'lib', '--json'],
        directory: dir.path,
        processes: processes,
      );
      expect(run.exitCode, 0, reason: run.stdout);
      expect(processes.agentCalls.map((c) => p.basename(c.arguments.first)), [
        'cart.md',
        'codec.md',
      ]);
      final targets = (run.json['targets'] as List).cast<Map>();
      expect(targets.map((t) => t['target']), [
        'lib/cart.dart',
        'lib/codec.dart',
      ]);
      // The second run rewrote the same file with the same content.
      expect(targets.last['changes'], isEmpty);
    });

    group('a link planted for the next brief', () {
      Directory twoTargets() => gitPackage({
        'lib/cart.dart': _cart,
        'lib/util.dart': 'int one() => 1;\n',
        '.gitignore': '.dart_tool/\n',
      }, deputyYaml: _customYaml);

      /// An agent that plants a link while it works on the first target.
      FakeProcessRunner planting(void Function(String briefs) plant) {
        var first = true;
        return FakeProcessRunner.withGit((call) async {
          if (first) {
            first = false;
            plant(p.dirname(call.arguments.first));
          }
          return const ProcessOutput(0, stdout: 'Done.\n');
        });
      }

      test('at the brief itself is removed, not written through', () async {
        final dir = twoTargets();
        final run = await deputy(
          ['generate', 'lib', '--json'],
          directory: dir.path,
          processes: planting((briefs) {
            Link(
              p.join(briefs, 'util.md'),
            ).createSync(p.join(dir.path, 'lib', 'util.dart'));
          }),
        );
        expect(run.exitCode, 0, reason: run.stdout);
        expect(readFile(dir, 'lib/util.dart'), 'int one() => 1;\n');
        expect(
          readFile(dir, '.dart_tool/deputy/briefs/util.md'),
          contains('#'),
        );
        expect(
          FileSystemEntity.isLinkSync(
            p.join(dir.path, '.dart_tool/deputy/briefs/util.md'),
          ),
          isFalse,
        );
      });

      test('on the way to the brief is guard.link_planted', () async {
        final dir = twoTargets();
        final run = await deputy(
          ['generate', 'lib', '--json'],
          directory: dir.path,
          processes: planting((briefs) {
            Directory(briefs).deleteSync(recursive: true);
            Link(briefs).createSync(p.join(dir.path, 'lib'));
          }),
        );
        expect(run.exitCode, 3);
        expect(run.error['code'], 'guard.link_planted');
        expect(run.error['hint'], contains('`rm -- .dart_tool/deputy/briefs`'));
        expect(readFile(dir, 'lib/util.dart'), 'int one() => 1;\n');
        expect(readFile(dir, 'lib/util.md'), isNull);
      });
    }, testOn: '!windows');

    test('a violation stops before the next target', () async {
      final dir = gitPackage({
        'lib/cart.dart': _cart,
        'lib/codec.dart': '// codec\n',
      }, deputyYaml: _customYaml);
      final processes = _agent({'lib/cart.dart': '// edited\n'});
      final run = await deputy(
        ['generate', 'lib/cart.dart', 'lib/codec.dart', '--json'],
        directory: dir.path,
        processes: processes,
      );
      expect(run.exitCode, 3);
      expect(processes.agentCalls, hasLength(1));
      expect(
        run.error['hint'],
        contains('`deputy generate lib/cart.dart lib/codec.dart`'),
      );
    });
  });

  group('the claude agent', () {
    FakeProcessRunner claude({num cost = 0.37}) =>
        FakeProcessRunner.withGit((call) async {
          writeFiles(Directory(call.workingDirectory), {
            'test/sheriff/cart_test.dart': 'void main() {}\n',
          });
          return ProcessOutput(
            0,
            stdout: jsonEncode({
              'type': 'result',
              'subtype': 'success',
              'is_error': false,
              'result': 'Wrote 3 properties.',
              'total_cost_usd': cost,
            }),
          );
        });

    test('gets the brief on stdin, and its cost is reported', () async {
      final dir = _package(deputyYaml: 'agent: claude\n');
      final processes = claude();
      final run = await deputy(
        ['generate', 'lib/cart.dart', '--json'],
        directory: dir.path,
        processes: processes,
      );
      expect(run.exitCode, 0, reason: run.stdout);
      final call = processes.agentCalls.single;
      expect(call.executable, 'claude');
      expect(call.arguments, contains('Bash(dart test:*)'));
      expect(call.stdin, contains(_cart));
      expect(call.workingDirectory, p.normalize(dir.path));
      expect(run.json['costUsd'], 0.37);
      expect(run.json['agent'], 'claude');
    });

    test('runs flutter analyze and test in a Flutter package', () async {
      final dir = _package(
        deputyYaml: 'agent: claude\n',
        pubspec: flutterPubspec,
      );
      final processes = claude();
      final run = await deputy(
        ['generate', 'lib/cart.dart'],
        directory: dir.path,
        processes: processes,
      );
      expect(run.exitCode, 0, reason: run.stderr);
      final arguments = processes.agentCalls.single.arguments;
      expect(arguments, contains('Bash(flutter test:*)'));
      expect(arguments, contains('Bash(flutter analyze:*)'));
      expect(run.stdout, contains('Cost: \$0.37'));
      final brief = File(
        p.join(dir.path, '.dart_tool', 'deputy', 'briefs', 'cart.md'),
      ).readAsStringSync();
      expect(brief, contains('`flutter analyze` and `flutter test`'));
    });

    test('not on PATH: agent.not_found, exit 4', () async {
      final dir = _package(deputyYaml: 'agent: claude\n');
      final run = await deputy(
        ['generate', 'lib/cart.dart', '--json'],
        directory: dir.path,
        processes: FakeProcessRunner.withGit(
          (_) => throw const ProcessException('claude', [], 'not found'),
        ),
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'agent.not_found');
    });
  });

  test(
    'an agent that fails without breaking the rules: agent.failed, exit 4',
    () async {
      final dir = _package();
      final run = await deputy(
        ['generate', 'lib/cart.dart', '--json'],
        directory: dir.path,
        processes: _agent({}, exitCode: 2),
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'agent.failed');
      expect(
        run.error['message'],
        'The custom agent failed on lib/cart.dart (exit code 2): agent failed',
      );
    },
  );

  group('the print agent', () {
    test('writes the briefs and stops, with no git needed', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'lib/cart.dart': _cart});
      final run = await deputy([
        'generate',
        'lib/cart.dart',
        '--agent',
        'print',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 0, reason: run.stdout);
      expect(run.calls, isEmpty);
      final target = (run.json['targets'] as List).single as Map;
      expect(target['changes'], isNull);
      expect((target['run'] as Map)['status'], 'handed-off');
      expect(run.json['next'], 'deputy verify');
      expect(
        readFile(dir, '.dart_tool/deputy/briefs/cart.md'),
        contains(_cart),
      );
    });

    test('prints the brief path and the next step', () async {
      final dir = package(dartPubspec);
      writeFiles(dir, {'lib/cart.dart': _cart});
      final run = await deputy([
        'generate',
        'lib/cart.dart',
        '--agent',
        'print',
      ], directory: dir.path);
      expect(run.stdout, '''
lib/cart.dart: wrote the brief .dart_tool/deputy/briefs/cart.md
Next: give each brief to your agent. It may write only under test/. Then run `deputy verify`.
''');
    });
  });

  group('interrupted (Ctrl-C)', () {
    /// An agent that is interrupted while it writes [files].
    (FakeProcessRunner, StreamController<ProcessSignal>) interruptedAgent(
      Map<String, String> files,
    ) {
      final interrupts = StreamController<ProcessSignal>.broadcast();
      addTearDown(interrupts.close);
      final runner = FakeProcessRunner.withGit((call) async {
        interrupts.add(ProcessSignal.sigint);
        writeFiles(Directory(call.arguments.last), files);
        // The agent stops on the signal too; deputy waits for it.
        return const ProcessOutput(130, stderr: 'interrupted\n');
      });
      return (runner, interrupts);
    }

    test('waits for the agent, undoes, then stops', () async {
      final dir = _package();
      final (runner, interrupts) = interruptedAgent({
        'lib/cart.dart': '// half-written\n',
        'test/sheriff/cart_test.dart': 'void main() {}\n',
      });
      final run = await deputy(
        ['generate', 'lib/cart.dart', '--json'],
        directory: dir.path,
        processes: runner,
        interrupts: interrupts.stream,
      );
      expect(run.exitCode, 3);
      expect(run.error['code'], 'guard.outside_test');
      expect(readFile(dir, 'lib/cart.dart'), _cart);
      expect(
        run.stderr,
        contains('deputy: interrupted. Passing the signal on to the agent'),
      );
    });

    test('with nothing to undo, is agent.failed', () async {
      final dir = _package();
      final (runner, interrupts) = interruptedAgent({
        'test/sheriff/cart_test.dart': 'void main() {}\n',
      });
      final run = await deputy(
        ['generate', 'lib/cart.dart', '--json'],
        directory: dir.path,
        processes: runner,
        interrupts: interrupts.stream,
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'agent.failed');
      expect(run.error['message'], endsWith(': it was interrupted'));
      expect(readFile(dir, 'test/sheriff/cart_test.dart'), isNotNull);
    });
  });

  test('a guard that fails is guard.not_undone, exit 3', () async {
    final dir = _package();
    var ran = false;
    final runner = FakeProcessRunner(
      onRun: (call) async {
        if (call.executable != 'git') {
          ran = true;
          writeFiles(Directory(call.arguments.last), {
            'lib/cart.dart': '// x\n',
          });
          return const ProcessOutput(0);
        }
        // git breaks once the agent has run.
        if (ran && call.arguments.contains('ls-files')) {
          return const ProcessOutput(128, stderr: 'fatal: index file corrupt');
        }
        return FakeProcessRunner.real(call);
      },
    );
    final run = await deputy(
      ['generate', 'lib/cart.dart', '--json'],
      directory: dir.path,
      processes: runner,
    );
    expect(run.exitCode, 3);
    expect(run.error['code'], 'guard.not_undone');
    expect(run.error['message'], contains('index file corrupt'));
    final head = git(dir, ['rev-parse', 'HEAD']).trim();
    expect(run.error['hint'], contains('`git checkout $head -- .`'));
  });

  group('refuses before running an agent', () {
    Future<Run> refused(
      Directory dir,
      List<String> args, {
      FakeProcessRunner? processes,
    }) async {
      final runner = processes ?? _agent({'lib/cart.dart': '// edited\n'});
      final run = await deputy(
        ['generate', ...args, '--json'],
        directory: dir.path,
        processes: runner,
      );
      expect(runner.agentCalls, isEmpty);
      return run;
    }

    test('uncommitted changes outside test/', () async {
      final dir = _package();
      writeFiles(dir, {'lib/cart.dart': '// mine, not committed\n'});
      final run = await refused(dir, ['lib/cart.dart']);
      expect(run.exitCode, 4);
      expect(run.error['code'], 'git.uncommitted_changes');
      expect(run.error['hint'], contains('Review them with `git status`'));
      expect(readFile(dir, 'lib/cart.dart'), '// mine, not committed\n');
    });

    test('a staged rename out of lib/', () async {
      final dir = _package();
      // Only the destination, under test/, shows as a change in the tree.
      Directory(p.join(dir.path, 'test')).createSync();
      git(dir, ['mv', 'lib/cart.dart', 'test/cart.dart']);
      final run = await refused(dir, ['test/cart.dart']);
      expect(run.exitCode, 4);
      expect(run.error['code'], 'git.uncommitted_changes');
      expect(run.error['message'], contains('lib/cart.dart'));
    });

    test('skip-worktree and assume-unchanged files, test/ included', () async {
      final dir = _package();
      writeFiles(dir, {'README.md': '# app\n', 'test/a_test.dart': ''});
      git(dir, ['add', '.']);
      git(dir, ['commit', '-q', '-m', 'more']);
      git(dir, ['update-index', '--skip-worktree', 'lib/cart.dart']);
      git(dir, ['update-index', '--assume-unchanged', 'README.md']);
      git(dir, ['update-index', '--skip-worktree', 'test/a_test.dart']);
      // git hides this change, so only the flags can tell.
      writeFiles(dir, {'lib/cart.dart': '// hidden from git status\n'});
      final run = await refused(dir, ['lib/cart.dart']);
      expect(run.exitCode, 4);
      expect(run.error['code'], 'git.index_flags');
      expect(
        run.error['message'],
        contains('README.md, lib/cart.dart, test/a_test.dart'),
      );
      // The hint's command works: it clears both flags.
      final command = RegExp(
        '`(git update-index[^`]*)`',
      ).firstMatch(run.error['hint']! as String)![1]!;
      for (final part in command.split(' && ')) {
        git(dir, part.split(' ').skip(1).toList());
      }
      expect(
        git(dir, ['ls-files', '-v', 'README.md', 'lib', 'test']),
        'H README.md\nH lib/cart.dart\nH test/a_test.dart\n',
      );
      expect(
        run.error['hint'],
        contains(
          'git update-index --no-skip-worktree -- '
          'README.md lib/cart.dart test/a_test.dart && '
          'git update-index --no-assume-unchanged -- '
          'README.md lib/cart.dart test/a_test.dart',
        ),
      );
    });

    test('a changed deputy.lock is not uncommitted work', () async {
      final dir = _package();
      writeFiles(dir, {'deputy.lock': _emptyLock});
      final run = await deputy(
        ['generate', 'lib/cart.dart', '--json'],
        directory: dir.path,
        processes: _agent({'test/sheriff/cart_test.dart': 'void main() {}\n'}),
      );
      expect(run.exitCode, 0);
      expect(readFile(dir, 'deputy.lock'), _emptyLock);
    });

    test('no git work tree', () async {
      final dir = package(dartPubspec, deputyYaml: _customYaml);
      writeFiles(dir, {'lib/cart.dart': _cart});
      final run = await refused(dir, ['lib/cart.dart']);
      expect(run.exitCode, 4);
      expect(run.error['code'], 'git.no_work_tree');
    });

    test('custom without a command', () async {
      final dir = _package(deputyYaml: 'agent: custom\n');
      final run = await refused(dir, ['lib/cart.dart']);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'agent.command_missing');
      expect(run.calls, isEmpty);
    });

    test('a custom command that needs a shell', () async {
      final dir = _package(
        deputyYaml: 'agent: custom\ncommand: my-agent {brief} | tee log\n',
      );
      final run = await refused(dir, ['lib/cart.dart']);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'config.invalid_value');
      expect(run.calls, isEmpty);
    });

    test('no target', () async {
      final run = await refused(_package(), []);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'usage.invalid');
    });

    test('a target that does not exist', () async {
      final run = await refused(_package(), ['lib/crat.dart']);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'target.not_found');
      expect(run.error['hint'], contains('`deputy generate lib/`'));
    });

    test('--rounds that is not a number', () async {
      final run = await refused(_package(), ['lib/cart.dart', '--rounds', 'x']);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'usage.invalid');
      expect(run.error['message'], contains('--rounds'));
    });
  });

  test('briefPath uses the target\'s name', () {
    expect(briefPath('lib/src/cart.dart'), '.dart_tool/deputy/briefs/cart.md');
  });
}

const _emptyLock = '{"schema": "deputy.lock/1", "properties": {}}\n';
