import '../git.dart';
import '../guard.dart';
import 'agent.dart';

/// What [runGuarded] returns: the agent's run, and what the guard found.
typedef GuardedRun = ({AgentRun run, GuardReport report});

/// Runs [agent] on the brief at [briefPath] between a [Guard] snapshot and
/// its check, with [policy] saying what the agent may change (spec §6.6).
///
/// Every command that runs an agent goes through here: `generate` with
/// [GuardPolicy.generation], the `verify` rounds with
/// [GuardPolicy.compileFix], and triage with [GuardPolicy.triage].
///
/// The guard checks even when the agent fails, since it may have changed
/// files first. A violation wins: it throws the guard's error (exit 3).
/// Then an agent that couldn't start (`agent.not_found`) or failed
/// (`agent.failed`, about [target]) throws. [rerun] is the command a hint
/// tells the caller to run again. Each violation is passed to [log].
Future<GuardedRun> runGuarded({
  required AgentAdapter agent,
  required GitWorkTree git,
  required GuardPolicy policy,
  required String briefPath,
  required String target,
  required String rerun,
  required void Function(String line) log,
}) async {
  final guard = await Guard.before(git: git, policy: policy);
  AgentRun? run;
  Object? error;
  StackTrace? stack;
  try {
    run = await agent.run(briefPath: briefPath, packageRoot: git.root);
  } catch (e, s) {
    error = e;
    stack = s;
  }
  final report = await guard.after();
  report.describe().forEach(log);
  report.throwIfViolated(rerun: rerun);
  if (error != null) Error.throwWithStackTrace(error, stack!);
  if (!run!.succeeded) throw run.failure(target: target, rerun: rerun);
  return (run: run, report: report);
}
