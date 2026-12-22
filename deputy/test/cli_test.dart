import 'dart:io';

import 'package:deputy/src/cli.dart';
import 'package:deputy/src/host.dart';
import 'package:test/test.dart';

import 'support.dart';

/// The commands spec §6.1 lists.
const _commands = [
  'init',
  'doctor',
  'scan',
  'brief',
  'generate',
  'verify',
  'approve',
  'prove',
];

/// The commands that exist but aren't built yet, with arguments that would
/// be valid for each.
const _planned = {
  'prove': ['test/sheriff/discount_test.dart'],
};

void main() {
  group('help', () {
    test('deputy alone prints the usage and exits 0', () async {
      final run = await deputy([]);
      expect(run.exitCode, 0);
      expect(run.stdout, contains('Usage: deputy <command>'));
      for (final command in _commands) {
        expect(run.stdout, contains('  $command '));
      }
      expect(run.stdout, contains('Exit codes:'));
      expect(run.stderr, isEmpty);
    });

    test('prove is marked as not yet available', () async {
      final run = await deputy(['--help']);
      expect(
        run.stdout,
        contains('prove      Not yet available: prove the laws in test files.'),
      );
    });

    for (final command in _commands) {
      test('deputy $command --help shows an example', () async {
        final run = await deputy([command, '--help']);
        expect(run.exitCode, 0);
        expect(run.stdout, contains('Usage: deputy $command'));
        expect(run.stdout, contains('--json'));
        expect(run.stdout, matches(RegExp(r'Examples?:\n  deputy ' + command)));
      });
    }

    test('deputy help <command> works too', () async {
      final run = await deputy(['help', 'init']);
      expect(run.exitCode, 0);
      expect(run.stdout, contains('Usage: deputy init'));
    });

    test('with --json, help is a deputy.help/1 document', () async {
      for (final args in [
        ['--help', '--json'],
        ['init', '--help', '--json'],
        ['help', 'init', '--json'],
      ]) {
        final run = await deputy(args);
        expect(run.exitCode, 0, reason: '$args');
        expect(run.json['schema'], 'deputy.help/1');
        expect(run.json['command'], args.first == '--help' ? isNull : 'init');
        expect(run.json['usage'], contains('Usage: deputy'));
      }
    });
  });

  group('planned commands fail with command.not_implemented', () {
    _planned.forEach((command, args) {
      test(command, () async {
        final run = await deputy([command, ...args, '--json']);
        expect(run.exitCode, 64);
        expect(run.json['command'], command);
        expect(run.error['code'], 'command.not_implemented');
        expect(
          run.error['message'],
          '`deputy $command` is not implemented yet.',
        );
        expect(run.error['hint'], contains('`deputy init`'));
        expect(run.stderr, isEmpty);
        expect(run.calls, isEmpty);
      });
    });

    test('and print error[...] and hint lines without --json', () async {
      final run = await deputy(['prove', 'test/sheriff/discount_test.dart']);
      expect(run.exitCode, 64);
      expect(run.stdout, isEmpty);
      expect(
        run.stderr,
        startsWith(
          'error[command.not_implemented]: `deputy prove` is not implemented '
          'yet.\nhint: ',
        ),
      );
    });
  });

  group('--json', () {
    test('works before or after the command', () async {
      for (final args in [
        ['--json', 'prove', 'test/a_test.dart'],
        ['prove', 'test/a_test.dart', '--json'],
      ]) {
        final run = await deputy(args);
        expect(run.exitCode, 64);
        expect(run.error['code'], 'command.not_implemented');
      }
    });

    test('after -- it is an argument, not the flag', () async {
      final run = await deputy(['prove', '--', '--json']);
      expect(run.stdout, isEmpty);
      expect(run.stderr, startsWith('error[command.not_implemented]'));
    });
  });

  group('usage errors exit 64 with usage.invalid', () {
    final cases = {
      'an unknown command': ['sacn'],
      'an unknown option': ['init', '--bogus'],
      'a value not allowed': ['init', '--agent', 'gpt'],
      'arguments to a command that takes none': ['init', 'lib/'],
      'an unknown top-level option': ['--verbose', 'init'],
    };
    cases.forEach((name, args) {
      test(name, () async {
        final run = await deputy([...args, '--json']);
        expect(run.exitCode, 64);
        expect(run.error['code'], 'usage.invalid');
        expect(run.error['hint'], startsWith('Run `deputy '));
        expect(run.calls, isEmpty);
      });
    });

    test('the hint names the command', () async {
      final run = await deputy(['init', '--bogus', '--json']);
      expect(run.json['command'], 'init');
      expect(
        run.error['hint'],
        'Run `deputy init --help` to see its options and an example.',
      );
    });

    test('an unknown command suggests the close one', () async {
      final run = await deputy(['sacn', '--json']);
      expect(run.json['command'], isNull);
      expect(run.error['message'], contains('scan'));
    });
  });

  group('approve never runs without a terminal', () {
    test('no terminal: needs.terminal', () async {
      final run = await deputy(['approve', 'abc123', '--json']);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'needs.terminal');
      expect(run.error['hint'], contains('deputy approve <id>'));
    });

    test('NO_COLOR on a terminal: needs.terminal', () async {
      final run = await deputy(
        ['approve', 'abc123'],
        terminal: true,
        stdinTerminal: true,
        environment: {'NO_COLOR': '1'},
      );
      expect(run.exitCode, 64);
      expect(run.stderr, startsWith('error[needs.terminal]'));
      expect(run.stderr, isNot(contains('\x1B[')));
    });

    test('an interactive terminal gets past the check', () async {
      final dir = package(dartPubspec);
      final run = await deputy(
        ['approve', 'abc123'],
        directory: dir.path,
        terminal: true,
        stdinTerminal: true,
      );
      expect(run.exitCode, 64);
      expect(run.stderr, contains('error[lock.unknown_id]'));
    });

    test('stdin not a terminal: needs.terminal', () async {
      final run = await deputy(['approve', 'abc123'], terminal: true);
      expect(run.exitCode, 64);
      expect(run.stderr, contains('error[needs.terminal]'));
    });

    test('--json on a terminal: needs.terminal', () async {
      final run = await deputy(
        ['approve', 'abc123', '--json'],
        terminal: true,
        stdinTerminal: true,
      );
      expect(run.exitCode, 64);
      expect(run.error['code'], 'needs.terminal');
      expect(run.error['message'], contains('--json was given'));
    });
  });

  test('an unexpected exception is internal.error, exit 70', () async {
    final dir = package(dartPubspec);
    final run = await deputy(
      ['init', '--json'],
      directory: dir.path,
      processes: FakeProcessRunner(onRun: (_) => throw StateError('boom')),
    );
    expect(run.exitCode, 70);
    expect(run.error['code'], 'internal.error');
    expect(run.error['message'], contains('boom'));
    expect(run.stderr, contains('Bad state: boom'));
  });

  test('wantsJson reads only up to --', () {
    expect(wantsJson(['init', '--json']), isTrue);
    expect(wantsJson(['--json']), isTrue);
    expect(wantsJson(['init']), isFalse);
    expect(wantsJson(['scan', '--', '--json']), isFalse);
  });

  group('the real executable', () {
    // One subprocess run each, to check stdout, stderr and the exit code
    // outside the in-memory harness.
    Future<ProcessResult> runBin(List<String> args, String directory) =>
        Process.run(
          Platform.resolvedExecutable,
          [File('bin/deputy.dart').absolute.path, ...args],
          workingDirectory: directory,
          environment: {'NO_COLOR': ''},
        );

    test(
      '--json error: one document on stdout, exit 4',
      () async {
        final empty = Directory.systemTemp.createTempSync('deputy_bin_');
        addTearDown(() => empty.deleteSync(recursive: true));
        final result = await runBin(['init', '--json'], empty.path);
        expect(result.exitCode, 4);
        expect(result.stderr, isEmpty);
        final run = Run(result.exitCode, result.stdout as String, '', []);
        expectMatchesSchema(run.json);
        expect(run.error['code'], 'package.not_found');
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'human error: on stderr, no colour, exit 64',
      () async {
        final result = await runBin([
          'prove',
          'test/sheriff/discount_test.dart',
        ], Directory.current.path);
        expect(result.exitCode, 64);
        expect(result.stdout, isEmpty);
        expect(result.stderr, startsWith('error[command.not_implemented]: '));
        expect(result.stderr, isNot(contains('\x1B[')));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  test('Host.io reads the real process', () {
    final host = Host.io();
    expect(host.workingDirectory, Directory.current.path);
    expect(host.processes, isA<IoProcessRunner>());
  });
}
