/// The concrete test case: it makes and records choices, keeps the span tree,
/// and tracks the case's status (spec §3.2, §3.3, design §3.1).
///
/// The runner makes one [ConcreteTestCase] per case, hands it to the property
/// body as a [TestCase], and reads its [ConcreteTestCase.choices],
/// [ConcreteTestCase.spans] and [ConcreteTestCase.status] afterwards.
/// Generators reach the choice-level methods through [ConcreteTestCase.of].
library;

import 'dart:collection';

import '../api/settings.dart';
import '../gen/generator.dart';
import '../gen/misuse.dart';
import '../random/prng.dart';
import 'choice.dart';
import 'exhaust_values.dart';
import 'random_values.dart';
import 'rejection.dart';
import 'test_case.dart';

/// The most choices one case may make (spec §3.3). Making one more stops the
/// case as an [CaseStatus.overrun].
const int maxChoices = 8192;

/// How a case ended, from least to most useful to the runner.
enum CaseStatus {
  /// The case made more than [maxChoices] choices and was stopped. It counts
  /// as invalid.
  overrun,

  /// The case was rejected, by [TestCase.assume] or a `where` that gave up.
  /// It doesn't count toward [Settings.runs].
  invalid,

  /// The body ran without failing. Also the status of a case still running.
  valid,

  /// The body failed: it threw, or a law returned `false`.
  interesting,
}

/// The signal that stops a case early: thrown by a rejection or an overrun.
///
/// The runner catches it and reads the case's [ConcreteTestCase.status]. It
/// is neither an [Exception] nor an [Error], so a body's `on Exception catch`
/// or `on Error catch` doesn't swallow it. A bare `catch` does, but the
/// case's status still says how it ended, and every later choice throws it
/// again.
final class StopCase {
  /// The signal for a case that ended with [status].
  const StopCase(this.status);

  /// [CaseStatus.invalid] or [CaseStatus.overrun].
  final CaseStatus status;

  @override
  String toString() => 'StopCase(${status.name}): sheriff stops a case this '
      'way. Let it propagate out of the property body.';
}

/// A range of a case's choices made inside one draw, or one
/// [ConcreteTestCase.startSpan] and [ConcreteTestCase.stopSpan] pair.
///
/// The spans of a case form a tree (design §3.1). The shrinker walks it to
/// find structure, such as list elements and stateful steps, and deletes,
/// simplifies or reorders whole spans (spec §3.5).
final class Span {
  Span._(this.index, this.label, this.start, this.parent)
      : depth = parent == null ? 0 : parent.depth + 1;

  /// This span's position in [ConcreteTestCase.spans]: the order spans were
  /// started in.
  final int index;

  /// What this span holds: the draw's label, or the label given to
  /// [ConcreteTestCase.startSpan].
  final String label;

  /// The index of the first choice inside this span.
  final int start;

  /// The span this one is nested in, or `null` for a top-level span.
  final Span? parent;

  /// How many spans this one is nested in: 0 for a top-level span.
  final int depth;

  int? _end;
  final List<Span> _children = [];

  /// The index just past the last choice inside this span.
  ///
  /// Throws a [StateError] while the span is still open. Every span is
  /// closed once its case has finished.
  int get end => _end ?? (throw StateError('Span "$label" is still open.'));

  /// Whether this span has been closed, so [end] is known.
  bool get isClosed => _end != null;

  /// How many choices this span holds: `end - start`. May be 0, for a draw
  /// that makes no choices.
  int get length => end - start;

  /// The spans directly inside this one, in the order they were started.
  List<Span> get children => UnmodifiableListView(_children);

  @override
  String toString() => 'Span($label, $start–${_end ?? '…'})';
}

/// A value drawn with [TestCase.draw], kept for the failure report.
///
/// A case keeps every top-level draw, and every nested draw that was given
/// a label. Unlabelled nested draws, such as a list's elements, are only
/// spans.
final class DrawnValue {
  DrawnValue._(
    this.label,
    this.value,
    this.depth,
    this.span,
    this.labelled,
    this.generator,
  );

  /// The generator the value was drawn from. Its `bounds` name the values
  /// it covers, for the exhaustive verdict (spec §4.3).
  final Generator<Object?> generator;

