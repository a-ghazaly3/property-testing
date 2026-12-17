import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:source_span/source_span.dart';
import 'package:yaml/yaml.dart';

import 'errors.dart';

/// The agents deputy can drive (spec §6.5).
enum AgentName {
  /// Claude Code, run headless with `claude -p`.
  claude,

  /// Writes the brief and stops, for any agent or chat UI.
  print,

  /// Runs `command` from `deputy.yaml`.
  custom;

  /// The agent called [name], or null.
  static AgentName? byName(String name) {
    for (final agent in values) {
      if (agent.name == name) return agent;
    }
    return null;
  }
}

/// The `claude:` section of `deputy.yaml`.
class ClaudeConfig {
  const ClaudeConfig({this.model, this.maxBudgetUsd = 5});

  /// The model to ask for, or null for Claude Code's default.
  final String? model;

  /// Passed to `claude --max-budget-usd`.
  final num maxBudgetUsd;
}

/// `deputy.yaml` (spec §6.2). Every key is optional and has a default.
class DeputyConfig {
  const DeputyConfig({
    this.agent = AgentName.claude,
    this.command,
    this.rounds = 3,
    this.tests = 'test/sheriff',
    this.claude = const ClaudeConfig(),
  });

  /// The file's name, at the package root.
  static const fileName = 'deputy.yaml';

  /// The agent `generate` and `verify --agent` use by default.
  final AgentName agent;

  /// The command the `custom` agent runs, with `{brief}` and `{project}`
  /// substituted in. Only the `custom` agent uses it.
  final String? command;

  /// How many times compile and analysis errors go back to the agent.
  final int rounds;

  /// Where generated tests go, relative to the package root. Always under
  /// `test/`, because agents may only write there.
  final String tests;

  final ClaudeConfig claude;

  /// Reads `deputy.yaml` from [packageRoot], or returns null when there's
  /// none. Throws a `config.*` [DeputyException] when the file is invalid.
  static DeputyConfig? read(String packageRoot) {
    final file = File(p.join(packageRoot, fileName));
    if (!file.existsSync()) return null;
    return parse(file.readAsStringSync());
  }

  /// Parses and validates the text of a `deputy.yaml`.
  static DeputyConfig parse(String source) {
    final YamlNode root;
    try {
      root = loadYamlNode(source, sourceUrl: Uri.file(fileName));
    } on YamlException catch (e) {
      throw DeputyException(
        ErrorCode.configInvalidYaml,
        '$fileName${_at(e.span)}: ${e.message}.',
        hint:
            'Fix the YAML syntax, or delete $fileName and run `deputy init` '
            'to write a fresh one.',
      );
    }
    if (root is YamlScalar && root.value == null) return const DeputyConfig();
    if (root is! YamlMap) {
      throw DeputyException(
        ErrorCode.configWrongType,
        '$fileName must be a map of keys, but it is ${_describe(root.value)}.',
        hint: 'Start it with a key, e.g. `agent: claude`.',
      );
    }

    final top = _Section(root, null, _topExamples);
    final claude = top.section('claude', _claudeExamples);
    return DeputyConfig(
      agent: top.agent('agent') ?? AgentName.claude,
      command: top.command('command'),
      rounds: top.rounds('rounds') ?? 3,
      tests: top.tests('tests') ?? 'test/sheriff',
      claude: ClaudeConfig(
        model: claude?.optionalString('model'),
        maxBudgetUsd: claude?.budget('max_budget_usd') ?? 5,
      ),
    );
  }

  /// The text `deputy init` writes: every key, set to its default.
  static String template({AgentName agent = AgentName.claude}) {
    String line(String setting, String comment) =>
        '${setting.padRight(23)}# $comment';
    return [
      '# deputy settings. Every key is optional; these are the defaults.',
      line('agent: ${agent.name}', 'claude | print | custom'),
      line(
        'command: null',
        'custom only, e.g. "my-agent --prompt-file {brief}"',
      ),
      line('rounds: 3', 'times compile errors go back to the agent'),
      line('tests: test/sheriff', 'where generated tests go, under test/'),
      'claude:',
      line('  model: null', "null means Claude Code's default model"),
      line('  max_budget_usd: 5', 'passed to claude --max-budget-usd'),
      '',
    ].join('\n');
  }
}

/// An example line for each key, used in hints.
const _topExamples = {
  'agent': 'agent: claude',
  'command': 'command: "my-agent --prompt-file {brief}"',
  'rounds': 'rounds: 3',
  'tests': 'tests: test/sheriff',
  'claude': 'claude: {max_budget_usd: 5}',
};

const _claudeExamples = {
  'model': 'model: null',
  'max_budget_usd': 'max_budget_usd: 5',
};

