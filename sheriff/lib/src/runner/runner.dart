import 'dart:async';

import '../api/failures.dart';
import '../api/settings.dart';
import '../core/case.dart';
import '../core/choice.dart';
import '../core/exhaust_values.dart';
import '../core/random_values.dart';
import '../core/test_case.dart';
import '../gen/misuse.dart';
import '../platform/database.dart'
    if (dart.library.io) '../platform/database_io.dart';
import '../platform/env.dart' if (dart.library.io) '../platform/env_io.dart';
import '../platform/overrides.dart';
import '../random/prng.dart';
import '../report/format.dart';
import '../report/record.dart';
import '../report/reproduce.dart';
import 'health.dart';
import 'shrink.dart';
import 'mutate.dart';
import 'statistics.dart';

/// Set on the zone while a property body runs, so a nested property fails
/// at once (spec §10.1).
const insideProperty = #sheriff.insideProperty;

/// Set on the zone while a case's body runs, to that case, so the top-level
/// `assume` can find it (spec §2.1).
const currentCase = #sheriff.currentCase;

/// Set on the zone during a stateful property's exhaust phase, to the
/// [MergedStates] the cases share (spec §3.6).
const mergedStatesKey = #sheriff.mergedStates;

/// The model states a stateful exhaust phase has reached, for merging.
final class MergedStates {
  /// For each state, by its model's `toString()`: the least number of steps
  /// it was reached in, and the choices of the path that reached it so.
  final Map<String, ({int depth, String path})> seen = {};

  /// Whether a model had no `toString()` of its own, so states couldn't be
  /// told apart and none were merged.
  bool unmergeable = false;
}

/// Throws a [MisuseError] when called from inside a property body.
///
/// The fix is to declare the property at the top level of `main`, or inside
/// a `group`.
void guardNotNested() {
  if (Zone.current[insideProperty] == true) {
    misuse(
      'A property was declared inside another property. '
          'Declare it at the top level of main, or inside a group.',
      'void main() {\n'
          "      property('description', (t) {});\n"
          '    }',
    );
  }
}

/// [Settings] after the environment overrides, with the seed filled in.
final class ResolvedSettings {
  /// The settings one run uses.
  const ResolvedSettings({
    required this.runs,
    required this.seed,
    required this.maxShrinks,
    required this.maxSteps,
    required this.phases,
    required this.verbosity,
    required this.reportJson,
    this.deadline,
    this.database = false,
    this.databaseDir,
  });

  /// The longest a case's body may take, or `null` for no limit.
  final Duration? deadline;

  /// Whether the failure database is on (spec §3.7).
  final bool database;

  /// The database's directory, or `null` for the default.
  final String? databaseDir;

  /// How many valid cases the generate phase runs.
  final int runs;

  /// The seed the run uses. A fresh one when none was configured.
  final int seed;

  /// The most shrink steps the shrinker accepts.
  final int maxShrinks;

  /// The most steps one stateful case runs.
  final int maxSteps;

  /// Which phases run, in [Phase] order.
  final List<Phase> phases;

  /// How much a passing property prints.
  final Verbosity verbosity;

  /// Whether `SHERIFF_REPORT` is `json`. The run then prints one
  /// `SHERIFF/1` line (spec §4.2).
  final bool reportJson;
}

/// Applies [overrides] on top of [settings].
///
/// An override of `null` leaves the setting from [settings]. When no seed is
/// set anywhere, the seed is the current time in microseconds. Throws a
/// [MisuseError] when the run count is below 1. `maxSteps` is checked by
/// `stateful`, the only kind of property it applies to.
ResolvedSettings resolveSettings(
  Settings? settings,
  SheriffOverrides overrides,
) {
  final base = settings ?? const Settings();
  final runs = overrides.runs ?? base.runs;
  if (runs < 1) {
    misuse(
      'Settings(runs: $runs): runs counts valid cases, and it has to be '
          'at least 1.',
      'Settings(runs: 100)',
    );
  }
  return ResolvedSettings(
    runs: runs,
    seed: overrides.seed ?? base.seed ?? DateTime.now().microsecondsSinceEpoch,
    maxShrinks: base.maxShrinks,
    maxSteps: base.maxSteps,
    phases: base.phases,
    verbosity: base.verbosity,
    reportJson: overrides.reportJson,
    deadline: base.deadline,
    database: base.database ?? overrides.database,
    databaseDir: overrides.databaseDir,
  );
}