  /// The draw's label, or `draw N` for the Nth top-level draw when it had
  /// none.
  final String label;

  /// Whether the draw was given a label, rather than numbered `draw N`.
  final bool labelled;

  /// The value the generator returned.
  final Object? value;

  /// How many draws this one was nested in: 0 for a draw the property body
  /// made itself.
  final int depth;

  /// The span holding the draw's choices.
  final Span span;

  @override
  String toString() => '$label = $value';
}

/// sheriff's implementation of [TestCase]: one run of a property's body.
///
/// ## Modes
///
/// - **Generate:** [ConcreteTestCase.generate] makes every choice from a
///   [Prng], with edge bias.
/// - **Replay:** [ConcreteTestCase.replay] takes each choice's value from a
///   prefix of recorded choices. A value that no longer fits its draw is
///   clamped into range. A choice of a different kind than the draw asks
///   for gets the draw's simplest value. Past the end of the prefix, every
///   choice takes its simplest value (spec §3.3).
///
/// The unnamed constructor does both: the prefix first, then the PRNG.
///
/// ## Choice-level methods
///
/// Generators get a [TestCase] and call [ConcreteTestCase.of] on it to reach
/// the methods that make choices: [drawInteger], [drawBoolean],
/// [drawFloat], [startSpan], [stopSpan] and [reject]. Each choice is
/// recorded in [choices]. A case that would make more than [maxChoices]
/// stops as an overrun.
///
/// ## Lifecycle
///
/// The runner calls the body, then [markInteresting] if it failed, then
/// [finish]. A body that rejects the case, or overruns, throws [StopCase],
/// which the runner catches. A draw after [finish] throws a [StateError].
final class ConcreteTestCase implements TestCase {
  /// A case that replays [prefix], then makes each further choice from
  /// [prng], or takes its simplest value when [prng] is `null`.
  ///
  /// [edgeBias] is the chance that a random integer or float draw picks an
  /// edge value: [earlyEdgeBias] in the first 10% of a run's cases, and
  /// [lateEdgeBias] after (spec §3.2). [collectionMean] is the target mean
  /// length for lists, sets, maps and strings: 2 for the first 10% of cases,
  /// then growing to 20. [prefix] must not change while the case runs.
  ConcreteTestCase({
    List<Choice<Object>> prefix = const [],
    Prng? prng,
    this.edgeBias = 0,
    this.collectionMean = 2,
    bool probe = false,
    Map<String, Object?>? example,
  })  : _prefix = prefix,
        _prng = prng,
        _probe = probe,
        _example = example {
    if (!(edgeBias >= 0 && edgeBias <= 1)) {
      throw ArgumentError.value(
        edgeBias,
        'edgeBias',
        'must be from 0 to 1, e.g. lateEdgeBias',
      );
    }
    if (!(collectionMean >= 0 && collectionMean.isFinite)) {
      throw ArgumentError.value(
        collectionMean,
        'collectionMean',
        'must be zero or greater and finite, e.g. 2',
      );
    }
  }

  /// A case for the generate phase: every choice comes from [prng], and an
  /// integer or float draw picks an edge value with probability [edgeBias].
  ///
  /// [collectionMean] is the target mean length for collections (spec §3.2).
  ConcreteTestCase.generate(
    Prng prng, {
    required double edgeBias,
    double collectionMean = 2,
  }) : this(prng: prng, edgeBias: edgeBias, collectionMean: collectionMean);

  /// A case that replays [prefix], clamping values that no longer fit, and
  /// takes the simplest value for every choice past its end.
  ConcreteTestCase.replay(List<Choice<Object>> prefix) : this(prefix: prefix);

  /// A case for one probe of Knuth's tree-size estimator (spec §3.6): each
  /// integer and boolean choice picks uniformly from the values the exhaust
  /// phase would try for it, and [probeSize] multiplies their counts.
  ConcreteTestCase.probe(Prng prng) : this(prng: prng, probe: true);

  /// A case for one explicit example (spec §2.3): a draw whose label is in
  /// [values] returns that value, and every other choice takes its simplest
  /// value.
  ConcreteTestCase.example(Map<String, Object?> values) : this(example: values);