/// One map in `deputy.yaml`, checked key by key.
class _Section {
  _Section(this.map, this.name, this.examples) {
    for (final entry in map.nodes.entries) {
      final keyNode = entry.key as YamlNode;
      final key = keyNode.value;
      if (key is String && examples.containsKey(key)) continue;
      final close = _closest('$key', examples.keys);
      throw DeputyException(
        ErrorCode.configUnknownKey,
        '${DeputyConfig.fileName}${_at(keyNode.span)}: unknown key '
        '`${_path(key)}`.',
        hint: close != null
            ? 'Did you mean `${_path(close)}`? Write `${_example(close)}`.'
            : 'Remove it. ${name == null ? 'The keys are' : 'Under `$name:`, '
                        'the keys are'}: ${examples.keys.join(', ')}.',
      );
    }
  }

  final YamlMap map;

  /// The section's key, e.g. `claude`, or null at the top level.
  final String? name;

  final Map<String, String> examples;

  String _path(Object? key) => name == null ? '$key' : '$name.$key';

  String _example(String key) =>
      name == null ? examples[key]! : '$name: {${examples[key]}}';

  YamlNode? _node(String key) => map.nodes[key];

  Never _wrongType(String key, String expected) {
    final node = _node(key)!;
    throw DeputyException(
      ErrorCode.configWrongType,
      '${DeputyConfig.fileName}${_at(node.span)}: `${_path(key)}` must be '
      '$expected, but it is ${_describe(node.value)}.',
      hint: 'Write `${_example(key)}`.',
    );
  }

  Never _invalid(String key, String rule) {
    final node = _node(key)!;
    throw DeputyException(
      ErrorCode.configInvalidValue,
      '${DeputyConfig.fileName}${_at(node.span)}: `${_path(key)}` $rule, but '
      'it is ${_describe(node.value)}.',
      hint: 'Write `${_example(key)}`.',
    );
  }

  /// The nested section [key], or null when it's absent or empty.
  _Section? section(String key, Map<String, String> examples) {
    final node = _node(key);
    if (node == null || node.value == null) return null;
    if (node is! YamlMap) _wrongType(key, 'a map');
    return _Section(node, key, examples);
  }

  String? optionalString(String key) {
    final node = _node(key);
    if (node == null || node.value == null) return null;
    final value = node.value;
    if (value is! String) _wrongType(key, 'a string or null');
    return value;
  }

  String? _string(String key) {
    final node = _node(key);
    if (node == null) return null;
    final value = node.value;
    if (value is! String) _wrongType(key, 'a string');
    return value;
  }

  AgentName? agent(String key) {
    final value = _string(key);
    if (value == null) return null;
    final agent = AgentName.byName(value);
    if (agent == null) {
      final names = AgentName.values.map((a) => a.name).join(', ');
      _invalid(key, 'must be one of $names');
    }
    return agent;
  }

  String? command(String key) {
    final value = optionalString(key);
    if (value != null && value.trim().isEmpty) {
      _invalid(key, 'must be a command or null');
    }
    return value;
  }

  int? rounds(String key) {
    final node = _node(key);
    if (node == null) return null;
    final value = node.value;
    if (value is! int) _wrongType(key, 'an integer');
    if (value < 0) _invalid(key, 'must be 0 or more');
    return value;
  }

  String? tests(String key) {
    final value = _string(key);
    if (value == null) return null;
    final normalized = p.posix.normalize(value.replaceAll(r'\', '/'));
    if (p.posix.isAbsolute(normalized) ||
        !(normalized == 'test' || normalized.startsWith('test/'))) {
      _invalid(
        key,
        'must be a relative path under test/, because agents may only write '
        'under test/',
      );
    }
    return normalized;
  }

  num? budget(String key) {
    final node = _node(key);
    if (node == null) return null;
    final value = node.value;
    if (value is! num) _wrongType(key, 'a number');
    if (value <= 0) _invalid(key, 'must be more than 0');
    return value;
  }
}

/// ` line N`, for the start of [span].
String _at(SourceSpan? span) =>
    span == null ? '' : ' line ${span.start.line + 1}';

String _describe(Object? value) => switch (value) {
  null => 'null',
  String() => 'the string "$value"',
  bool() => '`$value`',
  int() => 'the integer $value',
  num() => 'the number $value',
  Map() => 'a map',
  List() => 'a list',
  _ => '`$value`',
};

/// The candidate within edit distance 2 of [input], or that starts with it
/// (`max_budget` for `max_budget_usd`), if there is one.
String? _closest(String input, Iterable<String> candidates) {
  String? best;
  var bestDistance = 3;
  for (final candidate in candidates) {
    final distance = input.length >= 3 && candidate.startsWith(input)
        ? 1
        : _editDistance(input, candidate);
    if (distance < bestDistance) {
      best = candidate;
      bestDistance = distance;
    }
  }
  return best;
}

int _editDistance(String a, String b) {
  var previous = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final current = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      current[j] = [
        previous[j] + 1,
        current[j - 1] + 1,
        previous[j - 1] + cost,
      ].reduce((x, y) => x < y ? x : y);
    }
    previous = current;
  }
  return previous[b.length];
}
