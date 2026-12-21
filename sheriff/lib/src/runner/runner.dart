import 'dart:async';

import '../api/failures.dart';
import '../api/settings.dart';
import '../core/case.dart';
import '../core/choice.dart';
import '../core/random_values.dart';
import '../core/test_case.dart';
import '../gen/misuse.dart';
import '../platform/env.dart' if (dart.library.io) '../platform/env_io.dart';
import '../platform/overrides.dart';
import '../random/prng.dart';
import '../report/format.dart';
import '../report/record.dart';
import '../report/reproduce.dart';
import 'health.dart';
import 'shrink.dart';
import 'statistics.dart';

/// Set on the zone while a property body runs, so a nested property fails
/// at once (spec §10.1).
const insideProperty = #sheriff.insideProperty;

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
  });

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
/// The exhaust phase is A12. [overrides] defaults to the process environment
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
      ),
      settings: settings,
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
    required this.body,
    required this.stepsOf,
  });

  final String description;
  final String declarer;
  final FutureOr<void> Function(TestCase t) body;
  final StepsOf? stepsOf;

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
  required String? reproduce,
  required SheriffOverrides overrides,
}) async {
  final resolved = resolveSettings(settings, overrides);
  // Ticket A12 adds the exhaust phase here, before generate.

  if (reproduce != null && reproduce.isNotEmpty) {
    await _reproduce(property, reproduce, resolved);
    return;
  }

  if (!resolved.phases.contains(Phase.generate)) return;

  final prng = Prng.forProperty(resolved.seed, property.description);
  var valid = 0;
  var invalid = 0;
  var overruns = 0;
  final largest = _SpanSize();
  final rejections = RejectionCounts();
  final statistics = Statistics();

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
          cases: valid + 1,
          invalid: invalid,
          shrinks: shrunk.shrinks,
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

  final wording = property.wording(resolved, valid);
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
      ),
    );
  } else if (resolved.verbosity == Verbosity.verbose) {
    print(wording);
    statistics.lines().forEach(print);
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
    await body(t);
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