  /// The concrete case behind [t], for a generator to make choices through.
  ///
  /// ```dart
  /// int generate(TestCase t) =>
  ///     ConcreteTestCase.of(t).drawInteger(min: min, max: max);
  /// ```
  ///
  /// Throws an [ArgumentError] when [t] isn't one: a generator only draws
  /// through the test case sheriff passed to the property body.
  static ConcreteTestCase of(TestCase t) {
    if (t is ConcreteTestCase) return t;
    throw ArgumentError.value(
      t,
      't',
      'is not a test case sheriff made. Draw through the test case that '
          'sheriff passes to the property body, with '
          "`t.draw(generator, label: 'x')`, and don't implement TestCase.",
    );
  }

  /// The chance that a random integer or float draw picks an edge value.
  final double edgeBias;

  /// The target mean length for lists, sets, maps and strings (spec §3.2).
  ///
  /// Generators read it when they draw the "continue?" boolean. The runner
  /// sets it to 2 for the first 10% of cases and then grows it linearly to
  /// 20. It does not change the choices of a case that has already started.
  final double collectionMean;

  final List<Choice<Object>> _prefix;
  final Prng? _prng;
  final bool _probe;
  final Map<String, Object?>? _example;
  final Map<String, double> _targets = {};

  /// The scores [target] recorded, by label: the highest for each.
  Map<String, double> get targets => UnmodifiableMapView(_targets);

  /// For a [ConcreteTestCase.probe] case, the product of the number of
  /// values each choice could have taken: one estimate of the size of the
  /// choice tree. 1 for every other case.
  double get probeSize => _probeSize;
  double _probeSize = 1;

  final List<Choice<Object>> _choices = [];
  final List<Span> _spans = [];
  final List<Span> _rootSpans = [];
  final List<Span> _openSpans = [];
  final List<DrawnValue> _drawn = [];
  final List<String> _notes = [];
  final List<({String label, Object? value})> _collected = [];
  final Map<String, bool> _classified = {};
  final Map<String, ({double percent, bool hit})> _covered = {};
  final List<({String label, String hint})> _unbounded = [];

  CaseStatus _status = CaseStatus.valid;
  Rejection? _rejection;
  bool _finished = false;
  int _drawDepth = 0;
  int _topLevelDraws = 0;

  /// The choices made so far, in order. Replaying them gives the same case.
  List<Choice<Object>> get choices => UnmodifiableListView(_choices);

  /// Every span, in the order they were started: a pre-order walk of the
  /// span tree.
  List<Span> get spans => UnmodifiableListView(_spans);

  /// The top-level spans, in order. Their [Span.children] give the rest of
  /// the tree.
  List<Span> get rootSpans => UnmodifiableListView(_rootSpans);

  /// The values drawn for the failure report: every top-level draw, and
  /// every labelled nested one, in the order they finished.
  List<DrawnValue> get drawn => UnmodifiableListView(_drawn);

  /// The messages given to [note], in order.
  List<String> get notes => UnmodifiableListView(_notes);

  /// The values given to [collect], with their labels, in order.
  List<({String label, Object? value})> get collected =>
      UnmodifiableListView(_collected);

  /// For each label given to [classify]: whether its condition held at least
  /// once in this case.
  Map<String, bool> get classified => UnmodifiableMapView(_classified);

  /// For each label given to [cover]: the percentage asked for, and whether
  /// the condition held at least once in this case.
  Map<String, ({double percent, bool hit})> get covered =>
      UnmodifiableMapView(_covered);

  /// How the case ended, or [CaseStatus.valid] while it runs.
  CaseStatus get status => _status;

  /// What rejected the case, when its [status] is [CaseStatus.invalid].
  ///
  /// The filter health check counts rejections by [Rejection.source]
  /// (spec §3.4).
  Rejection? get rejection => _rejection;

  /// The label of the innermost open span, or `draw` when none is open.
  ///
  /// Inside [Generator.generate] it's the label of the draw being made.
  String get openLabel => _openSpans.isEmpty ? 'draw' : _openSpans.last.label;