/// The edge-bias probability for case number [index] of a run of [runs]
/// (spec §3.2).
///
/// [index] counts valid cases so far, starting at 0. The first 10% of cases
/// use [earlyEdgeBias], and the rest use [lateEdgeBias].
double edgeBiasFor(int index, int runs) =>
    index * 10 < runs ? earlyEdgeBias : lateEdgeBias;

/// The collection mean for case number [index] of a run of [runs]
/// (spec §3.2).
///
/// The first 10% of cases use 2. After that the mean grows linearly, and the
/// last case uses 20.
double collectionMeanFor(int index, int runs) {
  if (runs < 1 || index * 10 < runs) return 2;
  final firstLate = (runs + 9) ~/ 10;
  final last = runs - 1;
  if (index >= last || last <= firstLate) return 20;
  final t = (index - firstLate) / (last - firstLate);
  return 2 + 18 * t;
}

/// The label of the span that holds one step of a stateful case.
///
/// The shrinker deletes steps as spans. The too-large health check skips
/// these spans, since they aren't draws the user can bound.
const stepSpanLabel = 'step';

/// What a stateful case did, for its failure report (spec §4.1, §4.2).
final class CaseSteps {
  /// The steps a case ran, how it failed, and a key for that failure.
  const CaseSteps({
    required this.steps,
    required this.failure,
    required this.failureKey,
  });

  /// The steps, in order. The last one is the step that failed, unless the
  /// case failed before its first step.
  final List<StepView> steps;

  /// How the case failed, such as `invariant 'value matches model' failed
  /// after step 2`.
  final String failure;

  /// Which check failed, such as an invariant's name, without the step
  /// number. A shrink candidate counts only when its key is the original
  /// failure's, so the shrinker doesn't slide from one failing check to
  /// another.
  final String failureKey;
}

/// Reads what a finished stateful case did, or returns `null` for a case
/// that isn't stateful.
typedef StepsOf = CaseSteps? Function(ConcreteTestCase t);

/// Runs one property: the reproduce phase, then generate, then shrink on a
/// failure (spec §3.3, §3.5).
///
/// With [exhaustive], the exhaust phase runs before generate (spec §3.6).
/// [overrides] defaults to the process environment
/// on the VM and to nothing on the web. Tests pass [SheriffOverrides] so a
/// variable in the surrounding process doesn't change them.
///
/// A passing run prints nothing, unless [Settings.verbosity] is
/// [Verbosity.verbose]. Then it prints the tested wording (spec §4.3).
/// With `SHERIFF_REPORT=json` it prints one `SHERIFF/1` line instead, on
/// success, on failure, and on a health check.
///
/// A stateful property passes [stepsOf]. The report then lists the failing
/// case's steps instead of its labelled values, and the passing wording
/// counts action sequences.
Future<void> runProperty({
  required String description,
  required String declarer,
  required FutureOr<void> Function(TestCase t) body,
  Settings? settings,
  Exhaustive? exhaustive,
  List<Map<String, Object?>>? examples,
  String? reproduce,
  SheriffOverrides? overrides,
  StepsOf? stepsOf,
}) {
  return runZoned(
    () => _run(
      _Property(
        description: description,
        declarer: declarer,
        body: body,
        stepsOf: stepsOf,
        examples: examples ?? const [],
      ),
      settings: settings,
      exhaustive: exhaustive,
      reproduce: reproduce,
      overrides: overrides ?? readEnvironment(),
    ),
    zoneValues: {insideProperty: true},
  );
}

/// One property being run: how it was declared, its body, and how to read a
/// stateful case's steps.
final class _Property {
  _Property({
    required this.description,
    required this.declarer,
    required FutureOr<void> Function(TestCase t) body,
    required this.stepsOf,
    required this.examples,
  }) : _body = body;

  final String description;
  final String declarer;
  final FutureOr<void> Function(TestCase t) _body;
  final StepsOf? stepsOf;

