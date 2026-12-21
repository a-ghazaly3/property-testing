import 'dart:convert';
import 'dart:io';

import '../config.dart';
import '../errors.dart';
import '../host.dart';
import 'agent.dart';

/// The `claude` agent: Claude Code, run headless (spec §6.5, D18).
///
/// The brief goes to `claude -p` on stdin, in the package root. Claude Code
/// may read and edit files, and run only the analyzer, the tests, the
/// formatter and `deputy scan`. It prints one JSON result, which says whether the run worked
/// and what it cost.
class ClaudeAdapter implements AgentAdapter {
  ClaudeAdapter(this._processes, {required this.config, required this.tool});

  final ProcessRunner _processes;

  /// The `claude:` section of `deputy.yaml`.
  final ClaudeConfig config;

  /// `dart`, or `flutter` for a Flutter package: the tool whose `analyze`
  /// and `test` the agent may run.
  final String tool;

  @override
  String get name => 'claude';

  /// The command line, without the brief (which goes on stdin).
  List<String> get command => [
    'claude',
    '-p',
    '--output-format',
    'json',
    '--permission-mode',
    'acceptEdits',
    '--allowedTools',
    'Read',
    'Edit',
    'Write',
    'Glob',
    'Grep',
    'Bash($tool analyze:*)',
    'Bash($tool test:*)',
    // The skill's machine-readable run (sheriff's JSON records). Claude Code
    // matches the whole command, so `Bash(dart test:*)` doesn't cover it.
    // Flutter passes the setting as `--dart-define`, under `flutter test`.
    if (tool == 'dart') 'Bash(SHERIFF_REPORT=json dart test:*)',
    'Bash(dart format:*)',
    // Read-only: the brief's scan result, on the agent's own targets.
    'Bash(deputy scan:*)',
    '--no-session-persistence',
    '--max-budget-usd',
    '${config.maxBudgetUsd}',
    if (config.model != null) ...['--model', config.model!],
  ];

  @override
  Future<AgentRun> run({
    required String briefPath,
    required String packageRoot,
    Stream<ProcessSignal>? signals,
  }) async {
    final brief = await File(briefPath).readAsString();
    final command = this.command;
    final ProcessOutput output;
    try {
      output = await _processes.run(
        command.first,
        command.sublist(1),
        workingDirectory: packageRoot,
        stdin: brief,
        signals: signals,
      );
    } on ProcessException catch (e) {
      throw DeputyException(
        ErrorCode.agentNotFound,
        '`claude` could not be started: ${e.message}.',
        hint:
            'Install Claude Code (`npm install -g @anthropic-ai/claude-code`) '
            'and put `claude` on PATH. Or run any agent yourself: '
            '`--agent print` writes the brief and stops.',
      );
    }
    return parseResult(output, command: command);
  }

  /// Reads Claude Code's `--output-format json` result from [output].
  AgentRun parseResult(ProcessOutput output, {required List<String> command}) {
    final result = _lastJsonObject(output.stdout);
    AgentRun failed(String error, {num? cost, String? summary}) => AgentRun(
      agent: name,
      status: AgentRunStatus.failed,
      command: command,
      exitCode: output.exitCode,
      costUsd: cost,
      summary: summary,
      error: error,
    );

    if (result == null) {
      final said = tail(output.stderr) ?? tail(output.stdout);
      return failed(
        'Claude Code printed no JSON result'
        '${said == null ? '.' : ': $said'}',
      );
    }
    final cost = result['total_cost_usd'];
    final costUsd = cost is num ? cost : null;
    final text = result['result'];
    final summary = text is String ? tail(text) : null;
    final subtype = result['subtype'];
    final isError = result['is_error'] == true;
    if (output.exitCode != 0 || isError || subtype != 'success') {
      final reason = [
        if (subtype is String && subtype != 'success') subtype,
        ?summary,
        if (summary == null) ?tail(output.stderr),
      ];
      return failed(
        reason.isEmpty ? 'Claude Code reported an error.' : reason.join(': '),
        cost: costUsd,
        summary: summary,
      );
    }
    return AgentRun(
      agent: name,
      status: AgentRunStatus.succeeded,
      command: command,
      exitCode: output.exitCode,
      costUsd: costUsd,
      summary: summary,
    );
  }
}

/// The last line of [stdout] that is a JSON object, or null.
Map<String, Object?>? _lastJsonObject(String stdout) {
  final whole = _decodeObject(stdout.trim());
  if (whole != null) return whole;
  for (final line in stdout.trim().split('\n').reversed) {
    final object = _decodeObject(line.trim());
    if (object != null) return object;
  }
  return null;
}

Map<String, Object?>? _decodeObject(String text) {
  if (!text.startsWith('{')) return null;
  try {
    final value = jsonDecode(text);
    return value is Map<String, Object?> ? value : null;
  } on FormatException {
    return null;
  }
}