  /// Draws that can't be exhausted, in the order they were made.
  ///
  /// Each entry is the open span's label and a hint naming the bound to
  /// add, such as `give maxLength`. The exhaust phase (spec §3.4, §3.6)
  /// reads this. A generator calls [noteUnboundedDraw] while its span is
  /// open.
  List<({String label, String hint})> get unboundedDraws =>
      UnmodifiableListView(_unbounded);

  /// Whether [finish] has been called.
  bool get isFinished => _finished;

  // ---------------------------------------------------------------------
  // Choice-level methods, for generators.

  /// Draws an integer from [min] to [max], both inclusive, and records it as
  /// an [IntegerChoice].
  ///
  /// A `null` bound means none on that side. The range then runs to the
  /// platform's limit, [minDrawableInt] or [maxDrawableInt], and the choice
  /// is [IntegerChoice.unbounded]: on JS that keeps it within ±(2^53 − 1).
  ///
  /// Throws an [ArgumentError] when [min] is greater than [max]. Generators
  /// check their bounds first, with a message for the user.
  ///
  /// [choose], when given, picks the value in generate mode instead of the
  /// edge-biased draw. Replay and the simplest-value fill ignore it, and the
  /// result is still clamped into range. `sampled` and `oneOf` use it so a
  /// weighted or uniform index is recorded as an integer choice.
  int drawInteger({int? min, int? max, int Function(Prng prng)? choose}) {
    if (min != null && max != null && min > max) {
      throw ArgumentError(
        'drawInteger: min ($min) is greater than max ($max). '
        'Check the bounds before drawing.',
      );
    }
    _beforeChoice();
    final template = IntegerChoice(0, min: min, max: max);
    final previous = _replayed();
    final prng = _prng;
    final int value;
    if (previous != null) {
      value = previous is IntegerChoice
          ? template.clamp(previous.value)
          : template.simplest;
    } else if (prng != null && _probe) {
      final alternatives = integerAlternatives(template.lower, template.upper);
      _probeSize *= alternatives.length;
      value = alternatives[prng.nextBelow(alternatives.length)];
    } else if (prng != null) {
      value = choose == null
          ? randomInteger(prng, template, edgeBias)
          : template.clamp(choose(prng));
    } else {
      value = template.simplest;
    }
    _choices.add(template.withValue(value));
    return value;
  }

  /// Draws a boolean that's `true` with probability [p], and records it as a
  /// [BooleanChoice].
  ///
  /// With [forced], the value is [forced] whatever the mode, and the choice
  /// is recorded as forced, so the shrinker leaves it alone. On replay a
  /// forced draw still uses up its place in the prefix, which keeps the
  /// choices after it aligned.
  ///
  /// Throws an [ArgumentError] when [p] isn't from 0 to 1.
  bool drawBoolean({double p = 0.5, bool? forced}) {
    if (!(p >= 0 && p <= 1)) {
      throw ArgumentError.value(p, 'p', 'must be from 0 to 1');
    }
    _beforeChoice();
    final template = BooleanChoice(false, p: p, forced: forced != null);
    final previous = _replayed();
    final prng = _prng;
    final bool value;
    if (forced != null) {
      value = forced;
    } else if (previous != null) {
      value = previous is BooleanChoice
          ? template.clamp(previous.value)
          : template.simplest;
    } else if (prng != null && _probe) {
      final alternatives = [
        for (final v in const [false, true])
          if (template.permits(v)) v,
      ];
      _probeSize *= alternatives.length;
      value = alternatives[prng.nextBelow(alternatives.length)];
    } else if (prng != null) {
      value = randomBoolean(prng, p);
    } else {
      value = template.simplest;
    }
    _choices.add(template.withValue(value));
    return value;
  }

