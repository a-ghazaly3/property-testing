import 'dart:io' show ProcessSignal;

import 'agent.dart';

/// The `print` agent: runs nothing. deputy has already written the brief,
/// and prints its path, so a person can hand it to any agent and then run
/// `deputy verify` (spec §6.5).
class PrintAdapter implements AgentAdapter {
  const PrintAdapter();

  @override
  String get name => 'print';

  @override
  Future<AgentRun> run({
    required String briefPath,
    required String packageRoot,
    Stream<ProcessSignal>? signals,
  }) async => AgentRun(agent: name, status: AgentRunStatus.handedOff);
}
