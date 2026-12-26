import 'dart:async';

import 'package:meta/meta.dart';
import 'package:test_api/scaffolding.dart' show Timeout, test;

import '../api/property.dart';
import '../api/settings.dart';
import '../core/case.dart';
import '../core/rejection.dart';
import '../gen/misuse.dart';
import '../gen/weights.dart';
import '../platform/overrides.dart';
import '../random/prng.dart';
import '../report/format.dart';
import '../runner/runner.dart';
import 'action.dart';
import 'behaviour.dart';
import 'pool.dart';

/// Declares a stateful property: a test that runs random sequences of
/// actions on the system under test and on a model of it, and checks that
/// the two agree.
///
/// Each case creates a fresh system under test through the behaviour's
/// harness and a fresh model, checks every invariant in
/// [Behaviour.properties], then repeats up to [Settings.maxSteps] times:
/// pick an enabled action, draw its arguments, run it on the system under
/// test, update the model, check the action's postcondition, then check
/// every invariant. The system under test is disposed of when the case
/// ends, whether it passed or failed.
///
/// A failing case is shrunk to a shorter sequence with simpler arguments,
/// and the failure report lists its steps and how the last one failed:
///
/// ```text
/// Falsified after 12 cases, shrunk 40 times.
///   1. push(x: 0)
///   2. pop()
///   invariant 'sizes match' failed after step 2
/// ```
///
/// ```dart
/// void main() {
///   stateful('stack matches its model', StackBehaviour());
/// }
/// ```
///
/// A passing stateful property prints nothing. The other named arguments
/// are as for [property].
///
/// A complete example, with a model, preconditions, a [Pool] and an
/// [Invariant], from `example/stateful_model.dart`:
///
/// {@example /example/stateful_model.dart}
@isTest
void stateful<M, S>(
  String description,
  Behaviour<M, S> behaviour, {
  Settings? settings,
  Exhaustive? exhaustive,
  String? reproduce,
  String? testOn,
  Timeout? timeout,
  Object? skip,
  Object? tags,
  Map<String, dynamic>? onPlatform,
}) {
  guardNotNested();
  test(
    description,
    () => runStateful(
      description: description,
      behaviour: behaviour,
      settings: settings,
      exhaustive: exhaustive,
      reproduce: reproduce,
    ),
    testOn: testOn,
    timeout: timeout,
    skip: skip,
    tags: tags,
    onPlatform: onPlatform,
  );
}

/// Runs one stateful property through [runProperty], so it gets the same
/// seeds, phases, reproduce strings, records and shrinking as [property].
///
/// [overrides] is as for [runProperty].
Future<void> runStateful<M, S>({
  required String description,
  required Behaviour<M, S> behaviour,
  Settings? settings,
  Exhaustive? exhaustive,
  String? reproduce,
  SheriffOverrides? overrides,
}) async {
  // Under exhaustive:, every case runs up to its maxSteps, so the random
  // cases after a budget that ran out stay within the same bound.
  final maxSteps =
      exhaustive?.maxSteps ?? (settings ?? const Settings()).maxSteps;
  if (maxSteps < 1) {
    misuse(
      'Settings(maxSteps: $maxSteps): maxSteps is the most steps a stateful '
          'case runs, and it has to be at least 1.',
      'Settings(maxSteps: 50)',
    );
  }
  await runProperty(
    description: description,
    declarer: 'stateful',
    body: (t) => _runCase(ConcreteTestCase.of(t), behaviour, maxSteps),
    settings: settings,
    exhaustive: exhaustive,
    reproduce: reproduce,
    overrides: overrides,
    stepsOf: (t) => _records[t]?.report(),
  );
}

/// The chance of drawing "another step?" as `false` in the generate phase.
///
/// It's small, so a random case nearly always runs [Settings.maxSteps]
/// steps: long sequences reach more states. `false` is still the simplest
/// value, so the shrinker can end a sequence early.
const double _stopChance = 1 / 65536;

/// The weight of an action in one generated case is `1 / 2^k`, with `k`
/// drawn uniformly from `0` to this (spec §2.5).
const int _maxWeightShift = 8;

final Expando<_CaseRecord> _records = Expando('stateful case');

Future<void> _runCase(
  ConcreteTestCase t,
  Behaviour<Object?, Object?> behaviour,
  int maxSteps,
) {
  final record = _CaseRecord();
  _records[t] = record;
  return runZoned(
    () => _steps(t, behaviour, maxSteps, record),
    zoneValues: {poolScopeKey: record.scope},
  );
}