  /// Draws a float from [min] to [max], both inclusive, and records it as a
  /// [FloatChoice].
  ///
  /// A `null` bound means none on that side. NaN is drawn only when
  /// [allowNaN], and an infinity only when [allowInfinity] and on a side
  /// with no finite bound. See [FloatChoice] for how −0.0 compares.
  ///
  /// Throws an [ArgumentError] when a bound is NaN, or when [min] is greater
  /// than [max].
  double drawFloat({
    double? min,
    double? max,
    bool allowNaN = false,
    bool allowInfinity = false,
  }) {
    if ((min?.isNaN ?? false) || (max?.isNaN ?? false)) {
      throw ArgumentError('drawFloat: a bound is NaN (min: $min, max: $max).');
    }
    final template = FloatChoice(
      0.0,
      min: min,
      max: max,
      allowNaN: allowNaN,
      allowInfinity: allowInfinity,
    );
    if (template.lower.compareTo(template.upper) > 0) {
      throw ArgumentError(
        'drawFloat: min ($min) is greater than max ($max), '
        'or the range holds no value allowInfinity: $allowInfinity permits. '
        'Check the bounds before drawing.',
      );
    }
    _beforeChoice();
    final previous = _replayed();
    final prng = _prng;
    final double value;
    if (previous != null) {
      value = previous is FloatChoice
          ? template.clamp(previous.value)
          : template.simplest;
    } else if (prng != null) {
      value = randomFloat(prng, template, edgeBias);
    } else {
      value = template.simplest;
    }
    _choices.add(template.withValue(value));
    return value;
  }

  /// Opens a span labelled [label] at the current choice, nested in the
  /// innermost open span.
  ///
  /// Close it with [stopSpan]. Generators use spans to mark structure the
  /// shrinker should see, such as one list element or one stateful step.
  /// [draw] opens and closes a span itself.
  void startSpan(String label) {
    _checkNotFinished();
    _openSpan(label);
  }

  /// Closes the innermost open span at the current choice.
  ///
  /// Throws a [StateError] when no span is open.
  void stopSpan() {
    if (_openSpans.isEmpty) {
      throw StateError('stopSpan() without a matching startSpan(label).');
    }
    _openSpans.removeLast()._end = _choices.length;
  }

  /// Records that the draw whose span is open can't be exhausted.
  ///
  /// [hint] names the bound to add, for example `give maxLength`. The label
  /// is the innermost open span, or `draw` when none is open. Call it from
  /// [Generator.generate], which runs inside the draw's span.
  void noteUnboundedDraw(String hint) {
    _checkNotFinished();
    _unbounded.add((label: openLabel, hint: hint));
  }

  /// Rejects this case: marks it [CaseStatus.invalid] and throws [StopCase].
  ///
  /// [assume] calls it when its condition is false, and a `where` that gives
  /// up calls it too. [by] says what rejected the case, for the filter
  /// health check. An overrun case stays an overrun.
  Never reject([Rejection? by]) {
    _checkNotFinished();
    if (_status == CaseStatus.valid) {
      _status = CaseStatus.invalid;
      _rejection = by ?? const Rejection('a rejection', boundedGeneratorAdvice);
    }
    throw StopCase(_status);
  }

  // ---------------------------------------------------------------------
  // For the runner.

  /// Marks this case [CaseStatus.interesting]: its body failed.
  ///
  /// Only a [CaseStatus.valid] case changes. A case that was rejected or
  /// overran first stays that way, even if the body then failed.
  void markInteresting() {
    if (_status == CaseStatus.valid) _status = CaseStatus.interesting;
  }

  /// Ends the case: closes every span still open, and makes any later draw
  /// throw a [StateError].
  ///
  /// The runner calls this once the body has returned or thrown. It's safe
  /// to call more than once.
  void finish() {
    while (_openSpans.isNotEmpty) {
      _openSpans.removeLast()._end = _choices.length;
    }
    _finished = true;
  }

  // ---------------------------------------------------------------------
  // TestCase.