  /// The explicit examples, as maps from label to value (spec §2.3).
  final List<Map<String, Object?>> examples;

  /// `Settings.deadline`, set once the settings are resolved.
  Duration? deadline;

  /// The property's body, which fails with [DeadlineExceeded] when it takes
  /// longer than [deadline].
  FutureOr<void> Function(TestCase t) get body {
    final limit = deadline;
    final raw = _body;
    if (limit == null) return raw;
    return (t) async {
      final watch = Stopwatch()..start();
      await raw(t);
      watch.stop();
      if (watch.elapsed > limit) throw DeadlineExceeded(watch.elapsed, limit);
    };
  }

  /// The failure database's key for this property (spec §3.7).
  String get databaseKey =>
      fnv1a32('$declarer $description').toRadixString(16).padLeft(8, '0');

  /// Whether [candidate] fails the same way as the case [original] did with
  /// [error] (spec §3.3): with the same exception type and, in a stateful
  /// property, in the same check.
  bool sameFailure(
      Object error, ConcreteTestCase original, _Outcome candidate) {
    final next = candidate.error;
    if (candidate.status != CaseStatus.interesting ||
        next == null ||
        next.runtimeType != error.runtimeType) {
      return false;
    }
    final steps = stepsOf;
    if (steps == null) return true;
    return steps(original)?.failureKey == steps(candidate.case_)?.failureKey;
  }

  /// The tested-verdict sentence for [cases] passing cases (spec §4.3).
  String wording(ResolvedSettings resolved, int cases) => stepsOf == null
      ? testedWording(cases, resolved.seed)
      : statefulTestedWording(cases, resolved.maxSteps, resolved.seed);
}

Future<void> _run(
  _Property property, {
  required Settings? settings,
  required Exhaustive? exhaustive,
  required String? reproduce,
  required SheriffOverrides overrides,
}) async {
  final resolved = resolveSettings(settings, overrides);
  if (exhaustive != null && exhaustive.budget < 1) {
    misuse(
      'Exhaustive(budget: ${exhaustive.budget}): the budget counts cases, '
          'and it has to be at least 1.',
      'Exhaustive(budget: 100000)',
    );
  }

  property.deadline = resolved.deadline;

  if (reproduce != null && reproduce.isNotEmpty) {
    await _reproduce(property, reproduce, resolved);
    return;
  }

  if (resolved.phases.contains(Phase.explicit)) {
    await _explicit(property, resolved);
  }
  if (resolved.database && resolved.phases.contains(Phase.reuse)) {
    await _reuse(property, resolved);
  }

  _Exhausted? exhausted;
  if (exhaustive != null && resolved.phases.contains(Phase.exhaust)) {
    exhausted = await _exhaust(property, exhaustive, resolved);
    if (exhausted.complete) {
      _passExhaustive(property, resolved, exhausted);
      return;
    }
  }

  if (!resolved.phases.contains(Phase.generate)) return;

  final prng = Prng.forProperty(resolved.seed, property.description);
  var valid = 0;
  var invalid = 0;
  var overruns = 0;
  final largest = _SpanSize();
  final rejections = RejectionCounts();
  final statistics = Statistics();
  final best = <String, ({double score, List<Choice<Object>> choices})>{};

  while (valid < resolved.runs) {
    final outcome = await _runBody(
      ConcreteTestCase.generate(
        prng,
        edgeBias: edgeBiasFor(valid, resolved.runs),
        collectionMean: collectionMeanFor(valid, resolved.runs),
      ),
      property.body,
    );
    switch (outcome.status) {
      case CaseStatus.interesting:
        await _failFrom(
          property,
          resolved,
          outcome,
          cases: valid + 1,
          invalid: invalid,
          statistics: statistics,
        );
      case CaseStatus.invalid:
        invalid++;
        rejections.add(outcome.case_.rejection);
        if (tooManyRejections(valid: valid, invalid: invalid)) {
          _health(
            resolved: resolved,
            declarer: property.declarer,
            description: property.description,
            cases: valid,
            invalid: invalid,
            statistics: statistics,
            message: filterFailure(
              valid: valid,
              invalid: invalid,
              rejections: rejections,
            ),
          );
        }
      case CaseStatus.overrun:
        overruns++;
        _rememberLargest(outcome.case_, largest);
        final total = valid + invalid + overruns;
        if (tooManyOverruns(total: total, overruns: overruns)) {
          _health(
            resolved: resolved,
            declarer: property.declarer,
            description: property.description,
            cases: valid,
            invalid: invalid,
            statistics: statistics,
            message: overrunFailure(
              overruns: overruns,
              total: total,
              label: largest.label,
              maxSteps: property.stepsOf == null ? null : resolved.maxSteps,
            ),
          );
        }
      case CaseStatus.valid:
        valid++;
        statistics.add(outcome.case_);
        _noteBest(outcome.case_, best);
    }
  }

  final uncovered = statistics.coverFailure();
  if (uncovered != null) {
    _health(
      resolved: resolved,
      declarer: property.declarer,
      description: property.description,
      cases: valid,
      invalid: invalid,
      statistics: statistics,
      message: uncovered,
    );
  }

  if (best.isNotEmpty && resolved.phases.contains(Phase.target)) {
    await _target(
      property,
      resolved,
      best,
      statistics: statistics,
      valid: valid,
      invalid: invalid,
    );
  }

  var wording = property.wording(resolved, valid);
  if (exhausted != null) {
    wording = '$wording ${budgetWording(
      exhausted.explored,
      exhausted.estimatedTotal ?? exhausted.explored,
    )}';
  }
  if (resolved.reportJson) {
    print(
      sheriffRecord(
        property: property.description,
        kind: recordKind(property.declarer),
        status: 'passed',
        verdict: 'tested',
        wording: wording,
        cases: valid,
        invalid: invalid,
        seed: resolved.seed,
        platform: currentPlatform,
        statistics: statistics.toJson(),
        exhaustive: exhausted?.toJson(),
      ),
    );
  } else if (resolved.verbosity == Verbosity.verbose) {
    print(wording);
    statistics.lines().forEach(print);
  }
}