Future<void> _steps(
  ConcreteTestCase t,
  Behaviour<Object?, Object?> behaviour,
  int maxSteps,
  _CaseRecord record,
) async {
  final actions = [
    // Every Action is an ActionImpl. The upcast to Object? type arguments
    // always succeeds, and each call still checks its arguments' types.
    for (final action in behaviour.actions)
      action as ActionImpl<Object?, Object?, Object?>,
  ];
  if (actions.isEmpty) {
    misuse(
      'The behaviour ${behaviour.runtimeType} has no actions, so there is '
          'nothing to run. Give it at least one:',
      'List<Action<M, S>> get actions => [\n'
          "      action('pop', run: (sut, _) => sut.pop()),\n"
          '    ];',
    );
  }
  List<ActionImpl<Object?, Object?, Object?>> impls(
    List<Action<Object?, Object?>> list,
  ) =>
      [
        for (final action in list)
          action as ActionImpl<Object?, Object?, Object?>,
      ];
  final initialActions = impls(behaviour.initialActions);
  final finalActions = impls(behaviour.finalActions);
  final invariants = behaviour.properties;
  for (final pool in behaviour.pools) {
    resetPool(pool, record.scope);
  }
  final harness = behaviour.harness;

  record.at(_Phase.create);
  final sut = await harness.create();
  var failed = true;
  try {
    record.at(_Phase.initial);
    final model = behaviour.initial();
    await _checkInvariants(model, sut, invariants, record);
    var done = 0;

    // Under a stateful exhaust phase with mergeStates, stops a case that
    // reaches a model state another path already reached in as few steps
    // or fewer (spec §3.6). Its subtree is explored from there.
    final merged = Zone.current[mergedStatesKey];
    void merge() {
      if (merged is! MergedStates) return;
      final key = '$model';
      if (key.startsWith("Instance of '")) {
        merged.unmergeable = true;
        return;
      }
      final path = [
        for (final c in t.choices) '${c.kind.index}:${c.value}',
      ].join(',');
      final seen = merged.seen[key];
      if (seen == null || seen.depth > done) {
        merged.seen[key] = (depth: done, path: path);
      } else if (seen.path != path) {
        t.reject(const Rejection(
          'a merged state',
          'The exhaust phase reached this model state before, in as few '
              'steps.',
        ));
      }
    }

    merge();

    // Draws an action's arguments, runs it, updates the model and checks the
    // postcondition and the invariants: one step.
    Future<void> perform(ActionImpl<Object?, Object?, Object?> action) async {
      record
        ..at(_Phase.args, action.name)
        ..scope.action = action.name;
      final firstDraw = t.drawn.length;
      final Object? args;
      try {
        args = action.drawArgs(t);
      } finally {
        record.scope.action = null;
        record.steps.add(_stepView(action.name, t, firstDraw));
      }

      record.at(_Phase.run, action.name);
      final result = await action.runOn(sut, args);
      record.at(_Phase.update, action.name);
      await action.updateModel(model, args);
      record.at(_Phase.postcondition, action.name);
      await action.checkPostcondition(model, args, result);
      await _checkInvariants(model, sut, invariants, record);
      merge();
    }

    // The fixed steps of initialActions and finalActions, each skipped when
    // its precondition is false.
    Future<void> performFixed(
      List<ActionImpl<Object?, Object?, Object?>> fixed,
    ) async {
      for (final action in fixed) {
        record
          ..step = done + 1
          ..at(_Phase.precondition, action.name);
        if (!action.enabled(model)) continue;
        t.startSpan(stepSpanLabel);
        try {
          done++;
          await perform(action);
        } finally {
          if (!t.isFinished) t.stopSpan();
        }
      }
    }

    await performFixed(initialActions);
    List<double>? weights;
    List<bool>? swarmOff;
    for (var step = 1; step <= maxSteps; step++) {
      record.step = done + 1;
      t.startSpan(stepSpanLabel);
      try {
        final enabled = <int>[];
        for (var i = 0; i < actions.length; i++) {
          record.at(_Phase.precondition, actions[i].name);
          if (actions[i].enabled(model)) enabled.add(i);
        }
        if (enabled.isEmpty) _noneEnabled(model, step, actions);

        record.at(_Phase.between);
        if (!t.drawBoolean(p: 1 - _stopChance)) break;

        final pick = t.drawInteger(
          min: 0,
          max: enabled.length - 1,
          choose: (Prng prng) {
            final all = weights ??= [
              for (var i = 0; i < actions.length; i++)
                1 / (1 << uniformBelow(prng, _maxWeightShift + 1)),
            ];
            // Swarm testing (A15): each case turns about half the actions
            // off. Like the weights, it only steers random cases: the
            // chosen index is what's recorded, so replay and shrinking
            // ignore it. When every enabled action is off, all come back.
            final off = swarmOff ??= [
              for (var i = 0; i < actions.length; i++)
                uniformBelow(prng, 2) == 0,
            ];
            final on = [
              for (var k = 0; k < enabled.length; k++)
                if (!off[enabled[k]]) k,
            ];
            if (on.isEmpty) {
              return weightedIndex(prng, [for (final i in enabled) all[i]]);
            }
            return on[weightedIndex(
              prng,
              [for (final k in on) all[enabled[k]]],
            )];
          },
        );
        done++;
        await perform(actions[enabled[pick]]);
      } finally {
        if (!t.isFinished) t.stopSpan();
      }
    }
    await performFixed(finalActions);
    failed = false;
  } finally {
    if (harnessDisposes(harness)) {
      if (failed) {
        // The case already failed, or stopped. That error is the one to
        // report, so an error from dispose is dropped.
        try {
          await disposeWith(harness, sut);
        } catch (_) {}
      } else {
        record.at(_Phase.dispose);
        await disposeWith(harness, sut);
      }
    }
  }
}

