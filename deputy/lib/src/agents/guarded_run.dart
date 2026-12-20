import 'dart:async';
import 'dart:io' show ProcessSignal;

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
/// files first, and when [interrupts] fires (Ctrl-C, SIGTERM). Each signal
/// is passed on to the agent, the first as it is and any later one as
/// SIGKILL; a signal that comes before the agent has started reaches it as
/// it starts. deputy waits for the agent to exit, checks, and only then
/// stops.
///
/// Throws a [GuardedRunException] for every deputy error, in this order:
/// - an error taking the snapshot, before the agent runs (`tool.failed`
///   when git fails), with neither run nor report;
/// - the guard's error (exit 3) when the agent made a change it may not;
/// - `guard.not_undone` (exit 3) when the guard itself failed;
/// - `agent.not_found` when the agent couldn't start, and `agent.failed`
///   (about [target]) when it failed or was interrupted.
///
/// Any other error is a bug in deputy and passes through as it is: from the
/// snapshot, at once; from the agent adapter, only once the guard has
/// checked and found nothing to report.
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
  Stream<ProcessSignal> interrupts = const Stream.empty(),
}) async {
  final Guard guard;
  try {
    guard = await Guard.before(git: git, policy: policy);
  } on DeputyException catch (e) {
    throw GuardedRunException.from(e);
  }
  // Every signal so far, replayed to the agent's process when it starts, so
  // one that comes before the process exists still reaches it.
  final received = <ProcessSignal>[];
  final forwards = <MultiStreamController<ProcessSignal>>{};
  final signals = Stream<ProcessSignal>.multi((forward) {
    received.forEach(forward.add);
    forwards.add(forward);
    forward.onCancel = () => forwards.remove(forward);
  });
  var agentRunning = true;
  // Listening keeps Ctrl-C from ending deputy until the guard has checked.
  final listening = interrupts.listen((signal) {
    received.add(signal);
    for (final forward in [...forwards]) {
      forward.add(signal);
    }
    log(switch ((received.length, agentRunning)) {
      (1, true) =>
        'deputy: interrupted. Passing the signal on to the agent, then '
            'undoing what it changed outside ${policy.allowedText}. '
            'Interrupt again to kill the agent.',
      (_, true) =>
        'deputy: interrupted again. Killing the agent; the guard still '
            'checks what it changed before deputy exits.',
      (_, false) =>
        'deputy: interrupted. The guard is checking what the agent changed; '
            'deputy exits when it is done.',
    });
  });
  try {
    AgentRun? run;
    Object? error;
    StackTrace? stack;
    try {
      run = await agent.run(
        briefPath: briefPath,
        packageRoot: git.root,
        signals: signals,
      );
    } catch (e, s) {
      error = e;
      stack = s;
    } finally {
      agentRunning = false;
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
    // A signal during the check stops deputy too, so it counts.
    final interrupted = received.isNotEmpty;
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