/// Shrinks the failing case [outcome] and fails with the shrunk case
/// (spec §3.3).
Future<Never> _failFrom(
  _Property property,
  ResolvedSettings resolved,
  _Outcome outcome, {
  required int cases,
  required int invalid,
  required Statistics statistics,
}) async {
  final error = outcome.error ?? StateError('the property failed');
  final stack = outcome.stack ?? StackTrace.empty;
  final shrunk = await _shrink(property, outcome, error, stack, resolved);
  final fresh = await _replayForShrink(shrunk.choices, property.body);
  final reported =
      fresh != null && property.sameFailure(error, outcome.case_, fresh)
          ? fresh
          : null;
  _fail(
    property,
    resolved,
    error: reported?.error ?? shrunk.error,
    stack: stack,
    reported: reported?.case_ ?? shrunk.drawnCase,
    cases: cases,
    invalid: invalid,
    shrinks: shrunk.shrinks,
    statistics: statistics,
  );
}

/// What the exhaust phase found, when no case failed.
final class _Exhausted {
  _Exhausted({
    required this.complete,
    required this.explored,
    required this.valid,
    required this.invalid,
    required this.bounds,
    required this.statistics,
    this.estimatedTotal,
    this.maxSteps,
    this.states,
  });

  /// For a stateful property, the longest action sequence checked.
  final int? maxSteps;

  /// For a stateful property whose states were merged by model, how many
  /// distinct model states were reached. `null` when none were merged.
  final int? states;

  /// Whether every case within the bounds ran before the budget ran out.
  final bool complete;

  /// The cases run, pruned ones included.
  final int explored;

  /// The valid cases, all of which passed.
  final int valid;

  /// The cases an `assume` or a `where` pruned.
  final int invalid;

  /// For each top-level label, the values it covered, in the order the
  /// labels were first drawn.
  final Map<String, String> bounds;

  final Statistics statistics;

  /// When the budget ran out, Knuth's estimate of the number of cases.
  final int? estimatedTotal;

  Map<String, Object?> toJson() => {
        'complete': complete,
        'explored': explored,
        'estimatedTotal': estimatedTotal,
        'bounds': bounds,
        'statesMerged': states != null,
      };
}

