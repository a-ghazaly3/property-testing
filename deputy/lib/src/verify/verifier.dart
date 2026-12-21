import 'dart:io';

import 'package:path/path.dart' as p;

import '../agents/agent.dart';
import '../agents/guarded_run.dart';
import '../agents/print.dart';
import '../deputy_files.dart';
import '../errors.dart';
import '../git.dart';
import '../guard.dart';
import '../host.dart';
import '../output.dart';
import '../package.dart';
import 'diagnostics.dart';
import 'fix_brief.dart';
import 'lock.dart';
import 'outcome.dart';
import 'report.dart';
import 'test_events.dart';
import 'tools.dart';

/// Runs `verify` on a set of test files (spec §6.7). `deputy verify` and
/// `deputy generate` both go through [verify].
///
/// Without an [agent], it formats, analyzes and runs the tests once. With
/// one, it sends compile and load errors back to the agent, under the guard,
/// for at most [rounds] rounds:
///
/// ```
/// round = 0
/// loop
///   format the test files
///   analyze the test files; on errors: send them to the agent, round++, retry
///   run the tests with --reporter json and SHERIFF_REPORT=json
///   on load or compile errors: send them to the agent, round++, retry
///   stop when round > rounds (exit 2)
/// ```
///
/// Before each test run it rebuilds `.dart_tool/` ([VerifyTools.prepare]),
/// and with an agent it checks the clean-work-tree precondition again
/// first, so nothing an agent left behind runs with the tests.
class Verifier {
  Verifier({
    required this.package,
    required this.files,
    required this.tools,
    required this.processes,
    required this.rerun,
    required this.log,
    this.agent,
    this.git,
    this.rounds = 0,
    this.locked = const [],
    this.interrupts = const Stream.empty(),
  }) : assert(
         agent == null || agent is PrintAdapter || git != null,
         'An agent runs only under the guard, which needs the git work tree.',
       );

  final DartPackage package;

  /// The test files, relative to the package root with `/` separators.
  final List<String> files;

  final VerifyTools tools;
  final ProcessRunner processes;

  /// The command that runs this verification again, for hints.
  final String rerun;

  final void Function(String line) log;

  /// The agent that fixes compile errors, or null to call none. The `print`
  /// agent runs nothing: verify writes the brief and stops.
  final AgentAdapter? agent;

  /// The work tree, from [requireCleanWorkTree]. Needed when [agent] runs.
  final GitWorkTree? git;

  /// The most compile-fix rounds.
  final int rounds;

  /// Test files that hold a locked property (spec §10.2), which compile-fix
  /// rounds may not change: [PropertyLock.files] from `deputy.lock`. verify
  /// reads the lock again itself, so this only needs to be given when the
  /// caller already read it.
  final Iterable<String> locked;

  /// Ctrl-C and SIGTERM, passed on to [runGuarded].
  final Stream<ProcessSignal> interrupts;

  /// The compile-fix rounds so far. When [verify] throws (a guard violation,
  /// a failed agent), this still holds every round, the failed one last,
  /// so the report can list the agent's runs, cost and guard reports.
  final agentRounds = <AgentRound>[];

  /// Runs the loop, then the steps after it, and returns what it found.
  ///
  /// Throws a [GuardedRunException] when an agent round breaks the guard
  /// (exit 3) or fails (exit 4), and a `DeputyException` when a tool fails.
  Future<VerifyOutcome> verify() async {
    _lockedAtStart = PropertyLock.read(package.root).files;
    VerifyOutcome outcome;
    try {
      outcome = await _loop();
    } on GuardedRunException catch (e) {
      // Keep the guard's violations and the agent's cost in the report
      // before the error ends the run.
      VerifyReport(
        files: files,
        agentRounds: agentRounds,
        error: e,
      ).write(package.root);
      rethrow;
    }
    try {
      outcome = await _applyLock(outcome);
    } on DeputyException catch (e) {
      // The replay failed: the new entries are written, and so is the
      // report, before the error ends the run.
      VerifyReport(
        files: files,
        agentRounds: agentRounds,
        outcome: outcome,
        error: e,
      ).write(package.root);
      rethrow;
    }
    final lockError = outcome.lock.error();
    // Triage (spec §6.7) is deferred past v0.1: failures are reported as is.
    VerifyReport(
      files: files,
      agentRounds: agentRounds,
      outcome: outcome,
      error: lockError,
    ).write(package.root);
    log('deputy: wrote the report: $reportMarkdown and $reportJson.');
    if (lockError != null) throw lockError;
    return outcome;
  }

