import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:deputy/src/agents/agent.dart';
import 'package:deputy/src/agents/claude.dart';
import 'package:deputy/src/agents/custom.dart';
import 'package:deputy/src/agents/print.dart';
import 'package:deputy/src/config.dart';
import 'package:deputy/src/errors.dart';
import 'package:deputy/src/host.dart';
import 'package:deputy/src/package.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

/// A brief on disk, deleted after the test.
String _brief([String text = '# Brief\n']) {
  final dir = Directory.systemTemp.createTempSync('deputy_brief_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return (File(p.join(dir.path, 'cart.md'))..writeAsStringSync(text)).path;
}

String _claudeResult({
  String subtype = 'success',
  bool isError = false,
  String result = 'Wrote 4 properties in test/sheriff/cart_test.dart.',
  Object? cost = 0.42,
}) => jsonEncode({
  'type': 'result',
  'subtype': subtype,
  'is_error': isError,
  'duration_ms': 1000,
  'num_turns': 5,
  'result': result,
  'session_id': 'abc',
  'total_cost_usd': cost,
});

DeputyException _thrown(void Function() body) {
  try {
    body();
  } on DeputyException catch (e) {
    return e;
  }
  fail('Expected a DeputyException.');
}

void main() {
  group('claude', () {
    const allowed = [
      'Read',
      'Edit',
      'Write',
      'Glob',
      'Grep',
      'Bash(dart analyze:*)',
      'Bash(dart test:*)',
      'Bash(SHERIFF_REPORT=json dart test:*)',
      'Bash(dart format:*)',
      'Bash(deputy scan:*)',
    ];

    test('runs the spec §6.5 command line with the brief on stdin', () async {
      final processes = FakeProcessRunner(
        onRun: (_) async => ProcessOutput(0, stdout: _claudeResult()),
      );
      final adapter = ClaudeAdapter(
        processes,
        config: const ClaudeConfig(maxBudgetUsd: 2.5),
        tool: 'dart',
      );
      final brief = _brief('# The brief\n');
      const signals = Stream<ProcessSignal>.empty();
      final run = await adapter.run(
        briefPath: brief,
        packageRoot: '/pkg',
        signals: signals,
      );

      final call = processes.calls.single;
      expect(call.signals, same(signals));
      expect(call.command, [
        'claude',
        '-p',
        '--output-format',
        'json',
        '--permission-mode',
        'acceptEdits',
        '--allowedTools',
        ...allowed,
        '--no-session-persistence',
        '--max-budget-usd',
        '2.5',
      ]);
      expect(call.workingDirectory, '/pkg');
      expect(call.stdin, '# The brief\n');

      expect(run.agent, 'claude');
      expect(run.status, AgentRunStatus.succeeded);
      expect(run.succeeded, isTrue);
      expect(run.ranAgent, isTrue);
      expect(run.costUsd, 0.42);
      expect(run.exitCode, 0);
      expect(run.summary, 'Wrote 4 properties in test/sheriff/cart_test.dart.');
      expect(run.error, isNull);
    });

    test('a Flutter package lets the agent run flutter analyze and test', () {
      final adapter = ClaudeAdapter(
        FakeProcessRunner(),
        config: const ClaudeConfig(),
        tool: 'flutter',
      );
      expect(
        adapter.command,
        containsAllInOrder([
          'Bash(flutter analyze:*)',
          'Bash(flutter test:*)',
          'Bash(dart format:*)',
          'Bash(deputy scan:*)',
        ]),
      );
      expect(adapter.command, isNot(contains('Bash(dart test:*)')));
      expect(
        adapter.command,
        isNot(contains('Bash(SHERIFF_REPORT=json dart test:*)')),
      );
      expect(adapter.command.last, '5');
    });

    test('passes the model from deputy.yaml', () {
      final adapter = ClaudeAdapter(
        FakeProcessRunner(),
        config: const ClaudeConfig(model: 'opus'),
        tool: 'dart',
      );
      expect(adapter.command.sublist(adapter.command.length - 2), [
        '--model',
        'opus',
      ]);
    });

    group('reads the result', () {
      final adapter = ClaudeAdapter(
        FakeProcessRunner(),
        config: const ClaudeConfig(),
        tool: 'dart',
      );
      AgentRun parse(int exitCode, String stdout, [String stderr = '']) =>
          adapter.parseResult(
            ProcessOutput(exitCode, stdout: stdout, stderr: stderr),
            command: const ['claude'],
          );

      test('an error result fails, and keeps the cost', () {
        final run = parse(
          1,
          _claudeResult(
            subtype: 'error_max_budget_usd',
            isError: true,
            result: 'Budget exceeded.',
            cost: 5.01,
          ),
        );
        expect(run.status, AgentRunStatus.failed);
        expect(run.costUsd, 5.01);
        expect(run.error, 'error_max_budget_usd: Budget exceeded.');
        expect(run.exitCode, 1);
      });

      test('is_error fails even with exit code 0', () {
        final run = parse(0, _claudeResult(isError: true, result: 'Nope.'));
        expect(run.status, AgentRunStatus.failed);
        expect(run.error, 'Nope.');
      });

      test('no JSON fails with what claude printed', () {
        final run = parse(1, '', 'Error: not logged in\n');
        expect(run.status, AgentRunStatus.failed);
        expect(run.costUsd, isNull);
        expect(
          run.error,
          'Claude Code printed no JSON result: Error: not logged in',
        );
      });

      test('takes the last JSON line after other output', () {
        final run = parse(0, 'warming up\n${_claudeResult(cost: 1)}\n');
        expect(run.succeeded, isTrue);
        expect(run.costUsd, 1);
      });

      test('a missing cost is null', () {
        final run = parse(0, _claudeResult(cost: null));
        expect(run.succeeded, isTrue);
        expect(run.costUsd, isNull);
      });

      test('a long summary is cut from the front', () {
        final run = parse(0, _claudeResult(result: 'x' * 5000));
        expect(run.summary, hasLength(AgentRun.maxText));
        expect(run.summary, startsWith('…'));
      });
    });

    test('claude missing from PATH is agent.not_found', () async {
      final adapter = ClaudeAdapter(
        FakeProcessRunner(
          onRun: (_) => throw const ProcessException(
            'claude',
            [],
            'No such '
                'file or directory',
          ),
        ),
        config: const ClaudeConfig(),
        tool: 'dart',
      );
      await expectLater(
        adapter.run(briefPath: _brief(), packageRoot: '/pkg'),
        throwsA(
          isA<DeputyException>()
              .having((e) => e.code, 'code', ErrorCode.agentNotFound)
              .having((e) => e.hint, 'hint', contains('--agent print')),
        ),
      );
    });
  });

  group('print', () {
    test('runs nothing and hands the brief off', () async {
      final run = await const PrintAdapter().run(
        briefPath: '/pkg/.dart_tool/deputy/briefs/cart.md',
        packageRoot: '/pkg',
      );
      expect(run.status, AgentRunStatus.handedOff);
      expect(run.ranAgent, isFalse);
      expect(run.command, isNull);
      expect(run.toJson()['status'], 'handed-off');
    });
  });

  group('custom', () {
    test('substitutes {brief} and {project}, each as one argument', () async {
      final processes = FakeProcessRunner(
        onRun: (_) async => const ProcessOutput(0, stdout: 'Done: 3 tests.\n'),
      );
      final adapter = CustomAdapter.fromConfig(
        processes,
        'my-agent --prompt-file {brief} --cwd={project} "two words"',
      );
      const project =
          r'/tmp/a b; rm -rf ~ $(touch pwned) `id` "q" '
          "'s'";
      const signals = Stream<ProcessSignal>.empty();
      final run = await adapter.run(
        briefPath: '$project/.dart_tool/deputy/briefs/cart.md',
        packageRoot: project,
        signals: signals,
      );
      final call = processes.calls.single;
      expect(call.signals, same(signals));
      expect(call.command, [
        'my-agent',
        '--prompt-file',
        '$project/.dart_tool/deputy/briefs/cart.md',
        '--cwd=$project',
        'two words',
      ]);
      expect(call.workingDirectory, project);
      expect(call.stdin, isNull);
      expect(run.succeeded, isTrue);
      expect(run.summary, 'Done: 3 tests.');
      expect(run.costUsd, isNull);
    });

    test('substitutes in one pass: a path may hold {project}', () async {
      final processes = FakeProcessRunner(
        onRun: (_) async => const ProcessOutput(0),
      );
      await CustomAdapter.fromConfig(
        processes,
        'my-agent {brief} {project}',
      ).run(briefPath: '/x/{project}/b.md', packageRoot: '/pkg/{brief}');
      expect(processes.calls.single.arguments, [
        '/x/{project}/b.md',
        '/pkg/{brief}',
      ]);
    });

    test('a non-zero exit fails with what the agent printed', () async {
      final adapter = CustomAdapter.fromConfig(
        FakeProcessRunner(
          onRun: (_) async => const ProcessOutput(2, stderr: 'quota hit\n'),
        ),
        'my-agent {brief}',
      );
      final run = await adapter.run(briefPath: '/b.md', packageRoot: '/pkg');
      expect(run.status, AgentRunStatus.failed);
      expect(run.exitCode, 2);
      expect(run.error, 'quota hit');
      final error = run.failure(target: 'lib/cart.dart', rerun: 'deputy x');
      expect(error.code, ErrorCode.agentFailed);
      expect(error.exitCode, 4);
      expect(
        error.message,
        'The custom agent failed on lib/cart.dart (exit code 2): quota hit',
      );
    });

    test('a missing command is agent.command_missing', () {
      final error = _thrown(
        () => CustomAdapter.fromConfig(FakeProcessRunner(), null),
      );
      expect(error.code, ErrorCode.agentCommandMissing);
      expect(error.exitCode, 64);
      expect(error.hint, contains('command: my-agent --prompt-file {brief}'));
    });

    test('a command that is not on PATH is agent.not_found', () async {
      final adapter = CustomAdapter.fromConfig(
        FakeProcessRunner(
          onRun: (_) => throw const ProcessException('nope', [], 'not found'),
        ),
        'nope {brief}',
      );
      await expectLater(
        adapter.run(briefPath: '/b.md', packageRoot: '/pkg'),
        throwsA(
          isA<DeputyException>().having(
            (e) => e.code,
            'code',
            ErrorCode.agentNotFound,
          ),
        ),
      );
    });

    group('splitCommand', () {
      final cases = <String, List<String>>{
        'a b  c': ['a', 'b', 'c'],
        "a 'b c' d": ['a', 'b c', 'd'],
        'a "b c" d': ['a', 'b c', 'd'],
        r'a "b \"c\" \$x" d': ['a', r'b "c" $x', 'd'],
        r'a b\ c': ['a', 'b c'],
        "a 'it''s'": ['a', 'its'],
        'a --x={brief}': ['a', '--x={brief}'],
        // Plain arguments stay plain, after a script flag's script too.
        'my-agent --prompt-file={brief} --dir {project}/sub': [
          'my-agent',
          '--prompt-file={brief}',
          '--dir',
          '{project}/sub',
        ],
        "sh -c 'agent \"\$1\" | tee log' sh {brief}": [
          'sh',
          '-c',
          r'agent "$1" | tee log',
          'sh',
          '{brief}',
        ],
        'a ""': ['a', ''],
        'a~b': ['a~b'],
      };
      cases.forEach((command, words) {
        test(command, () => expect(splitCommand(command), words));
      });

      final invalid = <String, String>{
        'my-agent {brief} | tee log': '`|`',
        'my-agent {brief} > log': '`>`',
        'my-agent {brief}; echo done': '`;`',
        'my-agent && other': '`&`',
        r'$HOME/bin/agent {brief}': r'`$`',
        r'agent "$HOME"': r'`$`',
        'agent `id`': '`` ` ``',
        'cp fixtures/*.dart test/': '`*`',
        '~/bin/agent {brief}': '`~`',
        "agent 'unclosed": "a ' that is never closed",
        'agent "unclosed': 'a " that is never closed',
        '   ': 'is empty',
        "sh -c 'agent {brief}'": 'puts {brief} inside the script',
        'sh -c "agent --dir {project}"': 'puts {project} inside',
        r'sh -c cat\ {brief}': 'puts {brief} inside the script',
        'sh -c "cat;{brief}"': 'puts {brief} inside the script',
        "sh -c 'cat|{project}'": 'puts {project} inside the script',
        'sh -c {brief}': 'passes {brief} as the code after `-c`',
        'bash -c {project}/run.sh': 'passes {project} as the code after `-c`',
        'bash -lc {brief}': 'passes {brief} as the code after `-lc`',
        'node -e {brief}': 'passes {brief} as the code after `-e`',
        'cmd /c {brief}': 'passes {brief} as the code after `/c`',
        'sh -c agent\\\t{brief}': 'puts {brief} inside the script',
      };
      invalid.forEach((command, problem) {
        test('rejects $command', () {
          final error = _thrown(() => splitCommand(command));
          expect(error.code, ErrorCode.configInvalidValue);
          expect(error.exitCode, 64);
          expect(error.message, startsWith('deputy.yaml: `command` is '));
          if (problem.startsWith('`')) {
            expect(error.message, contains('uses $problem'));
            expect(error.hint, contains("sh -c '"));
          } else {
            expect(error.message, contains(problem));
          }
        });
      });
    });
  });

  group('IoProcessRunner passes signals on', () {
    const runner = IoProcessRunner();
    final skip = Platform.isWindows ? 'POSIX signals' : false;

    /// Runs the shell [script], sending each of [send] after [wait].
    Future<ProcessOutput> run(
      String script,
      List<ProcessSignal> send, {
      Duration wait = const Duration(milliseconds: 500),
    }) async {
      final signals = StreamController<ProcessSignal>();
      addTearDown(signals.close);
      final output = runner.run(
        'sh',
        ['-c', script],
        workingDirectory: Directory.systemTemp.path,
        signals: signals.stream,
      );
      for (final signal in send) {
        await Future<void>.delayed(wait);
        signals.add(signal);
      }
      return output;
    }

    test('the first signal as it is', () async {
      final output = await run('echo started; exec sleep 30', [
        ProcessSignal.sigterm,
      ]);
      expect(output.exitCode, -ProcessSignal.sigterm.signalNumber);
      expect(output.stdout, 'started\n');
    }, skip: skip);

    test('a later one as SIGKILL', () async {
      final output = await run('trap "" TERM; echo started; exec sleep 30', [
        ProcessSignal.sigterm,
        ProcessSignal.sigterm,
      ]);
      expect(output.exitCode, -ProcessSignal.sigkill.signalNumber);
      expect(output.stdout, 'started\n');
    }, skip: skip);

    test('stops waiting for output a child holds open', () async {
      final clock = Stopwatch()..start();
      final output = await run('echo started; sleep 20 & exec sleep 30', [
        ProcessSignal.sigterm,
      ]);
      expect(output.exitCode, -ProcessSignal.sigterm.signalNumber);
      expect(output.stdout, 'started\n');
      expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
    }, skip: skip);
  });

  group('needsWindowsShell', () {
    bool needs(String executable, Set<String> files) => needsWindowsShell(
      executable,
      path: r'C:\a;C:\b',
      pathExt: '.COM;.EXE;.BAT;.CMD',
      exists: files.contains,
    );

    test('a batch file on PATH needs cmd.exe', () {
      expect(needs('flutter', {r'C:\b\flutter.bat'}), isTrue);
      expect(needs('agent', {r'C:\a\agent.cmd'}), isTrue);
    });

    test('an executable does not, even before a batch file', () {
      expect(needs('dart', {r'C:\a\dart.exe', r'C:\b\dart.bat'}), isFalse);
      expect(needs('claude', {r'C:\a\claude.exe'}), isFalse);
    });

    test('an explicit extension or path decides', () {
      expect(needs('tool.bat', {}), isTrue);
      expect(needs('tool.exe', {}), isFalse);
      expect(needs(r'C:\tools\agent', {r'C:\tools\agent.cmd'}), isTrue);
    });

    test('a command not found runs without a shell', () {
      expect(needs('nope', {}), isFalse);
    });
  });

  group('agentAdapter', () {
    test('builds each agent from deputy.yaml', () {
      final processes = FakeProcessRunner();
      final config = DeputyConfig.parse(
        'agent: custom\ncommand: my-agent {brief}\n'
        'claude:\n  model: sonnet\n  max_budget_usd: 1\n',
      );
      final package = _package(flutter: true);
      final claude = agentAdapter(
        AgentName.claude,
        config: config,
        package: package,
        processes: processes,
      );
      expect(claude, isA<ClaudeAdapter>());
      expect((claude as ClaudeAdapter).tool, 'flutter');
      expect(claude.command, containsAllInOrder(['1', '--model', 'sonnet']));
      expect(
        agentAdapter(
          AgentName.print,
          config: config,
          package: package,
          processes: processes,
        ),
        isA<PrintAdapter>(),
      );
      final custom = agentAdapter(
        AgentName.custom,
        config: config,
        package: package,
        processes: processes,
      );
      expect((custom as CustomAdapter).words, ['my-agent', '{brief}']);
    });
  });
}

/// A package on disk, read back as deputy reads it.
DartPackage _package({required bool flutter}) {
  final dir = package(flutter ? flutterPubspec : dartPubspec);
  return DartPackage.read(dir.path);
}
