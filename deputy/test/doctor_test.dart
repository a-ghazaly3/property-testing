import 'dart:io';

import 'package:deputy/src/brief/skill_references.dart';
import 'package:deputy/src/doctor/checks.dart';
import 'package:deputy/src/host.dart';
import 'package:deputy/src/package.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('a package with everything set up', () {
    test('passes every check and exits 0', () async {
      final dir = readyPackage();
      final run = await deputy(
        ['doctor', '--json'],
        directory: dir.path,
        processes: doctorTools(),
      );
      expect(run.exitCode, 0);
      expect(run.stderr, isEmpty);
      final json = run.json;
      expect(json['schema'], 'deputy.doctor/1');
      expect(json['agent'], 'claude');
      expect(json['blocked'], isFalse);
      expect(json['summary'], {'ok': 6, 'warn': 0, 'fail': 0, 'skipped': 2});
      expect(_statuses(run), {
        'dart': 'ok',
        'flutter': 'skipped',
        'config': 'ok',
        'sheriff': 'ok',
        'git': 'ok',
        'agent': 'ok',
        'skills': 'ok',
        'lean': 'skipped',
      });
      for (final check in _checks(run)) {
        expect(check['hint'], isNull, reason: '${check['id']}');
        expect(check['code'], isNull, reason: '${check['id']}');
      }
    });

    test('lists the checks in a fixed order', () async {
      final run = await _doctor(readyPackage());
      expect([for (final c in _checks(run)) c['id']], Doctor.checkIds);
    });

    test('says what it found', () async {
      final run = await _doctor(readyPackage());
      expect(_check(run, 'dart')['message'], 'Dart 3.11.0');
      expect(_check(run, 'agent')['message'], 'claude 2.1.0 (Claude Code)');
      expect(
        _check(run, 'sheriff')['message'],
        startsWith('sheriff $sheriffVersion resolves (path '),
      );
      expect(
        _check(run, 'skills')['message'],
        'Installed in .claude/skills/ and .agents/skills/, the same files '
        'sheriff $sheriffVersion ships.',
      );
    });

    test('changes nothing in the package', () async {
      final dir = readyPackage();
      await _doctor(dir);
      expect(
        git(dir, ['status', '--porcelain', '--ignored']),
        '!! .dart_tool/\n!! .sheriff/\n',
      );
    });

    test('prints one line per check without --json', () async {
      final run = await deputy(
        ['doctor'],
        directory: readyPackage().path,
        processes: doctorTools(),
      );
      expect(run.exitCode, 0);
      expect(run.stderr, isEmpty);
      final lines = run.stdout.trimRight().split('\n');
      expect(lines.first, 'ok    dart    Dart 3.11.0');
      expect(
        lines,
        contains(
          'skip  flutter Not needed: my_app doesn\'t depend on the flutter '
          'SDK.',
        ),
      );
      expect(lines.last, 'Ready: nothing to fix.');
      expect(run.stdout, isNot(contains('\x1B[')));
    });

    test('colours the status on a terminal', () async {
      final run = await deputy(
        ['doctor'],
        directory: readyPackage().path,
        processes: doctorTools(),
        terminal: true,
      );
      expect(run.stdout, startsWith('\x1B[32mok    \x1B[0mdart'));
    });
  });

  group('exit codes', () {
    test('4 when a check fails, with each hint', () async {
      final dir = readyPackage(deputyYaml: 'agent: claude\n');
      writeFiles(dir, {'lib/cart.dart': '// not committed\n'});
      final run = await deputy(
        ['doctor'],
        directory: dir.path,
        processes: doctorTools(missing: {'claude'}),
      );
      expect(run.exitCode, 4);
      expect(run.stderr, isEmpty);
      final lines = run.stdout.trimRight().split('\n');
      expect(
        lines,
        contains(
          startsWith('fail  git     The package has uncommitted changes'),
        ),
      );
      expect(
        lines,
        contains(
          startsWith('              hint: Review them with `git status`'),
        ),
      );
      expect(
        lines,
        contains(startsWith('fail  agent   `claude` could not be started')),
      );
      expect(
        lines.last,
        '2 checks failed: deputy can\'t run until they are fixed.',
      );
    });

    test('0 when checks only warn', () async {
      final dir = readyPackage();
      File(p.join(dir.path, 'deputy.yaml')).deleteSync();
      git(dir, ['commit', '-qam', 'No deputy.yaml']);
      final run = await _doctor(dir);
      expect(run.exitCode, 0);
      expect(run.json['blocked'], isFalse);
      expect(_check(run, 'config')['status'], 'warn');
      final human = await deputy(
        ['doctor'],
        directory: dir.path,
        processes: doctorTools(),
      );
      expect(
        human.stdout.trimRight().split('\n').last,
        'Nothing blocks a run. 1 warning above.',
      );
    });

    test('4 with package.not_found outside a package', () async {
      final dir = Directory.systemTemp.createTempSync('deputy_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final run = await _doctor(dir);
      expect(run.exitCode, 4);
      expect(run.error['code'], 'package.not_found');
      expect(run.calls, isEmpty);
    });

    test('64 with usage.invalid when given arguments', () async {
      final run = await deputy([
        'doctor',
        'lib/',
        '--json',
      ], directory: readyPackage().path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'usage.invalid');
    });
  });

  group('dart', () {
    test('fails when dart is not on PATH', () async {
      final run = await _doctor(
        readyPackage(),
        tools: doctorTools(missing: {'dart'}),
      );
      expect(run.exitCode, 4);
      final check = _check(run, 'dart');
      expect(check['status'], 'fail');
      expect(check['code'], 'tool.not_found');
      expect(check['message'], contains('`dart` could not be started'));
      expect(check['hint'], contains('https://dart.dev/get-dart'));
    });

    test('fails when dart --version fails', () async {
      final run = await _doctor(
        readyPackage(),
        tools: doctorTools(
          answers: {'dart': const ProcessOutput(1, stderr: 'broken SDK\n')},
        ),
      );
      final check = _check(run, 'dart');
      expect(check['status'], 'fail');
      expect(check['code'], 'tool.failed');
      expect(
        check['message'],
        '`dart --version` failed with exit code 1: broken SDK',
      );
    });

    test('fails when dart --version runs past its timeout', () async {
      final run = await _doctor(
        readyPackage(),
        tools: doctorTools(
          answers: {'dart': const ProcessOutput(-15, timedOut: true)},
        ),
      );
      final check = _check(run, 'dart');
      expect(check['status'], 'fail');
      expect(check['code'], 'tool.timed_out');
      expect(check['hint'], contains('Run `dart --version` yourself'));
    });

    test('runs with a timeout, in the package root', () async {
      final dir = readyPackage();
      final run = await _doctor(dir);
      final call = run.calls.firstWhere((c) => c.executable == 'dart');
      expect(call.arguments, ['--version']);
      expect(call.workingDirectory, dir.path);
      expect(call.timeout, isNotNull);
    });
  });

  group('flutter', () {
    test('is skipped for a Dart package, without running flutter', () async {
      final run = await _doctor(readyPackage());
      expect(_check(run, 'flutter')['status'], 'skipped');
      expect(run.calls.where((c) => c.executable == 'flutter'), isEmpty);
    });

    test('reports the version for a Flutter package', () async {
      final run = await _doctor(readyPackage(flutter: true));
      expect(run.exitCode, 0);
      expect(_check(run, 'flutter'), containsPair('status', 'ok'));
      expect(
        _check(run, 'flutter')['message'],
        'Flutter 3.41.9, with Dart 3.11.0',
      );
      expect(run.calls.firstWhere((c) => c.executable == 'flutter').arguments, [
        '--version',
        '--machine',
      ]);
    });

    test('fails for a Flutter package without flutter', () async {
      final run = await _doctor(
        readyPackage(flutter: true),
        tools: doctorTools(missing: {'flutter'}),
      );
      expect(run.exitCode, 4);
      final check = _check(run, 'flutter');
      expect(check['status'], 'fail');
      expect(check['code'], 'tool.not_found');
      expect(check['hint'], contains('flutter pub'));
    });

    test('shows the first line when the output is not JSON', () async {
      final run = await _doctor(
        readyPackage(flutter: true),
        tools: doctorTools(
          answers: {
            'flutter': const ProcessOutput(
              0,
              stdout: '\nFlutter 3.41.9 • channel stable\n',
            ),
          },
        ),
      );
      expect(
        _check(run, 'flutter')['message'],
        'Flutter 3.41.9 • channel stable',
      );
    });
  });

  group('config', () {
    test('warns without deputy.yaml, and uses the default agent', () async {
      final dir = readyPackage();
      File(p.join(dir.path, 'deputy.yaml')).deleteSync();
      git(dir, ['commit', '-qam', 'No deputy.yaml']);
      final run = await _doctor(dir);
      final check = _check(run, 'config');
      expect(check['status'], 'warn');
      expect(check['hint'], contains('deputy init'));
      expect(run.json['agent'], 'claude');
      expect(_check(run, 'agent')['status'], 'ok');
    });

    test('fails on an invalid deputy.yaml, and skips the agent', () async {
      final dir = readyPackage(deputyYaml: 'agent: claude\nround: 3\n');
      final run = await _doctor(dir);
      expect(run.exitCode, 4);
      final check = _check(run, 'config');
      expect(check['status'], 'fail');
      expect(check['code'], 'config.unknown_key');
      expect(check['hint'], contains('rounds: 3'));
      expect(run.json['agent'], isNull);
      expect(_check(run, 'agent')['status'], 'skipped');
      expect(run.calls.where((c) => c.executable == 'claude'), isEmpty);
    });
  });

  group('sheriff', () {
    test('fails when the package does not depend on it', () async {
      final dir = readyPackage(sheriff: false);
      final run = await _doctor(dir);
      expect(run.exitCode, 4);
      final check = _check(run, 'sheriff');
      expect(check['status'], 'fail');
      expect(check['hint'], contains('`deputy init`'));
    });

    test('fails without pubspec.lock when the agent runs', () async {
      final dir = readyPackage(lockfile: false);
      final run = await _doctor(dir);
      expect(run.exitCode, 4);
      final check = _check(run, 'sheriff');
      expect(check['status'], 'fail');
      expect(check['code'], 'package.no_lockfile');
      expect(check['hint'], contains('`dart pub get` and commit pubspec.lock'));
    });

    test('only warns without pubspec.lock for the print agent', () async {
      final dir = readyPackage(lockfile: false, deputyYaml: 'agent: print\n');
      final run = await _doctor(dir);
      expect(run.exitCode, 0);
      final check = _check(run, 'sheriff');
      expect(check['status'], 'warn');
      expect(check['code'], isNull);
    });

    test('warns when package_config.json does not list it', () async {
      final dir = readyPackage(resolved: false);
      final run = await _doctor(dir);
      expect(run.exitCode, 0);
      final check = _check(run, 'sheriff');
      expect(check['status'], 'warn');
      expect(check['message'], contains('isn\'t resolved yet'));
      expect(check['hint'], startsWith('Run `dart pub get`.'));
    });

    test('warns when it resolves to another version', () async {
      final dir = readyPackage(sheriffAt: '0.0.9');
      final run = await _doctor(dir);
      expect(run.exitCode, 0);
      final check = _check(run, 'sheriff');
      expect(check['status'], 'warn');
      expect(
        check['message'],
        startsWith(
          'The package resolves sheriff 0.0.9 (path ${fakeSheriffPath(dir)}, '
          'in dev_dependencies), and this deputy was built with sheriff '
          '$sheriffVersion.',
        ),
      );
      expect(check['hint'], contains('`dart pub upgrade sheriff`'));
    });

    test('finds a workspace member\'s package_config.json at the root', () {
      final root = Directory.systemTemp.createTempSync('deputy_test_');
      addTearDown(() => root.deleteSync(recursive: true));
      final sheriff = fakeSheriff(root);
      writeFiles(root, {
        'pubspec.yaml': 'name: ws\nworkspace:\n  - app\n',
        'pubspec.lock': pubspecLock,
        'app/pubspec.yaml':
            'name: app\nresolution: workspace\ndev_dependencies:\n'
            '  sheriff:\n    path: ${sheriff.path}\n',
        '.dart_tool/package_config.json': packageConfig(sheriff.path),
      });
      final doctor = Doctor(
        package: DartPackage.read(p.join(root.path, 'app')),
        processes: FakeProcessRunner(),
        environment: const {},
      );
      expect(doctor.sheriff(agentRuns: true).status, CheckStatus.ok);
    });
  });

  group('git', () {
    test('fails on uncommitted changes when the agent runs', () async {
      final dir = readyPackage();
      writeFiles(dir, {'lib/cart.dart': '// changed\n'});
      final run = await _doctor(dir);
      expect(run.exitCode, 4);
      final check = _check(run, 'git');
      expect(check['status'], 'fail');
      expect(check['code'], 'git.uncommitted_changes');
      expect(check['message'], contains('lib/cart.dart'));
      expect(check['hint'], contains('Then run `deputy doctor` again.'));
    });

    test('ignores changes under test/', () async {
      final dir = readyPackage();
      writeFiles(dir, {'test/sheriff/cart_test.dart': 'void main() {}\n'});
      final run = await _doctor(dir);
      expect(_check(run, 'git')['status'], 'ok');
    });

    test('only warns for the print agent', () async {
      final dir = readyPackage(deputyYaml: 'agent: print\n');
      writeFiles(dir, {'lib/cart.dart': '// changed\n'});
      final run = await _doctor(dir);
      expect(run.exitCode, 0);
      final check = _check(run, 'git');
      expect(check['status'], 'warn');
      expect(check['message'], contains('print, runs none'));
    });

    test('fails outside a git work tree', () async {
      final dir = readyPackage();
      Directory(p.join(dir.path, '.git')).deleteSync(recursive: true);
      final run = await _doctor(dir);
      expect(run.exitCode, 4);
      final check = _check(run, 'git');
      expect(check['status'], 'fail');
      expect(check['code'], 'git.no_work_tree');
      expect(check['hint'], contains('git init'));
    });
  });

  group('agent', () {
    test('fails when claude is not on PATH', () async {
      final run = await _doctor(
        readyPackage(),
        tools: doctorTools(missing: {'claude'}),
      );
      expect(run.exitCode, 4);
      final check = _check(run, 'agent');
      expect(check['status'], 'fail');
      expect(check['code'], 'agent.not_found');
      expect(
        check['hint'],
        contains('npm install -g @anthropic-ai/claude-code'),
      );
      expect(check['hint'], contains('`agent: print`'));
    });

    test('fails when claude --version fails', () async {
      final run = await _doctor(
        readyPackage(),
        tools: doctorTools(
          answers: {'claude': const ProcessOutput(2, stderr: 'bad install')},
        ),
      );
      final check = _check(run, 'agent');
      expect(check['status'], 'fail');
      expect(check['code'], 'agent.failed');
    });

    test('print runs nothing and is ok', () async {
      final run = await _doctor(readyPackage(deputyYaml: 'agent: print\n'));
      expect(run.exitCode, 0);
      expect(run.json['agent'], 'print');
      expect(_check(run, 'agent')['status'], 'ok');
      expect(run.calls.where((c) => c.executable == 'claude'), isEmpty);
    });

    test('custom without a command fails with agent.command_missing', () async {
      final run = await _doctor(readyPackage(deputyYaml: 'agent: custom\n'));
      expect(run.exitCode, 4);
      final check = _check(run, 'agent');
      expect(check['status'], 'fail');
      expect(check['code'], 'agent.command_missing');
    });

    test('custom with a command that needs a shell fails', () async {
      final run = await _doctor(
        readyPackage(
          deputyYaml: 'agent: custom\ncommand: "my-agent {brief} | tee log"\n',
        ),
      );
      final check = _check(run, 'agent');
      expect(check['status'], 'fail');
      expect(check['code'], 'config.invalid_value');
    });

    test('custom is ok when its command is on PATH', () async {
      final bin = _binWith('my-agent');
      final run = await _doctor(
        readyPackage(
          deputyYaml: 'agent: custom\ncommand: my-agent --brief {brief}\n',
        ),
        environment: {'PATH': bin.path},
      );
      expect(run.exitCode, 0);
      expect(_check(run, 'agent')['message'], 'custom: `my-agent` is on PATH.');
      // It is found on PATH, never run.
      expect(run.calls.where((c) => c.executable == 'my-agent'), isEmpty);
    });

    test('custom fails when its command is not on PATH', () async {
      final run = await _doctor(
        readyPackage(
          deputyYaml: 'agent: custom\ncommand: my-agent --brief {brief}\n',
        ),
        environment: {'PATH': _binWith('other-agent').path},
      );
      expect(run.exitCode, 4);
      final check = _check(run, 'agent');
      expect(check['status'], 'fail');
      expect(check['code'], 'agent.not_found');
      expect(check['hint'], contains('write its full path in `command`'));
    });
  });

  group('skills', () {
    test('warn when they are not installed', () async {
      final run = await _doctor(readyPackage(skills: const []));
      expect(run.exitCode, 0);
      final check = _check(run, 'skills');
      expect(check['status'], 'warn');
      expect(
        check['message'],
        startsWith(
          'The sheriff skills aren\'t installed in .claude/skills/ or '
          '.agents/skills/.',
        ),
      );
      expect(check['hint'], startsWith('Run `deputy init --skills`'));
    });

    test('warn when one agent\'s directory lacks them', () async {
      final run = await _doctor(readyPackage(skills: const ['.agents/skills']));
      final check = _check(run, 'skills');
      expect(check['status'], 'warn');
      expect(
        check['message'],
        'Missing in .claude/skills/: sheriff-use-deputy, '
        'sheriff-write-properties.',
      );
    });

    test('warn when one is missing', () async {
      final dir = readyPackage();
      Directory(
        p.join(dir.path, '.claude', 'skills', 'sheriff-use-deputy'),
      ).deleteSync(recursive: true);
      final run = await _doctor(dir);
      final check = _check(run, 'skills');
      expect(check['status'], 'warn');
      expect(
        check['message'],
        'Missing in .claude/skills/: sheriff-use-deputy.',
      );
    });

    test('warn when one differs from the resolved sheriff', () async {
      final dir = readyPackage();
      writeFiles(dir, {
        '.claude/skills/sheriff-write-properties/references/api.md': 'edited\n',
      });
      final run = await _doctor(dir);
      final check = _check(run, 'skills');
      expect(check['status'], 'warn');
      expect(
        check['message'],
        'Different from the files sheriff $sheriffVersion ships in '
        '.claude/skills/: sheriff-write-properties (installed from another '
        'sheriff version, or edited).',
      );
    });

    test('ignore an extra file, as init --skills does', () async {
      final dir = readyPackage();
      writeFiles(dir, {'.claude/skills/sheriff-use-deputy/.DS_Store': 'x\n'});
      final run = await _doctor(dir);
      expect(_check(run, 'skills')['status'], 'ok');
    });

    test('are skipped when sheriff does not resolve', () async {
      final run = await _doctor(readyPackage(resolved: false));
      final check = _check(run, 'skills');
      expect(check['status'], 'skipped');
      expect(check['message'], contains('See the sheriff check.'));
    });

    test('are still checked without pubspec.lock', () async {
      final run = await _doctor(readyPackage(lockfile: false));
      expect(_check(run, 'sheriff')['status'], 'fail');
      expect(_check(run, 'skills')['status'], 'ok');
    });
  });

  group('lean', () {
    test('is skipped without proofs/, without running lake', () async {
      final run = await _doctor(readyPackage());
      expect(_check(run, 'lean')['status'], 'skipped');
      expect(run.calls.where((c) => c.executable == 'lake'), isEmpty);
    });

    test('is checked with proofs/', () async {
      final dir = readyPackage();
      writeFiles(dir, {'proofs/lean-toolchain': 'leanprover/lean4:v4.26.0\n'});
      git(dir, ['add', '-A']);
      git(dir, ['commit', '-qm', 'Proofs']);
      final run = await _doctor(dir);
      expect(run.exitCode, 0);
      final check = _check(run, 'lean');
      expect(check['status'], 'ok');
      expect(check['message'], 'Lake version 5.0.0 (Lean version 4.26.0)');
    });

    test('only warns when lake is missing', () async {
      final dir = readyPackage();
      writeFiles(dir, {'proofs/lean-toolchain': 'leanprover/lean4:v4.26.0\n'});
      git(dir, ['add', '-A']);
      git(dir, ['commit', '-qm', 'Proofs']);
      final run = await _doctor(dir, tools: doctorTools(missing: {'lake'}));
      expect(run.exitCode, 0);
      final check = _check(run, 'lean');
      expect(check['status'], 'warn');
      expect(check['code'], 'tool.not_found');
      expect(check['hint'], contains('elan-init.sh'));
    });
  });

  group('findExecutable', () {
    test('searches PATH in order', () {
      final first = _binWith('tool');
      final second = _binWith('tool');
      expect(
        findExecutable(
          'tool',
          environment: {'PATH': '${first.path}:${second.path}'},
          workingDirectory: '/',
        ),
        p.join(first.path, 'tool'),
      );
    });

    test('skips a file that is not executable', () {
      final bin = Directory.systemTemp.createTempSync('deputy_bin_');
      addTearDown(() => bin.deleteSync(recursive: true));
      File(p.join(bin.path, 'tool')).writeAsStringSync('');
      expect(
        findExecutable(
          'tool',
          environment: {'PATH': bin.path},
          workingDirectory: '/',
        ),
        isNull,
      );
    }, testOn: '!windows');

    test('takes a path relative to the working directory', () {
      final bin = _binWith('tool');
      expect(
        findExecutable(
          './tool',
          environment: const {},
          workingDirectory: bin.path,
        ),
        p.join(bin.path, './tool'),
      );
      expect(
        findExecutable(
          'tool',
          environment: const {},
          workingDirectory: bin.path,
        ),
        isNull,
      );
    });
  });
}

Future<Run> _doctor(
  Directory dir, {
  FakeProcessRunner? tools,
  Map<String, String> environment = const {},
}) => deputy(
  ['doctor', '--json'],
  directory: dir.path,
  processes: tools ?? doctorTools(),
  environment: environment,
);

List<Map<String, Object?>> _checks(Run run) =>
    (run.json['checks']! as List).cast<Map<String, Object?>>();

Map<String, Object?> _check(Run run, String id) =>
    _checks(run).singleWhere((c) => c['id'] == id);

Map<String, Object?> _statuses(Run run) => {
  for (final c in _checks(run)) c['id'] as String: c['status'],
};

/// A fresh directory holding an executable file [name], deleted after the
/// test.
Directory _binWith(String name) {
  final bin = Directory.systemTemp.createTempSync('deputy_bin_');
  addTearDown(() => bin.deleteSync(recursive: true));
  final file = File(p.join(bin.path, name))..writeAsStringSync('#!/bin/sh\n');
  if (!Platform.isWindows) {
    Process.runSync('chmod', ['+x', file.path]);
  }
  return bin;
}