  /// Checks [outcome] against `deputy.lock`, updates the lock, and returns
  /// [outcome] with what changed (spec §10.2):
  ///
  /// - a locked property whose fingerprint changed, or that is gone, is a
  ///   violation ([LockSummary.changed]); the caller throws its error;
  /// - a property that failed with a counterexample, and isn't locked yet,
  ///   is locked, with its fingerprint, seed and reproduce string;
  /// - a locked property that passed unchanged runs again with the seed that
  ///   failed. When it passes again, the bug is fixed and its entry is
  ///   removed. When it fails, the first pass was luck: it counts as failed.
  Future<VerifyOutcome> _applyLock(VerifyOutcome outcome) async {
    final lock = PropertyLock.read(package.root);
    TestOutcome? ran(LockEntry e) => outcome.tests
        .where((t) => t.file == e.file && t.name == e.name)
        .firstOrNull;

    final changed = <LockViolation>[];
    final fixed = <LockEntry>[];
    final notRun = <LockEntry>[];
    final loaded = {
      ...files,
    }.difference({for (final e in outcome.loadErrors) e.file});
    for (final entry in lock.entries.values) {
      final test = ran(entry);
      final current = currentSource(package.root, entry, test: test);
      if (current == null || current.fingerprint != entry.fingerprint) {
        changed.add(LockViolation(entry, current));
      } else if (test?.status == TestStatus.passed) {
        fixed.add(entry);
      } else if (loaded.contains(entry.file) &&
          outcome.status != VerifyStatus.compileErrors &&
          (test == null || test.status == TestStatus.skipped)) {
        notRun.add(entry);
      }
    }

    final added = <LockEntry>[];
    for (final test in outcome.tests) {
      final record = test.record;
      final file = test.file;
      if (test.status != TestStatus.failed ||
          record?.failure == null ||
          file == null) {
        continue;
      }
      final id = LockEntry.idFor(file, test.name);
      if (lock.entries.containsKey(id)) continue;
      final twins = outcome.tests.where(
        (t) => t.file == file && t.name == test.name,
      );
      if (twins.length > 1) {
        throw DeputyException(
          ErrorCode.lockDuplicateName,
          '"${test.name}" failed, and ${twins.length} tests in $file have '
          'that full name, so deputy can\'t lock the one that failed: they '
          'would share an id in $lockFile.',
          hint:
              'Give each property in $file its own description, e.g. '
              "`forAll1('${record!.property ?? test.name} (2)', …)`. Then "
              'run `$rerun` again.',
        );
      }
      final source = sourceToLock(package.root, test);
      if (source == null) continue;
      final entry = LockEntry(
        id: id,
        file: file,
        name: test.name,
        fingerprint: source.fingerprint,
        source: source.source,
        wholeFile: source.wholeFile,
        property: record!.property,
        kind: record.kind,
        seed: record.seed,
        reproduce: record.failure!.reproduce,
        casesBeforeFailure: record.failure!.casesBeforeFailure,
      );
      lock.entries[id] = entry;
      added.add(entry);
    }

    // A changed property ends the run, so nothing is cleared then.
    final cleared = <LockEntry>[];
    final tests = List.of(outcome.tests);
    if (changed.isEmpty) {
      for (final entry in fixed) {
        if (entry.seed == null) {
          log(
            'deputy: "${entry.name}" passed, but its entry in $lockFile has '
            'no seed to replay, so it stays locked. A person can remove the '
            'entry in review.',
          );
          continue;
        }
        final TestOutcome again;
        try {
          again = await _replay(entry);
        } on DeputyException {
          // Keep what this run found: new entries, and those already
          // cleared.
          if (added.isNotEmpty || cleared.isNotEmpty) lock.write(package.root);
          rethrow;
        }
        if (again.status == TestStatus.passed) {
          lock.entries.remove(entry.id);
          cleared.add(entry);
          continue;
        }
        log(
          'deputy: "${entry.name}" passed, but failed again with seed '
          '${entry.seed}, the seed of its locked failure.',
        );
        final i = tests.indexWhere(
          (t) => t.file == entry.file && t.name == entry.name,
        );
        tests[i] = again;
      }
    }

    if (added.isNotEmpty || cleared.isNotEmpty) {
      lock.write(package.root);
      log(
        [
          if (added.isNotEmpty)
            'deputy: locked ${_count(added.length, 'failed property', 'failed properties')} '
                'in $lockFile.',
          if (cleared.isNotEmpty)
            'deputy: removed ${_count(cleared.length, 'fixed property', 'fixed properties')} '
                'from $lockFile.',
        ].join(' '),
      );
    }
    // A skipped locked property would hide its bug: it counts as failed.
    for (final entry in notRun) {
      final test = ran(entry);
      final why = test == null ? 'didn\'t run' : 'was skipped';
      log(
        'deputy: the locked property "${entry.name}" $why, so it counts as '
        'failed: a locked property must run until its bug is fixed.',
      );
      final failed = TestOutcome(
        // 0 is never a test's id: the runner gives it to the first suite.
        id: test?.id ?? 0,
        name: entry.name,
        file: entry.file,
        line: test?.line,
        status: TestStatus.failed,
        errors: [
          'This property is locked in $lockFile (id ${entry.id}) and $why. '
              'Remove the skip, or run its file, until its bug is fixed.',
        ],
      );
      final i = tests.indexWhere(
        (t) => t.file == entry.file && t.name == entry.name,
      );
      if (i < 0) {
        tests.add(failed);
      } else {
        tests[i] = failed;
      }
    }
    final status =
        outcome.status == VerifyStatus.passed &&
            tests.any((t) => t.status.fails)
        ? VerifyStatus.failed
        : outcome.status;
    return outcome.copyWith(
      tests: tests,
      status: status,
      lock: LockSummary(
        locked: [
          for (final id in lock.entries.keys.toList()..sort())
            lock.entries[id]!,
        ],
        added: added,
        cleared: cleared,
        changed: changed,
      ),
    );
  }

