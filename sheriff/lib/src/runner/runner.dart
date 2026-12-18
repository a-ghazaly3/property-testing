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

  /// The most actions in one stateful case.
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
/// [MisuseError] when the run count is below 1.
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
Future<void> runProperty({
  required String description,
  required String declarer,
  required FutureOr<void> Function(TestCase t) body,
  Settings? settings,
  Exhaustive? exhaustive,
  String? reproduce,
  SheriffOverrides? overrides,
}) {
  return runZoned(
    () => _run(
      description: description,
      declarer: declarer,
      body: body,
      settings: settings,
      exhaustive: exhaustive,
      reproduce: reproduce,
      overrides: overrides ?? readEnvironment(),
    ),
    zoneValues: {insideProperty: true},
  );
}

Future<void> _run({
  required String description,
  required String declarer,
  required FutureOr<void> Function(TestCase t) body,
  required Settings? settings,
  required Exhaustive? exhaustive,
  required String? reproduce,
  required SheriffOverrides overrides,
}) async {
  final resolved = resolveSettings(settings, overrides);
  if (exhaustive != null && resolved.phases.contains(Phase.exhaust)) {
    // Ticket A12 walks the generators' bounds here. Until then the generate
    // phase still runs, and a passing property keeps the tested verdict.
  }

  if (reproduce != null && reproduce.isNotEmpty) {
    await _reproduce(
      reproduce: reproduce,
      body: body,
      declarer: declarer,
      description: description,
      resolved: resolved,
    );
    return;
  }

  if (!resolved.phases.contains(Phase.generate)) return;

  final prng = Prng.forProperty(resolved.seed, description);
  var valid = 0;
  var invalid = 0;
  var overruns = 0;
  final largest = _SpanSize();

  while (valid < resolved.runs) {
    final outcome = await _runBody(
      ConcreteTestCase.generate(
        prng,
        edgeBias: edgeBiasFor(valid, resolved.runs),
        collectionMean: collectionMeanFor(valid, resolved.runs),
      ),
      body,
    );
    switch (outcome.status) {
      case CaseStatus.interesting:
        final error = outcome.error ?? StateError('the property failed');
        final stack = outcome.stack ?? StackTrace.empty;
        final shrunk = await _shrink(
          outcome,
          error,
          stack,
          resolved,
          body,
        );
        final fresh = await _runBody(
          ConcreteTestCase.replay(shrunk.choices),
          body,
        );
        final reported = fresh.status == CaseStatus.interesting &&
                fresh.error?.runtimeType == error.runtimeType
            ? fresh
            : null;
        final reportedCase = reported?.case_ ?? shrunk.drawnCase;
        final draws = [
          for (final draw in reportedCase.drawn)
            (label: draw.label, value: '${draw.value}', depth: draw.depth),
        ];
        final recorded = reportedCase.choices.toList();
        final reportedError = reported?.error ?? shrunk.error;
        _throwFailure(
          error: reportedError,
          stack: stack,
          cases: valid + 1,
          shrinks: shrunk.shrinks,
          draws: draws,
          choices: recorded,
          declarer: declarer,
          description: description,
          jsonLine: _failureLine(
            resolved: resolved,
            declarer: declarer,
            description: description,
            error: reportedError,
            cases: valid + 1,
            invalid: invalid,
            shrinks: shrunk.shrinks,
            draws: draws,
            choices: recorded,
          ),
        );
      case CaseStatus.invalid:
        invalid++;
        if (tooManyRejections(valid: valid, invalid: invalid)) {
          _health(
            resolved: resolved,
            declarer: declarer,
            description: description,
            cases: valid,
            invalid: invalid,
            message: filterFailure(valid: valid, invalid: invalid),
          );
        }
      case CaseStatus.overrun:
        overruns++;
        _rememberLargest(outcome.case_, largest);
        final total = valid + invalid + overruns;
        if (tooManyOverruns(total: total, overruns: overruns)) {
          _health(
            resolved: resolved,
            declarer: declarer,
            description: description,
            cases: valid,
            invalid: invalid,
            message: overrunFailure(
              overruns: overruns,
              total: total,
              label: largest.label,
            ),
          );
        }
      case CaseStatus.valid:
        valid++;
    }
  }

  final wording = testedWording(valid, resolved.seed);
  if (resolved.reportJson) {
    print(
      sheriffRecord(
        property: description,
        kind: recordKind(declarer),
        status: 'passed',
        verdict: 'tested',
        wording: wording,
        cases: valid,
        invalid: invalid,
        seed: resolved.seed,
        platform: currentPlatform,
      ),
    );
  } else if (resolved.verbosity == Verbosity.verbose) {
    print(wording);
  }
}

