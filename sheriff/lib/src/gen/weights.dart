import '../random/prng.dart';
import 'misuse.dart';

/// Throws an [ArgumentError] when [weights] can't select among [count]
/// entries of a generator named [name].
///
/// A missing [weights] means each entry is equally likely. Otherwise there
/// is one finite weight per entry, each zero or greater, and at least one
/// is positive.
void checkWeights(String name, int count, List<double>? weights) {
  if (weights == null) return;
  if (weights.length != count) {
    final ones = List.filled(count, 1).join(', ');
    final weightWord = weights.length == 1 ? 'entry' : 'entries';
    final countWord = count == 1 ? 'entry' : 'entries';
    misuse(
      '$name(..., weights: ...): weights has ${weights.length} $weightWord '
          'and there ${count == 1 ? 'is' : 'are'} $count $countWord to pick from.',
      '$name(..., weights: [$ones])',
    );
  }
  var total = 0.0;
  for (final w in weights) {
    if (!w.isFinite || w < 0) {
      final ones = List.filled(count, 1).join(', ');
      misuse(
        '$name(..., weights: ...): a weight is ${showDouble(w)}. Each weight is a finite '
            'number, zero or greater.',
        '$name(..., weights: [$ones])',
      );
    }
    total += w;
  }
  if (total == 0) {
    final ones = List.filled(count, 1).join(', ');
    misuse(
      '$name(..., weights: ...): every weight is 0, so nothing can be picked.',
      '$name(..., weights: [$ones])',
    );
  }
}

/// An index in `0 .. count - 1`, uniformly, from [prng].
///
/// Uses rejection sampling on 31 bits when [count] fits there, so the result
/// is uniform. A count above 2^31 falls back to 53 random bits.
int uniformBelow(Prng prng, int count) {
  if (count <= 1) return 0;
  if (count <= 0x80000000) {
    final limit = 0x80000000 - (0x80000000 % count);
    while (true) {
      final draw = prng.nextUint32() & 0x7FFFFFFF;
      if (draw < limit) return draw % count;
    }
  }
  final index = (prng.nextDouble() * count).floor();
  return index >= count ? count - 1 : index;
}

/// An index chosen in proportion to [weights], which [checkWeights] has
/// already accepted.
int weightedIndex(Prng prng, List<double> weights) {
  var total = 0.0;
  for (final w in weights) {
    total += w;
  }
  var pick = prng.nextDouble() * total;
  for (var i = 0; i < weights.length; i++) {
    pick -= weights[i];
    if (pick < 0 || i == weights.length - 1) return i;
  }
  return weights.length - 1;
}