  /// Runs [entry]'s property again with the seed of its locked failure, and
  /// returns how it ended.
  Future<TestOutcome> _replay(LockEntry entry) async {
    final seed = entry.seed!;
    log(
      'deputy: "${entry.name}" passed. Running it again with seed $seed, '
      'the seed of its locked failure.',
    );
    final report = await tools.test(
      [entry.file],
      rerun: rerun,
      name: entry.name,
      seed: seed,
      runs: entry.replayRuns,
    );
    return report.tests.where((t) => t.name == entry.name).firstOrNull ??
        (throw DeputyException(
          ErrorCode.toolFailed,
          'deputy ran "${entry.name}" in ${entry.file} again with seed '
          '$seed, and it didn\'t run.',
          hint:
              'Run `${package.tool} test ${entry.file}` yourself to see '
              'why, then run `$rerun` again.',
        ));
  }

  Future<VerifyOutcome> _loop() async {
    var round = 0;
    while (true) {
      if (git != null) {
        // The guard undid what an agent changed outside test/ (generate's
        // agent, or the last round's); check that nothing else is left
        // before using the package again.
        await requireCleanWorkTree(processes, package.root, rerun: rerun);
      }
      // pub get first: in a fresh clone the analyzer can't resolve
      // `package:test` without it, and after an agent round it rebuilds
      // package_config.json from the lock file.
      await tools.prepare();
      await tools.format(files);
      final diagnostics = await tools.analyze(files);
      if (diagnostics.isNotEmpty) {
        log(
          'deputy: the analyzer found ${_count(diagnostics.length, 'error')} '
          'in the test files.',
        );
        if (await _fix(round + 1, RoundReason.analysis, diagnostics)) {
          round++;
          continue;
        }
        return _outcome(
          VerifyStatus.compileErrors,
          round,
          diagnostics: diagnostics,
        );
      }

      log('deputy: running ${_count(files.length, 'test file')}.');
      final report = await tools.test(files, rerun: rerun);
      if (report.loadErrors.isNotEmpty) {
        log(
          'deputy: ${_count(report.loadErrors.length, 'test file')} failed '
          'to load.',
        );
        // A property that ran and failed is a result: lock its file for the
        // next rounds, so the agent can't change the property to pass.
        _failedInLoop.addAll([
          for (final t in report.tests)
            if (t.isProperty && t.status.fails && t.file != null) t.file!,
        ]);
        if (await _fix(
          round + 1,
          RoundReason.load,
          const [],
          report.loadErrors,
        )) {
          round++;
          continue;
        }
        return _outcome(
          VerifyStatus.compileErrors,
          round,
          tests: report.tests,
          loadErrors: report.loadErrors,
        );
      }
      return _outcome(
        report.tests.any((t) => t.status.fails)
            ? VerifyStatus.failed
            : VerifyStatus.passed,
        round,
        tests: report.tests,
      );
    }
  }