/// The exhaust phase (spec §3.6): a depth-first walk of the choice tree,
/// simplest value first, up to [exhaustive]'s budget.
///
/// A failing case is shrunk and reported at once. A case that reaches an
/// unbounded draw fails the unbounded health check.
Future<_Exhausted> _exhaust(
  _Property property,
  Exhaustive exhaustive,
  ResolvedSettings resolved,
) async {
  final statistics = Statistics();
  final bounds = <String, String>{};
  final representative = <String, Set<int>>{};
  var prefix = <Choice<Object>>[];
  var explored = 0;
  var valid = 0;
  var invalid = 0;
  final merged = property.stepsOf != null && exhaustive.mergeStates
      ? MergedStates()
      : null;
  while (true) {
    if (explored >= exhaustive.budget) {
      return _Exhausted(
        complete: false,
        explored: explored,
        valid: valid,
        invalid: invalid,
        bounds: _boundsText(bounds, representative),
        statistics: statistics,
        estimatedTotal: await _estimateCases(
          property,
          resolved,
          explored: explored,
          invalid: invalid,
          statistics: statistics,
        ),
      );
    }
    final outcome = await runZoned(
      () => _runBody(ConcreteTestCase.replay(prefix), property.body),
      zoneValues: {mergedStatesKey: merged},
    );
    explored++;
    final unbounded = outcome.case_.unboundedDraws;
    if (unbounded.isNotEmpty) {
      _health(
        resolved: resolved,
        declarer: property.declarer,
        description: property.description,
        cases: valid,
        invalid: invalid,
        statistics: statistics,
        message: unboundedFailure(unbounded),
      );
    }
    switch (outcome.status) {
      case CaseStatus.interesting:
        await _failFrom(
          property,
          resolved,
          outcome,
          cases: valid + 1,
          invalid: invalid,
          statistics: statistics,
        );
      case CaseStatus.invalid:
      case CaseStatus.overrun:
        invalid++;
      case CaseStatus.valid:
        valid++;
        statistics.add(outcome.case_);
        _noteBounds(outcome.case_, bounds, representative);
    }
    final next = nextPrefix(outcome.case_.choices.toList());
    if (next == null) {
      return _Exhausted(
        complete: true,
        explored: explored,
        valid: valid,
        invalid: invalid,
        bounds: _boundsText(bounds, representative),
        statistics: statistics,
        maxSteps: exhaustive.maxSteps,
        states:
            merged == null || merged.unmergeable ? null : merged.seen.length,
      );
    }
    prefix = next;
  }
}

/// Records the bounds of each top-level draw in [t], and the representative
/// values of each integer draw too wide to enumerate in full.
void _noteBounds(
  ConcreteTestCase t,
  Map<String, String> bounds,
  Map<String, Set<int>> representative,
) {
  final choices = t.choices;
  for (final draw in t.drawn) {
    if (draw.depth != 0) continue;
    bounds.putIfAbsent(draw.label, () => draw.generator.bounds);
    for (var i = draw.span.start; i < draw.span.end; i++) {
      final choice = choices[i];
      if (choice is IntegerChoice &&
          !choice.forced &&
          isRepresentative(choice.lower, choice.upper)) {
        (representative[draw.label] ??= <int>{})
            .addAll(integerAlternatives(choice.lower, choice.upper));
      }
    }
  }
}

Map<String, String> _boundsText(
  Map<String, String> bounds,
  Map<String, Set<int>> representative,
) =>
    {
      for (final MapEntry(:key, :value) in bounds.entries)
        key: representative[key] == null
            ? value
            : '$value at its representative values '
                '{${(representative[key]!.toList()..sort()).join(', ')}}',
    };

/// Knuth's estimate of the number of cases in the choice tree, from 100
/// random probes (spec §3.6). A probe that fails is reported as a failure.
Future<int> _estimateCases(
  _Property property,
  ResolvedSettings resolved, {
  required int explored,
  required int invalid,
  required Statistics statistics,
}) async {
  const probes = 100;
  final prng = Prng.forProperty(resolved.seed ^ 0x5eed, property.description);
  var total = 0.0;
  for (var i = 0; i < probes; i++) {
    final outcome = await _runBody(ConcreteTestCase.probe(prng), property.body);
    if (outcome.status == CaseStatus.interesting) {
      await _failFrom(
        property,
        resolved,
        outcome,
        cases: explored - invalid + 1,
        invalid: invalid,
        statistics: statistics,
      );
    }
    total += outcome.case_.probeSize;
  }
  final estimate = (total / probes).round();
  return estimate < explored ? explored : estimate;
}

