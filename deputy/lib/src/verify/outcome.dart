import '../agents/agent.dart';
import '../errors.dart';
import '../guard.dart';
import 'diagnostics.dart';
import 'lock.dart';
import 'test_events.dart';

/// How a `verify` run ended.
enum VerifyStatus {
  /// The tests compiled and ran, and every one passed (exit 0).
  passed('passed', ExitCodes.ok),

  /// The tests compiled and ran, and at least one failed (exit 1).
  failed('failed', ExitCodes.testFailed),

  /// The tests don't compile or load (exit 2). With `--agent`, the agent
  /// didn't fix them within `rounds`.
  compileErrors('compile-errors', ExitCodes.compileErrors);

  const VerifyStatus(this.json, this.exitCode);

  final String json;
  final int exitCode;
}

/// Why `verify` sent its test files back to the agent.
enum RoundReason {
  /// The analyzer reported errors.
  analysis('analysis'),

  /// The tests failed to load or compile when they ran.
  load('load');

  const RoundReason(this.json);

  final String json;
}

/// One compile-fix round: what deputy sent the agent, and what came back.
class AgentRound {
  AgentRound({
    required this.round,
    required this.reason,
    required this.brief,
    this.run,
    this.report,
  });

  /// 1 for the first round.
  final int round;

  final RoundReason reason;

  /// The brief, relative to the package root.
  final String brief;

  /// The agent's run, or null when it couldn't start.
  final AgentRun? run;

  /// What the guard found, or null when no agent ran (`print`) or the guard
  /// itself failed.
  final GuardReport? report;

  Map<String, Object?> toJson() => {
    'round': round,
    'reason': reason.json,
    'brief': brief,
    'run': run?.toJson(),
    'guard': report?.toJson(),
  };
}

/// What `verify` found: the seam the property lock, triage and the report
/// (ticket B7) build on.
///
/// It lists every test in the files with its id, file, line, description
/// and status, and for each property its parsed `SHERIFF/1` record; or, when
/// the tests didn't compile or load, the errors. It also keeps the rounds
/// used, the agent's runs and cost, and the guard's reports.
class VerifyOutcome {
  VerifyOutcome({
    required this.files,
    required this.status,
    this.tests = const [],
    this.diagnostics = const [],
    this.loadErrors = const [],
    this.agent,
    this.roundsUsed = 0,
    this.roundLimit = 0,
    this.agentRounds = const [],
    this.lock = const LockSummary(),
  });

  /// [this] with [tests], [status] or [lock] replaced.
  VerifyOutcome copyWith({
    List<TestOutcome>? tests,
    VerifyStatus? status,
    LockSummary? lock,
  }) => VerifyOutcome(
    files: files,
    status: status ?? this.status,
    tests: tests ?? this.tests,
    diagnostics: diagnostics,
    loadErrors: loadErrors,
    agent: agent,
    roundsUsed: roundsUsed,
    roundLimit: roundLimit,
    agentRounds: agentRounds,
    lock: lock ?? this.lock,
  );

  /// The test files, relative to the package root.
  final List<String> files;

  final VerifyStatus status;

  /// Every test that ran, in the order it started: sheriff properties (with
  /// a record) and plain tests. Empty when the analyzer stopped verify. When
  /// some test files failed to load, it holds the tests of the files that
  /// did, failures included, though [status] is then
  /// [VerifyStatus.compileErrors].
  final List<TestOutcome> tests;

  /// The analyzer's errors, when that's where verify stopped.
  final List<Diagnostic> diagnostics;

  /// The files that failed to load or compile when the tests ran, when
  /// that's where verify stopped.
  final List<LoadError> loadErrors;

  /// The agent's name, or null when verify ran without `--agent`.
  final String? agent;

  /// How many times the test files went back to the agent.
  final int roundsUsed;

  /// The most rounds allowed (`--rounds`, or `rounds` in `deputy.yaml`).
  final int roundLimit;

  /// One entry per compile-fix round, in order.
  final List<AgentRound> agentRounds;

  /// What verify did with `deputy.lock` (spec §10.2).
  final LockSummary lock;

  int get exitCode => status.exitCode;

  /// The sheriff properties among [tests].
  List<TestOutcome> get properties => [
    for (final t in tests)
      if (t.isProperty) t,
  ];

  /// The tests whose status fails the run.
  List<TestOutcome> get failures => [
    for (final t in tests)
      if (t.status.fails) t,
  ];

  /// The total cost of the agent runs that report one, or null when none
  /// does.
  num? get costUsd {
    final costs = [
      for (final r in agentRounds)
        if (r.run?.costUsd case final num cost) cost,
    ];
    return costs.isEmpty ? null : costs.reduce((a, b) => a + b);
  }

  Map<String, Object?> toJson() => {
    'files': files,
    'status': status.json,
    'tests': [for (final t in tests) testJson(t)],
    'totals': _totals(),
    'diagnostics': [for (final d in diagnostics) d.toJson()],
    'loadErrors': [for (final e in loadErrors) e.toJson()],
    'agent': agent,
    'rounds': {'used': roundsUsed, 'limit': roundLimit},
    'agentRounds': [for (final r in agentRounds) r.toJson()],
    'costUsd': costUsd,
    'lock': lock.toJson(),
  };

  Map<String, int> _totals() {
    int count(TestStatus s) => tests.where((t) => t.status == s).length;
    return {
      'tests': tests.length,
      'properties': properties.length,
      for (final s in TestStatus.values) s.json: count(s),
    };
  }

  /// [test] as `deputy.verify/1` lists it.
  static Map<String, Object?> testJson(TestOutcome test) {
    final record = test.record;
    return {
      'testId': test.id,
      'name': test.name,
      'file': test.file,
      'line': test.line,
      'status': test.status.json,
      'property': record == null
          ? null
          : {
              'description': record.property,
              'kind': record.kind,
              'verdict': record.verdict,
              'wording': record.wording,
              'cases': record.cases,
              'seed': record.seed,
              'failure': record.failure?.toJson(),
              'healthCheck': record.healthCheck,
            },
      // A property's error is in its failure. A plain test's is here, and
      // so is one that came after a property held (it failed later).
      'error': record?.failure != null || test.errors.isEmpty
          ? null
          : _cut(test.errors.join('\n')),
    };
  }

  /// [text] cut to [maxText] characters.
  static String _cut(String text) =>
      text.length <= maxText ? text : '${text.substring(0, maxText - 1)}…';

  /// The most characters of a test's error deputy prints.
  static const maxText = 2000;
}