Future<void> _checkInvariants(
  Object? model,
  Object? sut,
  List<Invariant<Object?, Object?>> invariants,
  _CaseRecord record,
) async {
  for (final invariant in invariants) {
    record.at(_Phase.invariant, invariant.name);
    await checkInvariant(invariant, model, sut);
  }
}

Never _noneEnabled(
  Object? model,
  int step,
  List<ActionImpl<Object?, Object?, Object?>> actions,
) {
  final names = actions.map((a) => "'${a.name}'").join(', ');
  misuse(
    'No action is enabled at step $step: the precondition of every action '
        '($names) is false for the model ${_cut('$model')}. A precondition '
        'is too strict, or the behaviour is missing an action that is '
        'always enabled, such as one with no precondition:',
    "action('check', run: (sut, _) => null)",
  );
}

/// The step that drew its arguments with the draws from [firstDraw] on.
StepView _stepView(String name, ConcreteTestCase t, int firstDraw) {
  final drawn = t.drawn;
  return StepView(name, [
    for (var i = firstDraw; i < drawn.length; i++)
      if (drawn[i].depth == 0)
        (
          label: drawn[i].labelled ? drawn[i].label : null,
          value: '${drawn[i].value}',
        ),
  ]);
}

String _cut(String text) =>
    text.length <= 200 ? text : '${text.substring(0, 200)}…';

/// Where in a case the code that's running belongs, so a failure can say
/// how it failed.
enum _Phase {
  create,
  initial,
  precondition,
  between,
  args,
  run,
  update,
  postcondition,
  invariant,
  dispose,
}

/// What one stateful case did: its steps, and where it was when it last
/// called user code.
final class _CaseRecord {
  final PoolScope scope = PoolScope();
  final List<StepView> steps = [];

  /// The step running, from 1, or 0 before the first step.
  int step = 0;

  _Phase _phase = _Phase.create;
  String? _name;

  void at(_Phase phase, [String? name]) {
    _phase = phase;
    _name = name;
  }

  CaseSteps report() => CaseSteps(
        steps: List.unmodifiable(steps),
        failure: _failureText(),
        failureKey: '${_phase.name}:${_name ?? ''}',
      );

  String _failureText() {
    final at = step == 0 ? '' : ' at step $step';
    final name = _name ?? '';
    return switch (_phase) {
      _Phase.create => 'harness create threw',
      _Phase.initial => 'initial() threw',
      _Phase.precondition => 'precondition of $name threw$at',
      _Phase.between => 'step $step failed',
      _Phase.args => 'args of $name threw$at',
      _Phase.run => '$name threw$at',
      _Phase.update => 'update of $name threw$at',
      _Phase.postcondition => 'postcondition of $name failed$at',
      _Phase.invariant => step == 0
          ? "invariant '$name' failed before any step"
          : "invariant '$name' failed after step $step",
      _Phase.dispose => 'harness dispose threw',
    };
  }
}