/// Prints the exhaustive verdict when asked to (spec §4.3).
void _passExhaustive(
  _Property property,
  ResolvedSettings resolved,
  _Exhausted exhausted,
) {
  final wording = property.stepsOf == null
      ? exhaustiveWording(exhausted.valid, exhausted.bounds)
      : statefulExhaustiveWording(
          exhausted.maxSteps ?? resolved.maxSteps,
          sequences: exhausted.valid,
          states: exhausted.states,
        );
  if (resolved.reportJson) {
    print(
      sheriffRecord(
        property: property.description,
        kind: recordKind(property.declarer),
        status: 'passed',
        verdict: 'exhaustive',
        wording: wording,
        cases: exhausted.valid,
        invalid: exhausted.invalid,
        seed: resolved.seed,
        platform: currentPlatform,
        statistics: exhausted.statistics.toJson(),
        exhaustive: exhausted.toJson(),
      ),
    );
  } else if (resolved.verbosity == Verbosity.verbose) {
    print(wording);
    exhausted.statistics.lines().forEach(print);
  }
}

/// The explicit phase (spec §2.3): runs each example, and fails at once,
/// unshrunk, on the first that fails.
Future<void> _explicit(_Property property, ResolvedSettings resolved) async {
  final examples = property.examples;
  for (var i = 0; i < examples.length; i++) {
    final outcome = await _runBody(
      ConcreteTestCase.example(examples[i]),
      property.body,
    );
    if (outcome.status != CaseStatus.interesting) continue;
    final error = outcome.error ?? StateError('the property failed');
    final reported = outcome.case_;
    final draws = [
      for (final draw in reported.drawn)
        (label: draw.label, value: '${draw.value}', depth: draw.depth),
    ];
    if (resolved.reportJson) {
      print(
        sheriffRecord(
          property: property.description,
          kind: recordKind(property.declarer),
          status: 'failed',
          cases: i,
          invalid: 0,
          seed: resolved.seed,
          platform: currentPlatform,
          failure: failureRecord(
            error: error,
            draws: draws,
            cases: i + 1,
            shrinks: 0,
            reproduce: null,
            notes: reported.notes.toList(),
          ),
        ),
      );
    }
    Error.throwWithStackTrace(
      PropertyFailure(
        formatExplicitFailure(
          error: error,
          index: i,
          count: examples.length,
          draws: draws,
          notes: reported.notes.toList(),
        ),
      ),
      outcome.stack ?? StackTrace.empty,
    );
  }
}

/// The reuse phase (spec §3.7): replays the failures the database saved for
/// this property. One that still fails is shrunk and reported; one that
/// passes, or no longer decodes, is removed.
Future<void> _reuse(_Property property, ResolvedSettings resolved) async {
  final key = property.databaseKey;
  final dir = resolved.databaseDir;
  for (final saved in loadFailures(key, dir)) {
    final List<Choice<Object>> choices;
    try {
      choices = decodeReproduce(saved);
    } on Object {
      removeFailure(key, dir, saved);
      continue;
    }
    final _Outcome outcome;
    try {
      outcome = await _runBody(ConcreteTestCase.replay(choices), property.body);
    } on MisuseError {
      removeFailure(key, dir, saved);
      continue;
    }
    if (outcome.status == CaseStatus.interesting) {
      await _failFrom(
        property,
        resolved,
        outcome,
        cases: 1,
        invalid: 0,
        statistics: Statistics(),
      );
    }
    removeFailure(key, dir, saved);
  }
}

/// Keeps, for each `target` label in [t], the case with the highest score.
void _noteBest(
  ConcreteTestCase t,
  Map<String, ({double score, List<Choice<Object>> choices})> best,
) {
  for (final MapEntry(key: label, value: score) in t.targets.entries) {
    final previous = best[label];
    if (previous == null || score > previous.score) {
      best[label] = (score: score, choices: t.choices.toList());
    }
  }
}

