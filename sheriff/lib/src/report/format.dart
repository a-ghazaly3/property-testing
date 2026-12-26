/// The low 32 bits of [seed], as 8 lowercase hex digits.
///
/// Those are the bits the generator uses (spec §3.1). The JSON record uses
/// the same text (spec §4.2).
String seedText(int seed) {
  final low = seed & 0xFFFFFFFF;
  final unsigned = low < 0 ? low + 0x100000000 : low;
  return unsigned.toRadixString(16).padLeft(8, '0');
}

/// [n] with thousands separators, such as `33,684`.
String grouped(int n) {
  final negative = n < 0;
  final digits = n.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return negative ? '-$buffer' : buffer.toString();
}

/// [value] with two significant figures, written as a plain decimal (spec §4.3).
String twoSignificantFigures(double value) {
  if (value == 0 || value.isNaN || value.isInfinite) return '0.0';
  final negative = value < 0;
  final text = value.abs().toStringAsPrecision(2);
  if (!text.contains('e') && !text.contains('E')) {
    return negative ? '-$text' : text;
  }
  final match = RegExp(r'^(\d)(?:\.(\d+))?[eE]([+-]?\d+)$').firstMatch(text);
  if (match == null) return negative ? '-$text' : text;
  final digits = '${match.group(1)}${match.group(2) ?? ''}';
  final point = 1 + int.parse(match.group(3)!);
  final String plain;
  if (point <= 0) {
    plain = '0.${'0' * -point}$digits';
  } else if (point >= digits.length) {
    plain = digits + '0' * (point - digits.length);
  } else {
    plain = '${digits.substring(0, point)}.${digits.substring(point)}';
  }
  return negative ? '-$plain' : plain;
}

/// The tested-verdict sentence (spec §4.3).
///
/// [cases] is the number of valid cases that passed. [seed] is the seed the
/// run used. With 3 or fewer cases the rule-of-three bound would be 100% or
/// more, so the confidence sentence is left out.
String testedWording(int cases, int seed) => _tested(
      cases,
      cases == 1 ? 'random case' : 'random cases',
      seed,
      'generated inputs',
    );

/// The stateful tested-verdict sentence (spec §4.3).
///
/// [cases] is the number of action sequences that passed, [maxSteps] the
/// longest a sequence could be, and [seed] the seed the run used. As in
/// [testedWording], 3 or fewer cases get no confidence sentence.
String statefulTestedWording(int cases, int maxSteps, int seed) => _tested(
      cases,
      '${cases == 1 ? 'random action sequence' : 'random action sequences'} '
          'of up to ${grouped(maxSteps)} ${maxSteps == 1 ? 'step' : 'steps'}',
      seed,
      'generated sequences',
    );

/// The exhaustive-verdict sentence (spec §4.3): [cases] valid cases, and
/// the values each top-level label covered, from [bounds].
String exhaustiveWording(int cases, Map<String, String> bounds) {
  final held =
      'held for all ${grouped(cases)} ${cases == 1 ? 'case' : 'cases'}';
  if (bounds.isEmpty) return '$held.';
  final parts = [
    for (final MapEntry(:key, :value) in bounds.entries) '$key = $value',
  ];
  return '$held: ${parts.join(', ')}';
}

/// The stateful exhaustive-verdict sentence (spec §4.3): every action
/// sequence of up to [maxSteps] steps was checked. With [states], the
/// number of model states reached when they were merged by model;
/// otherwise the number of [sequences].
String statefulExhaustiveWording(
  int maxSteps, {
  required int sequences,
  int? states,
}) {
  final steps = '${grouped(maxSteps)} ${maxSteps == 1 ? 'step' : 'steps'}';
  final count = states == null
      ? '${grouped(sequences)} action '
          '${sequences == 1 ? 'sequence' : 'sequences'}'
      : '${grouped(states)} ${states == 1 ? 'state' : 'states'}, '
          'merged by model';
  return 'held in every reachable state within $steps ($count).';
}