Future<void> _reproduce({
  required String reproduce,
  required FutureOr<void> Function(TestCase t) body,
  required String declarer,
  required String description,
  required ResolvedSettings resolved,
}) async {
  final choices = decodeReproduce(reproduce);
  final outcome = await _runBody(ConcreteTestCase.replay(choices), body);
  if (outcome.status != CaseStatus.interesting) {
    if (resolved.reportJson) {
      final passed = outcome.status == CaseStatus.valid;
      print(
        sheriffRecord(
          property: description,
          kind: recordKind(declarer),
          status: 'passed',
          verdict: 'tested',
          wording: passed ? testedWording(1, resolved.seed) : null,
          cases: passed ? 1 : 0,
          invalid: passed ? 0 : 1,
          seed: resolved.seed,
          platform: currentPlatform,
        ),
      );
    }
    return;
  }
  final draws = [
    for (final draw in outcome.case_.drawn)
      (label: draw.label, value: '${draw.value}', depth: draw.depth),
  ];
  final recorded = outcome.case_.choices.toList();
  _throwFailure(
    error: outcome.error ?? StateError('the property failed'),
    stack: outcome.stack ?? StackTrace.empty,
    cases: 1,
    shrinks: 0,
    draws: draws,
    choices: recorded,
    declarer: declarer,
    description: description,
    jsonLine: _failureLine(
      resolved: resolved,
      declarer: declarer,
      description: description,
      error: outcome.error ?? StateError('the property failed'),
      cases: 1,
      invalid: 0,
      shrinks: 0,
      draws: draws,
      choices: recorded,
    ),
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

Future<ShrunkCase> _shrink(
  _Outcome outcome,
  Object error,
  StackTrace stack,
  ResolvedSettings resolved,
  FutureOr<void> Function(TestCase t) body,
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
      final replayed = await _runBody(ConcreteTestCase.replay(candidate), body);
      final next = replayed.error;
      if (replayed.status != CaseStatus.interesting ||
          next == null ||
          next.runtimeType != error.runtimeType) {
        return null;
      }
      return ShrinkReplay(replayed.case_, next, replayed.stack ?? stack);
    },
  );
}

String? _failureLine({
  required ResolvedSettings resolved,
  required String declarer,
  required String description,
  required Object error,
  required int cases,
  required int invalid,
  required int shrinks,
  required List<({String label, String value, int depth})> draws,
  required List<Choice<Object>> choices,
}) {
  if (!resolved.reportJson) return null;
  return sheriffRecord(
    property: description,
    kind: recordKind(declarer),
    status: 'failed',
    cases: cases - 1,
    invalid: invalid,
    seed: resolved.seed,
    platform: currentPlatform,
    failure: failureRecord(
      error: error,
      draws: draws,
      cases: cases,
      shrinks: shrinks,
      reproduce: encodeReproduce(choices),
    ),
  );
}

Never _health({
  required ResolvedSettings resolved,
  required String declarer,
  required String description,
  required int cases,
  required int invalid,
  required String message,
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
        healthCheck: healthRecord(message),
      ),
    );
  }
  throw HealthCheckFailure(message);
}

Never _throwFailure({
  required Object error,
  required StackTrace stack,
  required int cases,
  required int shrinks,
  required List<({String label, String value, int depth})> draws,
  required List<Choice<Object>> choices,
  required String declarer,
  required String description,
  String? jsonLine,
}) {
  if (jsonLine != null) print(jsonLine);
  final message = formatFailure(
    error: error,
    cases: cases,
    shrinks: shrinks,
    draws: draws,
    reproduce: encodeReproduce(choices),
    declarer: declarer,
    description: description,
  );
  Error.throwWithStackTrace(PropertyFailure(message), stack);
}

class _SpanSize {
  int length = -1;
  String? label;
}

void _rememberLargest(ConcreteTestCase t, _SpanSize best) {
  for (final span in t.spans) {
    if (!span.isClosed || span.length <= best.length) continue;
    best.length = span.length;
    best.label = span.label;
  }
}
