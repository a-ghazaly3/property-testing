import 'dart:async';

import '../errors.dart';
import '../git.dart';
import '../guard.dart';
import 'agent.dart';

/// What [runGuarded] returns: the agent's run, and what the guard found.
typedef GuardedRun = ({AgentRun run, GuardReport report});

/// An error from [runGuarded], with what is known about the run: the
/// report's guard violations and the agent's cost still belong in the report
/// (spec §6.7).
class GuardedRunException extends DeputyException {
  GuardedRunException(
    super.code,
    super.message, {
    required super.hint,
    this.run,
    this.report,
  });

  GuardedRunException.from(DeputyException e, {this.run, this.report})
    : super(e.code, e.message, hint: e.hint);

  /// The agent's run, or null when the agent couldn't start.
  final AgentRun? run;

  /// What the guard found, or null when the guard itself failed.
  final GuardReport? report;
}

/// Runs [agent] on the brief at [briefPath] between a [Guard] snapshot and
/// its check, with [policy] saying what the agent may change (spec §6.6).
///
/// Every command that runs an agent goes through here: `generate` with
/// [GuardPolicy.generation], the `verify` rounds with
/// [GuardPolicy.compileFix], and triage with [GuardPolicy.triage].
///
/// The guard checks even when the agent fails, since it may have changed
/// files first, and when [interrupts] fires (Ctrl-C): deputy then waits for
/// the agent to exit, checks, and only then stops.
///
/// Throws a [GuardedRunException], in this order:
/// - the guard's error (exit 3) when the agent made a change it may not;
/// - `guard.not_undone` (exit 3) when the guard itself failed;
/// - `agent.not_found` when the agent couldn't start, and `agent.failed`
///   (about [target]) when it failed or was interrupted.
///
/// [rerun] is the command a hint tells the caller to run again. Each
/// violation, and each ignored file kept, is passed to [log].
Future<GuardedRun> runGuarded({
  required AgentAdapter agent,
  required GitWorkTree git,
  required GuardPolicy policy,
  required String briefPath,
  required String target,
  required String rerun,
  required void Function(String line) log,
  Stream<void> interrupts = const Stream.empty(),
}) async {
  final guard = await Guard.before(git: git, policy: policy);
  var interrupted = false;
  // Listening keeps Ctrl-C from ending deputy until the guard has checked.
  final listening = interrupts.listen((_) {
    interrupted = true;
    log(
      'deputy: interrupted. Waiting for the agent to stop, then undoing '
      'what it changed outside ${policy.allowedText}.',
    );
  });
  try {
    AgentRun? run;
    Object? error;
    StackTrace? stack;
    try {
      run = await agent.run(briefPath: briefPath, packageRoot: git.root);
    } catch (e, s) {
      error = e;
      stack = s;
    }

    final GuardReport report;
    try {
      report = await guard.after();
    } catch (e) {
      throw GuardedRunException(
        ErrorCode.guardNotUndone,
        'The guard failed while checking what the agent changed: $e',
        hint:
            'Restore the package from git: `git checkout ${git.head} -- .` '
            '(this also drops uncommitted changes under test/), and check '
            '`git status`. Then run `$rerun` again.',
        run: run,
      );
    }
    report.describe().forEach(log);
    final violation = report.error(rerun: rerun);
    if (violation != null) {
      throw GuardedRunException.from(violation, run: run, report: report);
    }
    if (error is DeputyException) {
      throw GuardedRunException.from(error, report: report);
    }
    if (error != null) Error.throwWithStackTrace(error, stack!);
    if (interrupted || !run!.succeeded) {
      final failed = interrupted
          ? AgentRun(
              agent: run!.agent,
              status: AgentRunStatus.failed,
              command: run.command,
              exitCode: run.exitCode,
              costUsd: run.costUsd,
              summary: run.summary,
              error: 'it was interrupted',
            )
          : run!;
      throw GuardedRunException.from(
        failed.failure(target: target, rerun: rerun),
        run: failed,
        report: report,
      );
    }
    return (run: run, report: report);
  } finally {
    await listening.cancel();
  }
}
