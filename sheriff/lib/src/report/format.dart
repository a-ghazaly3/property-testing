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
/// run used.
String testedWording(int cases, int seed) {
  final percent = twoSignificantFigures(300 / cases);
  return 'held on ${grouped(cases)} random cases (seed ${seedText(seed)}). '
      'With 95% confidence, fewer than $percent% of generated inputs break it.';
}

/// The human failure report (spec §4.1, §10.1).
///
/// [error] is the body's error. [cases] counts the cases up to and including
/// the failing one, not counting cases rejected by `assume` or `where`.
/// [shrinks] is how many simpler candidates were accepted. [draws] are the
/// labelled values, and only depth 0 is printed. When [steps] is given, the
/// report lists those instead.
///
/// A value is cut after 500 characters, and a step list after 50 steps.
String formatFailure({
  required Object error,
  required int cases,
  required int shrinks,
  required List<({String label, String value, int depth})> draws,
  required String reproduce,
  required String declarer,
  required String description,
  List<String>? steps,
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
  } else {
    for (final draw in draws) {
      if (draw.depth != 0) continue;
      lines.add('  ${draw.label} = ${_cut(draw.value)}');
    }
  }
  lines.add(
    "Reproduce: add reproduce: '$reproduce' to "
    "$declarer('${_escape(description)}')",
  );
  final errorText = error.toString().trimRight();
  return '$errorText\n\n${lines.join('\n')}';
}

String _cut(String value) {
  if (value.length <= 500) return value;
  final more = value.length - 500;
  return '${value.substring(0, 500)}… ($more more characters)';
}

String _escape(String text) =>
    text.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
