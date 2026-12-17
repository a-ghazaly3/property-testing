import 'package:deputy/src/config.dart';
import 'package:deputy/src/errors.dart';
import 'package:test/test.dart';

import 'support.dart';

/// The error [source] fails with.
DeputyException parseError(String source) {
  try {
    DeputyConfig.parse(source);
  } on DeputyException catch (e) {
    return e;
  }
  fail('Expected deputy.yaml to be rejected:\n$source');
}

void main() {
  group('defaults', () {
    void expectDefaults(DeputyConfig config) {
      expect(config.agent, AgentName.claude);
      expect(config.command, isNull);
      expect(config.rounds, 3);
      expect(config.tests, 'test/sheriff');
      expect(config.claude.model, isNull);
      expect(config.claude.maxBudgetUsd, 5);
    }

    test('an empty file', () => expectDefaults(DeputyConfig.parse('')));

    test('a file with only comments', () {
      expectDefaults(DeputyConfig.parse('# nothing set\n'));
    });

    test('an empty claude section', () {
      expectDefaults(DeputyConfig.parse('claude:\n'));
    });

    test('no deputy.yaml at all', () {
      final dir = package(dartPubspec);
      expect(DeputyConfig.read(dir.path), isNull);
    });

    test('the template init writes', () {
      expectDefaults(DeputyConfig.parse(DeputyConfig.template()));
      for (final agent in AgentName.values) {
        final config = DeputyConfig.parse(DeputyConfig.template(agent: agent));
        expect(config.agent, agent);
      }
    });
  });

  test('every key set', () {
    final config = DeputyConfig.parse('''
agent: custom
command: "my-agent --prompt-file {brief}"
rounds: 0
tests: test/props/
claude:
  model: claude-opus-5-5
  max_budget_usd: 2.5
''');
    expect(config.agent, AgentName.custom);
    expect(config.command, 'my-agent --prompt-file {brief}');
    expect(config.rounds, 0);
    expect(config.tests, 'test/props');
    expect(config.claude.model, 'claude-opus-5-5');
    expect(config.claude.maxBudgetUsd, 2.5);
  });

  group('unknown keys', () {
    test('name the key and its line, and suggest the close one', () {
      final e = parseError('agent: claude\nround: 3\n');
      expect(e.code, ErrorCode.configUnknownKey);
      expect(e.exitCode, 64);
      expect(e.message, 'deputy.yaml line 2: unknown key `round`.');
      expect(e.hint, 'Did you mean `rounds`? Write `rounds: 3`.');
    });

    test('list the keys when nothing is close', () {
      final e = parseError('flavour: vanilla\n');
      expect(e.code, ErrorCode.configUnknownKey);
      expect(e.message, contains('`flavour`'));
      expect(
        e.hint,
        'Remove it. The keys are: agent, command, rounds, tests, claude.',
      );
    });

    test('are found in the claude section too', () {
      final e = parseError('claude:\n  max_budget: 3\n');
      expect(e.code, ErrorCode.configUnknownKey);
      expect(e.message, 'deputy.yaml line 2: unknown key `claude.max_budget`.');
      expect(
        e.hint,
        'Did you mean `claude.max_budget_usd`? '
        'Write `claude: {max_budget_usd: 5}`.',
      );
    });
  });

  group('wrong types', () {
    final cases = {
      'rounds: "3"': (
        '`rounds` must be an integer, but it is the string "3".',
        'Write `rounds: 3`.',
      ),
      'rounds: 2.5': (
        '`rounds` must be an integer, but it is the number 2.5.',
        'Write `rounds: 3`.',
      ),
      'agent: 7': (
        '`agent` must be a string, but it is the integer 7.',
        'Write `agent: claude`.',
      ),
      'tests: [test]': (
        '`tests` must be a string, but it is a list.',
        'Write `tests: test/sheriff`.',
      ),
      'command: true': (
        '`command` must be a string or null, but it is `true`.',
        'Write `command: "my-agent --prompt-file {brief}"`.',
      ),
      'claude: 5': (
        '`claude` must be a map, but it is the integer 5.',
        'Write `claude: {max_budget_usd: 5}`.',
      ),
      'claude:\n  max_budget_usd: five': (
        '`claude.max_budget_usd` must be a number, but it is the string '
            '"five".',
        'Write `claude: {max_budget_usd: 5}`.',
      ),
      'claude:\n  model: 4': (
        '`claude.model` must be a string or null, but it is the integer 4.',
        'Write `claude: {model: null}`.',
      ),
    };
    cases.forEach((source, expected) {
      test(source.replaceAll('\n', ' '), () {
        final e = parseError(source);
        expect(e.code, ErrorCode.configWrongType);
        expect(e.exitCode, 64);
        expect(e.message, endsWith(expected.$1));
        expect(e.message, startsWith('deputy.yaml line '));
        expect(e.hint, expected.$2);
      });
    });

    test('the whole file not being a map', () {
      final e = parseError('- agent: claude\n');
      expect(e.code, ErrorCode.configWrongType);
      expect(e.message, 'deputy.yaml must be a map of keys, but it is a list.');
    });
  });

  group('invalid values', () {
    final cases = {
      'agent: gpt': '`agent` must be one of claude, print, custom',
      'rounds: -1': '`rounds` must be 0 or more',
      'tests: lib/generated': '`tests` must be a relative path under test/',
      'tests: /tmp/tests': '`tests` must be a relative path under test/',
      'tests: test/../lib': '`tests` must be a relative path under test/',
      'tests: testing': '`tests` must be a relative path under test/',
      'command: "  "': '`command` must be a command or null',
      'claude:\n  max_budget_usd: 0':
          '`claude.max_budget_usd` must be more '
          'than 0',
    };
    cases.forEach((source, expected) {
      test(source.replaceAll('\n', ' '), () {
        final e = parseError(source);
        expect(e.code, ErrorCode.configInvalidValue);
        expect(e.exitCode, 64);
        expect(e.message, contains(expected));
        expect(e.hint, startsWith('Write `'));
      });
    });
  });

  test('invalid YAML names the line', () {
    final e = parseError('agent: claude\nrounds: [3\n');
    expect(e.code, ErrorCode.configInvalidYaml);
    expect(e.exitCode, 64);
    expect(e.message, startsWith('deputy.yaml line '));
    expect(e.hint, contains('deputy init'));
  });

  test('duplicate keys are invalid YAML', () {
    final e = parseError('rounds: 1\nrounds: 2\n');
    expect(e.code, ErrorCode.configInvalidYaml);
  });
}