/// The target phase (spec §3.3): hill-climbs from each label's best case,
/// one mutated choice at a time.
Future<void> _target(
  _Property property,
  ResolvedSettings resolved,
  Map<String, ({double score, List<Choice<Object>> choices})> best, {
  required Statistics statistics,
  required int valid,
  required int invalid,
}) async {
  final prng = Prng.forProperty(resolved.seed ^ 0x7a76e7, property.description);
  final budget = resolved.runs ~/ 2 < 10 ? 10 : resolved.runs ~/ 2;
  final labels = best.keys.toList();
  final stale = {for (final label in labels) label: 0};
  var used = 0;
  var turn = 0;
  while (used < budget) {
    final active = [
      for (final label in labels)
        if (stale[label]! < 20) label,
    ];
    if (active.isEmpty) break;
    final label = active[turn++ % active.length];
    final mutant = mutateChoices(best[label]!.choices, prng);
    if (mutant == null) {
      stale[label] = stale[label]! + 1;
      continue;
    }
    final outcome = await _replayForShrink(mutant, property.body);
    used++;
    if (outcome == null) {
      stale[label] = stale[label]! + 1;
      continue;
    }
    if (outcome.status == CaseStatus.interesting) {
      await _failFrom(
        property,
        resolved,
        outcome,
        cases: valid + used,
        invalid: invalid,
        statistics: statistics,
      );
    }
    var gained = false;
    if (outcome.status == CaseStatus.valid) {
      for (final MapEntry(key: l, value: score)
          in outcome.case_.targets.entries) {
        final previous = best[l];
        if (previous == null || score > previous.score) {
          best[l] = (score: score, choices: outcome.case_.choices.toList());
          statistics.noteTarget(l, score);
          stale[l] = 0;
          if (l == label) gained = true;
        }
      }
    }
    if (!gained) stale[label] = stale[label]! + 1;
  }
}

Future<void> _reproduce(
  _Property property,
  String reproduce,
  ResolvedSettings resolved,
) async {
  final choices = decodeReproduce(reproduce);
  final outcome = await _runBody(
    ConcreteTestCase.replay(choices),
    property.body,
  );
  if (outcome.status != CaseStatus.interesting) {
    if (resolved.reportJson) {
      final passed = outcome.status == CaseStatus.valid;
      print(
        sheriffRecord(
          property: property.description,
          kind: recordKind(property.declarer),
          status: 'passed',
          verdict: 'tested',
          wording: passed ? property.wording(resolved, 1) : null,
          cases: passed ? 1 : 0,
          invalid: passed ? 0 : 1,
          seed: resolved.seed,
          platform: currentPlatform,
        ),
      );
    }
    return;
  }
  _fail(
    property,
    resolved,
    error: outcome.error ?? StateError('the property failed'),
    stack: outcome.stack ?? StackTrace.empty,
    reported: outcome.case_,
    cases: 1,
    invalid: 0,
    shrinks: 0,
  );
}

class _Outcome {
  _Outcome(this.case_, this.error, this.stack);

  final ConcreteTestCase case_;
  final Object? error;
  final StackTrace? stack;

  CaseStatus get status => case_.status;
}

Future<_Outcome> _runBody(
  ConcreteTestCase t,
  FutureOr<void> Function(TestCase t) body,
) async {
  Object? error;
  StackTrace? stack;
  try {
    await runZoned(() => body(t), zoneValues: {currentCase: t});
  } on StopCase {
    // status is already invalid or overrun.
  } on MisuseError {
    rethrow;
  } catch (e, st) {
    error = e;
    stack = st;
    t.markInteresting();
  } finally {
    t.finish();
  }
  return _Outcome(t, error, stack);
}

/// Replays [choices] for the shrinker, or returns `null` when the replay
/// hits a misuse.
///
/// A shrink candidate can reach a state the generated case never did, such
/// as one where no stateful action is enabled. That candidate is rejected,
/// and the failure the user's own case found is the one reported. A misuse
/// during generation, or while replaying a reproduce string, still fails
/// the test.
Future<_Outcome?> _replayForShrink(
  List<Choice<Object>> choices,
  FutureOr<void> Function(TestCase t) body,
) async {
  try {
    return await _runBody(ConcreteTestCase.replay(choices), body);
  } on MisuseError {
    return null;
  }
}