  /// Sends the errors to the agent for round [round]. Returns whether it
  /// ran, so the loop should retry.
  Future<bool> _fix(
    int round,
    RoundReason reason,
    List<Diagnostic> diagnostics, [
    List<LoadError> loadErrors = const [],
  ]) async {
    final agent = this.agent;
    if (agent == null) return false;
    final handOff = agent is PrintAdapter;
    if (!handOff && round > rounds) {
      log(
        'deputy: the ${agent.name} agent had ${_count(rounds, 'round')} to '
        'fix the errors, and they remain.',
      );
      return false;
    }
    final brief = fixBriefPath(round);
    final briefPath = p.join(package.root, brief);
    // Never through a link an earlier agent run planted in .dart_tool/.
    writeDeputyFile(
      package.root,
      brief,
      buildFixBrief(
        package: package,
        files: files,
        round: round,
        rounds: handOff ? round : rounds,
        diagnostics: diagnostics,
        loadErrors: loadErrors,
        locked: _locked,
      ),
    );
    if (handOff) {
      agentRounds.add(
        AgentRound(
          round: round,
          reason: reason,
          brief: brief,
          run: await agent.run(briefPath: briefPath, packageRoot: package.root),
        ),
      );
      log(
        'deputy: wrote the brief for the errors: $brief. Give it to your '
        'agent, then run `$rerun` again.',
      );
      return false;
    }

    log(
      'deputy: round $round of $rounds: sending the errors to the '
      '${agent.name} agent. This can take several minutes.',
    );
    try {
      final (:run, :report) = await runGuarded(
        agent: agent,
        git: git!,
        policy: GuardPolicy.compileFix(locked: _locked),
        briefPath: briefPath,
        target: 'compile-fix round $round',
        rerun: rerun,
        log: log,
        interrupts: interrupts,
      );
      agentRounds.add(
        AgentRound(
          round: round,
          reason: reason,
          brief: brief,
          run: run,
          report: report,
        ),
      );
    } on GuardedRunException catch (e) {
      agentRounds.add(
        AgentRound(
          round: round,
          reason: reason,
          brief: brief,
          run: e.run,
          report: e.report,
        ),
      );
      rethrow;
    }
    await _requireTestFiles(agentRounds.last);
    return true;
  }

  /// Throws `guard.test_deleted` when the agent deleted one of [files]: the
  /// guard allows that under `test/`, but verify would then check less than
  /// it was asked to.
  Future<void> _requireTestFiles(AgentRound round) async {
    final missing = [
      for (final f in files)
        if (!File(p.join(package.root, f)).existsSync()) f,
    ];
    if (missing.isEmpty) return;
    final tracked = await git!.indexEntries();
    final restorable = [
      for (final f in missing)
        if (tracked.containsKey(f)) f,
    ];
    final lost = [
      for (final f in missing)
        if (!tracked.containsKey(f)) f,
    ];
    throw GuardedRunException(
      ErrorCode.guardTestDeleted,
      'In compile-fix round ${round.round}, the ${agent!.name} agent deleted '
      '${missing.length == 1 ? 'a test file' : 'test files'} deputy was '
      'verifying: ${missing.join(', ')}. An agent may fix a test file, not '
      'remove it.',
      hint: [
        if (restorable.isNotEmpty)
          'Bring ${restorable.length == 1 ? 'it' : 'them'} back with `git '
              'checkout -- ${restorable.map(shellQuote).join(' ')}`.',
        if (lost.isNotEmpty)
          '${lost.join(', ')} ${lost.length == 1 ? 'was' : 'were'} never '
              'committed, so git can\'t bring ${lost.length == 1 ? 'it' : 'them'} '
              'back: write ${lost.length == 1 ? 'it' : 'them'} again, or leave '
              '${lost.length == 1 ? 'it' : 'them'} out.',
        'Then run `$rerun` again.',
      ].join(' '),
      run: round.run,
      report: round.report,
    );
  }

  /// The test files no compile-fix round may change: [locked], and the files
  /// of properties that failed in an earlier round of this run.
  Set<String> get _locked => {...locked, ..._lockedAtStart, ..._failedInLoop};

  /// The files in `deputy.lock` when [verify] started.
  Set<String> _lockedAtStart = const {};

  /// Files of properties that ran and failed during the loop, while another
  /// file failed to load.
  final _failedInLoop = <String>{};

  VerifyOutcome _outcome(
    VerifyStatus status,
    int round, {
    List<TestOutcome> tests = const [],
    List<Diagnostic> diagnostics = const [],
    List<LoadError> loadErrors = const [],
  }) => VerifyOutcome(
    files: files,
    status: status,
    tests: tests,
    diagnostics: diagnostics,
    loadErrors: loadErrors,
    agent: agent?.name,
    roundsUsed: round,
    roundLimit: rounds,
    agentRounds: List.unmodifiable(agentRounds),
  );
}

String _count(int n, String noun, [String? nouns]) =>
    n == 1 ? '1 $noun' : '$n ${nouns ?? '${noun}s'}';
