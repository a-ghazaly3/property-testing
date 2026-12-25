import 'choice.dart';

/// The most values a bounded integer draw can have and still be enumerated
/// in full by the exhaust phase. A wider draw is enumerated as its
/// representative set (spec §3.6, D23).
const representativeLimit = 64;

/// Whether an integer draw from [lower] to [upper] has more than
/// [representativeLimit] values, so the exhaust phase uses its
/// representative set.
bool isRepresentative(int lower, int upper) {
  final span = upper - lower;
  // On the VM, a span past the int range wraps negative.
  return span < 0 || span >= representativeLimit;
}

/// The values the exhaust phase tries for an integer draw from [lower] to
/// [upper], simplest first (spec §3.6).
///
/// Every value when there are at most [representativeLimit]. Otherwise the
/// representative set: `lower`, `lower + 1`, -1, 0, 1, `upper - 1` and
/// `upper`, keeping those inside the range.
List<int> integerAlternatives(int lower, int upper) {
  final values = <int>{};
  if (!isRepresentative(lower, upper)) {
    for (var v = lower; v <= upper; v++) {
      values.add(v);
    }
  } else {
    for (final v in [lower, lower + 1, -1, 0, 1, upper - 1, upper]) {
      if (v >= lower && v <= upper) values.add(v);
    }
  }
  return values.toList()..sort(IntegerChoice.compareValues);
}

/// The values the exhaust phase tries for [choice], simplest first, or
/// `null` when the choice can't be enumerated (a float).
///
/// A forced choice has only its value.
List<Object>? alternativesOf(Choice<Object> choice) {
  if (choice.forced) return [choice.value];
  return switch (choice) {
    IntegerChoice(:final lower, :final upper) =>
      integerAlternatives(lower, upper),
    BooleanChoice() => [
        for (final v in const [false, true])
          if (choice.permits(v)) v,
      ],
    FloatChoice() => null,
  };
}

/// The prefix for the next case of a depth-first walk of the choice tree,
/// after a case made [choices], or `null` when the walk is complete
/// (spec §3.6, D22).
///
/// It moves the deepest choice that has a simpler-next untried value to
/// that value, and drops every choice after it. The replay then takes the
/// simplest value for each choice past the prefix.
List<Choice<Object>>? nextPrefix(List<Choice<Object>> choices) {
  for (var i = choices.length - 1; i >= 0; i--) {
    final choice = choices[i];
    final alternatives = alternativesOf(choice);
    if (alternatives == null) return null;
    Object? next;
    for (final candidate in alternatives) {
      if (choice.withValue(candidate).compareTo(choice) > 0) {
        next = candidate;
        break;
      }
    }
    if (next != null) {
      return [...choices.sublist(0, i), choice.withValue(next)];
    }
  }
  return null;
}