Future<ShrunkCase> _shrink(
  _Property property,
  _Outcome outcome,
  Object error,
  StackTrace stack,
  ResolvedSettings resolved,
) {
  if (!resolved.phases.contains(Phase.shrink) || resolved.maxShrinks <= 0) {
    return Future.value(
      ShrunkCase(
        choices: outcome.case_.choices.toList(),
        shrinks: 0,
        error: error,
        stack: stack,
        drawnCase: outcome.case_,
      ),
    );
  }
  return shrinkCase(
    initial: outcome.case_,
    error: error,
    stack: stack,
    maxShrinks: resolved.maxShrinks,
    replay: (candidate) async {
      final replayed = await _replayForShrink(candidate, property.body);
      if (replayed == null ||
          !property.sameFailure(error, outcome.case_, replayed)) {
        return null;
      }
      return ShrinkReplay(
        replayed.case_,
        replayed.error!,
        replayed.stack ?? stack,
      );
    },
  );
}

/// Reports the failing case [reported] (spec §4.1, §4.2): prints its
/// `SHERIFF/1` line in JSON mode, then throws a [PropertyFailure] with
/// [stack].
///
/// [cases] counts the cases up to and including the failing one.
Never _fail(
  _Property property,
  ResolvedSettings resolved, {
  required Object error,
  required StackTrace stack,
  required ConcreteTestCase reported,
  required int cases,
  required int invalid,
  required int shrinks,
  Statistics? statistics,
}) {
  final steps = property.stepsOf?.call(reported);
  final draws = steps != null
      ? const <({String label, String value, int depth})>[]
      : [
          for (final draw in reported.drawn)
            (label: draw.label, value: '${draw.value}', depth: draw.depth),
        ];
  final reproduce = encodeReproduce(reported.choices.toList());
  if (resolved.database) {
    saveFailure(property.databaseKey, resolved.databaseDir, reproduce);
  }
  if (resolved.reportJson) {
    print(
      sheriffRecord(
        property: property.description,
        kind: recordKind(property.declarer),
        status: 'failed',
        cases: cases - 1,
        invalid: invalid,
        seed: resolved.seed,
        platform: currentPlatform,
        statistics: statistics?.toJson(),
        failure: failureRecord(
          error: error,
          draws: draws,
          cases: cases,
          shrinks: shrinks,
          reproduce: reproduce,
          steps: steps?.steps.map((step) => step.text(cut: false)).toList(),
          stepFailure: steps?.failure,
          notes: reported.notes.toList(),
        ),
      ),
    );
  }
  final message = formatFailure(
    error: error,
    cases: cases,
    shrinks: shrinks,
    draws: draws,
    reproduce: reproduce,
    declarer: property.declarer,
    description: property.description,
    steps: steps?.steps.map((step) => step.text()).toList(),
    stepFailure: steps?.failure,
    notes: reported.notes.toList(),
  );
  Error.throwWithStackTrace(PropertyFailure(message), stack);
}

Never _health({
  required ResolvedSettings resolved,
  required String declarer,
  required String description,
  required int cases,
  required int invalid,
  required String message,
  required Statistics statistics,
}) {
  if (resolved.reportJson) {
    print(
      sheriffRecord(
        property: description,
        kind: recordKind(declarer),
        status: 'healthCheck',
        cases: cases,
        invalid: invalid,
        seed: resolved.seed,
        platform: currentPlatform,
        statistics: statistics.toJson(),
        healthCheck: healthRecord(message),
      ),
    );
  }
  throw HealthCheckFailure(message);
}

class _SpanSize {
  int length = -1;
  String? label;
}

void _rememberLargest(ConcreteTestCase t, _SpanSize best) {
  for (final span in t.spans) {
    // A stateful step isn't a draw the user can bound.
    if (span.label == stepSpanLabel) continue;
    if (!span.isClosed || span.length <= best.length) continue;
    best.length = span.length;
    best.label = span.label;
  }
}
