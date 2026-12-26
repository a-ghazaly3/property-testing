import '../core/choice.dart';
import '../random/prng.dart';

/// [choices] with one choice changed a little, for the target phase's hill
/// climb (spec §3.3), or `null` when 8 tries changed nothing, as when no
/// choice is free or each one tried was already at the bound it moved to.
///
/// An integer or float moves by ±1, ±2, ±4 … up to a quarter of its range,
/// clamped into range; a boolean flips. Forced choices stay.
List<Choice<Object>>? mutateChoices(List<Choice<Object>> choices, Prng prng) {
  final open = [
    for (var i = 0; i < choices.length; i++)
      if (!choices[i].forced) i,
  ];
  if (open.isEmpty) return null;
  for (var attempt = 0; attempt < 8; attempt++) {
    final mutant = _mutateAt(choices, open[prng.nextBelow(open.length)], prng);
    if (mutant != null) return mutant;
  }
  return null;
}

List<Choice<Object>>? _mutateAt(
  List<Choice<Object>> choices,
  int i,
  Prng prng,
) {
  final choice = choices[i];
  final Choice<Object> changed;
  switch (choice) {
    case IntegerChoice(:final value, :final lower, :final upper):
      final range = upper - lower;
      // A range past the int range wraps negative on the VM. The constants
      // are 2^52 and 2^50, written out since JS shifts are 32-bit.
      final quarter =
          range < 0 || range > 4503599627370496 ? 1125899906842624 : range ~/ 4;
      var step = 1;
      final shifts = prng.nextBelow(53);
      for (var k = 0; k < shifts && step * 2 <= quarter; k++) {
        step *= 2;
      }
      final up = prng.nextBelow(2) == 0;
      final next = up
          ? (value > upper - step ? upper : value + step)
          : (value < lower + step ? lower : value - step);
      changed = choice.withValue(next);
    case FloatChoice(:final value):
      final step = (1 << prng.nextBelow(20)) / 1024;
      final next = prng.nextBelow(2) == 0 ? value + step : value - step;
      changed = choice.withValue(choice.clamp(next.isFinite ? next : value));
    case BooleanChoice(:final value):
      if (!choice.permits(!value)) return null;
      changed = choice.withValue(!value);
  }
  if (changed == choice) return null;
  return [...choices]..[i] = changed;
}
