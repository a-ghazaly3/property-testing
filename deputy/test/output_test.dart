import 'dart:convert';

import 'package:deputy/src/errors.dart';
import 'package:deputy/src/host.dart';
import 'package:deputy/src/output.dart';
import 'package:test/test.dart';

import 'support.dart';

const _escape = '\x1B[';

/// An [Output] writing to buffers, with the given terminal and environment.
({Output output, StringBuffer stdout, StringBuffer stderr}) output({
  bool json = false,
  bool terminal = false,
  bool stdinTerminal = false,
  Map<String, String> environment = const {},
}) {
  final stdout = StringBuffer();
  final stderr = StringBuffer();
  final host = Host(
    stdout: stdout,
    stderr: stderr,
    workingDirectory: '.',
    processes: FakeProcessRunner(),
    stdoutIsTerminal: terminal,
    stdinIsTerminal: stdinTerminal,
    supportsAnsi: terminal,
    environment: environment,
  );
  return (output: Output(host, json: json), stdout: stdout, stderr: stderr);
}

final _error = DeputyException(
  ErrorCode.configUnknownKey,
  'deputy.yaml line 2: unknown key `round`.',
  hint: 'Did you mean `rounds`? Write `rounds: 3`.',
);

void main() {
  group('errors', () {
    test('without --json: error[code] and hint lines on stderr', () {
      final o = output();
      o.output.error(_error, command: 'init');
      expect(o.stdout.toString(), isEmpty);
      expect(
        o.stderr.toString(),
        'error[config.unknown_key]: deputy.yaml line 2: unknown key `round`.\n'
        'hint: Did you mean `rounds`? Write `rounds: 3`.\n',
      );
    });

    test('with --json: one document on stdout, nothing on stderr', () {
      final o = output(json: true);
      o.output.error(_error, command: 'init');
      expect(o.stderr.toString(), isEmpty);
      final text = o.stdout.toString();
      expect(text, endsWith('}\n'));
      expect(text.trimRight(), isNot(contains('\n')));
      final document = jsonDecode(text) as Map<String, Object?>;
      expect(document, {
        'schema': 'deputy.error/1',
        'command': 'init',
        'error': {
          'code': 'config.unknown_key',
          'message': 'deputy.yaml line 2: unknown key `round`.',
          'hint': 'Did you mean `rounds`? Write `rounds: 3`.',
        },
      });
      expectMatchesSchema(document);
    });

    test('with --json, a second document is a bug', () {
      final o = output(json: true);
      o.output.error(_error);
      expect(() => o.output.error(_error), throwsStateError);
    });

    test('every code has the documented form and exit code', () {
      for (final code in ErrorCode.values) {
        expect(code.code, matches(RegExp(r'^[a-z]+(\.[a-z_]+)+$')));
        expect([3, 4, 64, 70], contains(code.exitCode), reason: code.code);
      }
      expect(
        ErrorCode.values.map((c) => c.code).toSet(),
        hasLength(ErrorCode.values.length),
        reason: 'codes must be unique',
      );
    });
  });

  group('colour', () {
    test('only on a terminal', () {
      final o = output(terminal: true);
      o.output.error(_error);
      expect(o.stderr.toString(), contains(_escape));
    });

    test('never when stdout is not a terminal', () {
      final o = output(terminal: false);
      o.output.error(_error);
      expect(o.stderr.toString(), isNot(contains(_escape)));
    });

    test('never when NO_COLOR is set', () {
      final o = output(terminal: true, environment: {'NO_COLOR': '1'});
      o.output.error(_error);
      expect(o.stderr.toString(), isNot(contains(_escape)));
    });

    test('an empty NO_COLOR does not count (no-color.org)', () {
      final o = output(terminal: true, environment: {'NO_COLOR': ''});
      expect(o.output.canStyle, isTrue);
    });

    test('never with --json, even on a terminal', () {
      final o = output(json: true, terminal: true);
      expect(o.output.canStyle, isFalse);
      o.output.error(_error);
      expect(o.stdout.toString(), isNot(contains(_escape)));
    });
  });

  group('prompts', () {
    DeputyException? refusal(
      ({Output output, StringBuffer stdout, StringBuffer stderr}) o,
    ) {
      try {
        o.output.requireTerminal(
          step: '`deputy approve`',
          hint: 'Ask a person.',
        );
        return null;
      } on DeputyException catch (e) {
        return e;
      }
    }

    test('are allowed with a terminal on stdin and stdout', () {
      expect(refusal(output(terminal: true, stdinTerminal: true)), isNull);
    });

    test('fail with needs.terminal when stdout is not a terminal', () {
      final e = refusal(output(terminal: false, stdinTerminal: true))!;
      expect(e.code, ErrorCode.needsTerminal);
      expect(e.exitCode, 64);
      expect(e.message, contains('not a terminal'));
      expect(e.hint, 'Ask a person.');
    });

    test('fail with needs.terminal when stdin is not a terminal', () {
      final e = refusal(output(terminal: true, stdinTerminal: false))!;
      expect(e.code, ErrorCode.needsTerminal);
    });

    test('fail with needs.terminal when NO_COLOR is set', () {
      final e = refusal(
        output(
          terminal: true,
          stdinTerminal: true,
          environment: {'NO_COLOR': '1'},
        ),
      )!;
      expect(e.code, ErrorCode.needsTerminal);
      expect(e.message, contains('NO_COLOR'));
    });

    test('fail with needs.terminal with --json', () {
      final e = refusal(
        output(json: true, terminal: true, stdinTerminal: true),
      )!;
      expect(e.code, ErrorCode.needsTerminal);
      expect(e.message, contains('--json'));
    });
  });

  test('logs go to stderr in both modes', () {
    for (final json in [false, true]) {
      final o = output(json: json);
      o.output.log('deputy: working');
      expect(o.stdout.toString(), isEmpty);
      expect(o.stderr.toString(), 'deputy: working\n');
    }
  });
}