/// The sentence added to the tested verdict when the exhaust phase's budget
/// ran out after [explored] cases, of about [estimated] (spec §4.3).
String budgetWording(int explored, int estimated) =>
    'Exhaustive search covered ${grouped(explored)} of about '
    '${grouped(estimated)} cases before its budget ran out.';

String _tested(int cases, String what, int seed, String population) {
  final held = 'held on ${grouped(cases)} $what (seed ${seedText(seed)}).';
  if (cases <= 3) return held;
  final percent = twoSignificantFigures(300 / cases);
  return '$held With 95% confidence, fewer than $percent% of $population '
      'break it.';
}

/// One step of a stateful case: the action's name and the values its `args`
/// drew, for the failure report.
final class StepView {
  /// A step that ran [action] with [args].
  const StepView(this.action, this.args);

  /// The action's name.
  final String action;

  /// The values the action's `args` drew, in order. A draw that had no
  /// label has a `null` label.
  final List<({String? label, String value})> args;

  /// The step as the report lists it, such as `push(x: 10)` or
  /// `pop()`. With [cut], each value is cut after 500 characters.
  String text({bool cut = true}) {
    final parts = [
      for (final arg in args)
        '${arg.label == null ? '' : '${arg.label}: '}'
            '${cut ? _cut(arg.value) : arg.value}',
    ];
    return '$action(${parts.join(', ')})';
  }

  @override
  String toString() => text(cut: false);
}

/// The human failure report (spec §4.1, §10.1).
///
/// [error] is the body's error. [cases] counts the cases up to and including
/// the failing one, not counting cases rejected by `assume` or `where`.
/// [shrinks] is how many simpler candidates were accepted. [draws] are the
/// labelled values, and only depth 0 is printed. When [steps] is given, the
/// report lists those instead, then [stepFailure]: how the last step failed.
/// Each of [notes] follows, as `  note: <message>`.
///
/// A value or note is cut after 500 characters, and a step list after 50
/// steps.
String formatFailure({
  required Object error,
  required int cases,
  required int shrinks,
  required List<({String label, String value, int depth})> draws,
  required String reproduce,
  required String declarer,
  required String description,
  List<String>? steps,
  String? stepFailure,
  List<String> notes = const [],
}) {
  final caseWord = cases == 1 ? 'case' : 'cases';
  final shrinkWord = shrinks == 1 ? 'time' : 'times';
  final lines = <String>[
    "Falsified after $cases $caseWord, shrunk $shrinks $shrinkWord.",
  ];
  if (steps != null) {
    final shown = steps.length > 50 ? 50 : steps.length;
    for (var i = 0; i < shown; i++) {
      lines.add('  ${i + 1}. ${steps[i]}');
    }
    if (steps.length > 50) {
      lines.add('… (${steps.length - 50} more steps)');
    }
    if (stepFailure != null) lines.add('  $stepFailure');
  } else {
    for (final draw in draws) {
      if (draw.depth != 0) continue;
      lines.add('  ${draw.label} = ${_cut(draw.value)}');
    }
  }
  for (final note in notes) {
    lines.add('  note: ${_cut(note)}');
  }
  lines.add(
    "Reproduce: add reproduce: '$reproduce' to "
    "$declarer('${_escape(description)}')",
  );
  final errorText = error.toString().trimRight();
  return '$errorText\n\n${lines.join('\n')}';
}

/// The report for an explicit example that failed (spec §2.3): the error,
/// which example it was, and its values. Explicit examples aren't shrunk,
/// and have no reproduce line: the example itself reproduces it.
String formatExplicitFailure({
  required Object error,
  required int index,
  required int count,
  required List<({String label, String value, int depth})> draws,
  List<String> notes = const [],
}) {
  final lines = <String>[
    'Explicit example ${index + 1} of $count failed.',
    for (final draw in draws)
      if (draw.depth == 0) '  ${draw.label} = ${_cut(draw.value)}',
    for (final note in notes) '  note: ${_cut(note)}',
  ];
  return '${error.toString().trimRight()}\n\n${lines.join('\n')}';
}

String _cut(String value) {
  if (value.length <= 500) return value;
  final more = value.length - 500;
  return '${value.substring(0, 500)}… ($more more characters)';
}

String _escape(String text) =>
    text.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
