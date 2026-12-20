import 'dart:io' show ProcessSignal;

import '../config.dart';
import '../errors.dart';
import '../host.dart';
import '../package.dart';
import 'claude.dart';
import 'custom.dart';
import 'print.dart';

/// Runs one agent, non-interactively, on a brief (spec §6.5, D18).
abstract interface class AgentAdapter {
  /// The agent's name in `deputy.yaml`: `claude`, `print` or `custom`.
  String get name;

  /// Runs the agent on the brief at [briefPath], in [packageRoot], and waits
  /// for it to finish. Both paths are absolute. [signals] are passed on to
  /// the agent's process as [ProcessRunner.run] describes.
  ///
  /// Returns a failed [AgentRun] when the agent ran and reported an error.
  /// Throws `agent.not_found` when its command can't be started.
  Future<AgentRun> run({
    required String briefPath,
    required String packageRoot,
    Stream<ProcessSignal>? signals,
  });
}

/// The adapter for [agent], set up from [config] for [package].
///
/// Throws `agent.command_missing` or `config.invalid_value` when the
/// `custom` agent's `command` is missing or can't be used.
AgentAdapter agentAdapter(
  AgentName agent, {
  required DeputyConfig config,
  required DartPackage package,
  required ProcessRunner processes,
}) => switch (agent) {
  AgentName.claude => ClaudeAdapter(
    processes,
    config: config.claude,
    tool: package.tool,
  ),
  AgentName.print => const PrintAdapter(),
  AgentName.custom => CustomAdapter.fromConfig(processes, config.command),
};

/// How an agent run ended.
enum AgentRunStatus {
  /// The agent ran to the end and reported no error.
  succeeded('succeeded'),

  /// The agent ran and reported an error, or exited with one.
  failed('failed'),

  /// No agent ran: deputy wrote the brief for a person to hand to one
  /// (the `print` agent).
  handedOff('handed-off');

  const AgentRunStatus(this.json);

  final String json;
}

/// What one agent run did, for the report (spec §6.7).
class AgentRun {
  const AgentRun({
    required this.agent,
    required this.status,
    this.command,
    this.exitCode,
    this.costUsd,
    this.summary,
    this.error,
  });

  /// The adapter's name.
  final String agent;

  final AgentRunStatus status;

  /// The command line deputy ran, or null when it ran none.
  final List<String>? command;

  /// The agent process's exit code, or null when none ran.
  final int? exitCode;

  /// What the run cost in US dollars, when the agent reports it (Claude Code
  /// does).
  final num? costUsd;

  /// The agent's closing message, cut to [maxText] characters, or null.
  final String? summary;

  /// Why the run failed, or null.
  final String? error;

  /// How much of the agent's text deputy keeps.
  static const maxText = 2000;

  /// Whether an agent process ran, so the guard has something to check.
  bool get ranAgent => status != AgentRunStatus.handedOff;

  bool get succeeded => status == AgentRunStatus.succeeded;

  /// The `agent.failed` error for this run. Call it only when it failed.
  DeputyException failure({required String target, required String rerun}) =>
      DeputyException(
        ErrorCode.agentFailed,
        'The $agent agent failed on $target'
        '${exitCode == null || exitCode == 0 ? '' : ' (exit code $exitCode)'}'
        ': ${error ?? 'no reason given'}',
        hint:
            'Fix what the agent reports, then run `$rerun` again. To run an '
            'agent yourself, use `--agent print` and give it the brief.',
      );

  Map<String, Object?> toJson() => {
    'status': status.json,
    'command': command,
    'exitCode': exitCode,
    'costUsd': costUsd,
    'summary': summary,
    'error': error,
  };
}

/// [text] trimmed and cut to its last [AgentRun.maxText] characters, or
/// null when it's empty. The end of an agent's output holds its summary.
String? tail(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.length <= AgentRun.maxText) return trimmed;
  return '…${trimmed.substring(trimmed.length - AgentRun.maxText + 1)}';
}