  @override
  T draw<T>(Generator<T> generator, {String? label}) {
    _checkNotFinished();
    final depth = _drawDepth;
    if (depth == 0) _topLevelDraws++;
    final name = label ?? (depth == 0 ? 'draw $_topLevelDraws' : 'draw');
    final example = _example;
    if (example != null) {
      if (example.containsKey(name) && (label != null || depth == 0)) {
        final value = example[name];
        if (!generatorAccepts(generator, value)) {
          misuse(
            "examples: the value for '$name' is ${_describe(value)}, and "
                'its draw makes ${generatorTypeName(generator)}.',
            "examples: [{'$name': ...}]  // ${generatorTypeName(generator)}",
          );
        }
        final span = _openSpan(name);
        _drawn.add(DrawnValue._(name, value, depth, span, true, generator));
        _closeThrough(span);
        // The generator makes a T, and generatorAccepts checked the value
        // against the generator's type.
        return value as T;
      }
      if (depth == 0) {
        misuse(
          "examples: an example has no value for '$name', which the property "
              'draws. Give every top-level draw a value.',
          "examples: [{'$name': ...}]",
        );
      }
    }
    final span = _openSpan(name);
    _drawDepth++;
    try {
      // TestCase.draw is the one caller generate is meant for.
      // ignore: invalid_use_of_protected_member
      final value = generator.generate(this);
      if (depth == 0 || label != null) {
        _drawn.add(
          DrawnValue._(name, value, depth, span, label != null, generator),
        );
      }
      return value;
    } finally {
      _drawDepth--;
      _closeThrough(span);
    }
  }

  @override
  void assume(bool condition) {
    _checkNotFinished();
    if (condition) return;
    reject(Rejection.assume(callerLocation(StackTrace.current)));
  }

  @override
  void note(String message) {
    _checkNotFinished();
    _notes.add(message);
  }

  @override
  void collect(Object? value, {String label = 'collect'}) {
    _checkNotFinished();
    _collected.add((label: label, value: value));
  }

  @override
  void classify(bool condition, String label) {
    _checkNotFinished();
    _classified[label] = (_classified[label] ?? false) || condition;
  }

  @override
  void cover(double percent, bool condition, String label) {
    _checkNotFinished();
    if (!(percent >= 0 && percent <= 100)) {
      misuse(
        "cover(${showDouble(percent)}, ..., '$label'): percent is a share of the valid "
            'cases, from 0 to 100.',
        "t.cover(10, condition, '$label');",
      );
    }
    final previous = _covered[label];
    _covered[label] = (
      percent: percent,
      hit: (previous?.hit ?? false) || condition,
    );
  }

  @override
  void target(double score, {String label = 'target'}) {
    _checkNotFinished();
    if (!score.isFinite) {
      misuse(
        "target(${showDouble(score)}, label: '$label'): the score must be a "
            'finite number.',
        "t.target(score.isFinite ? score : 0, label: '$label');",
      );
    }
    final previous = _targets[label];
    if (previous == null || score > previous) _targets[label] = score;
  }

  // ---------------------------------------------------------------------
  // Internals.

  /// Checks that a choice can be made, and stops the case if not: when it
  /// was already rejected or overran, or when this choice would be one more
  /// than [maxChoices].
  void _beforeChoice() {
    _checkNotFinished();
    if (_status == CaseStatus.invalid || _status == CaseStatus.overrun) {
      throw StopCase(_status);
    }
    if (_choices.length >= maxChoices) {
      _status = CaseStatus.overrun;
      throw const StopCase(CaseStatus.overrun);
    }
  }

  /// The prefix's choice at the position of the next choice, or `null` past
  /// its end.
  Choice<Object>? _replayed() {
    final i = _choices.length;
    return i < _prefix.length ? _prefix[i] : null;
  }

  void _checkNotFinished() {
    if (_finished) {
      throw StateError(
        'A test case was used after it ended: a draw, assume or '
        'note ran after the property body returned. Await everything '
        'inside the property body, so it all runs before the body '
        'returns:\n'
        '    await later(t);   // not: later(t);',
      );
    }
  }

  Span _openSpan(String label) {
    final parent = _openSpans.isEmpty ? null : _openSpans.last;
    final span = Span._(_spans.length, label, _choices.length, parent);
    (parent?._children ?? _rootSpans).add(span);
    _spans.add(span);
    _openSpans.add(span);
    return span;
  }

  /// Closes [span], and any span opened inside it and left open, as when a
  /// generator threw.
  void _closeThrough(Span span) {
    if (span.isClosed) return;
    while (_openSpans.isNotEmpty) {
      final last = _openSpans.removeLast();
      last._end = _choices.length;
      if (identical(last, span)) return;
    }
  }
}

String _describe(Object? value) =>
    value == null ? 'null' : 'a ${value.runtimeType} ($value)';
