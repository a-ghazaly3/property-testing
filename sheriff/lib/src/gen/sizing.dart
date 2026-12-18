import '../core/case.dart';
import 'misuse.dart';

/// The probability of drawing one more element when the target mean length
/// is [mean].
///
/// With no minimum and no maximum, the expected length is [mean]: the
/// continue probability `p` satisfies `p / (1 - p) = mean`.
double continueProbability(double mean) {
  if (!(mean >= 0)) {
    throw ArgumentError.value(mean, 'mean', 'must be zero or greater');
  }
  if (mean == double.infinity) return 1;
  return mean / (mean + 1);
}

/// Whether to draw another element now that [length] elements have been
/// drawn.
///
/// Below [minLength] the choice is forced `true`. At [maxLength] it is
/// forced `false`. Otherwise it is `true` with [continueProbability] of the
/// case's [ConcreteTestCase.collectionMean].
bool drawAnother(
  ConcreteTestCase c, {
  required int length,
  required int minLength,
  required int? maxLength,
}) {
  if (length < minLength) {
    return c.drawBoolean(p: 1, forced: true);
  }
  if (maxLength != null && length >= maxLength) {
    return c.drawBoolean(p: 0, forced: false);
  }
  return c.drawBoolean(p: continueProbability(c.collectionMean));
}

/// The bounds text for a collection named [name], such as `lists up to 3`.
String lengthBounds(String name, int minLength, int? maxLength) {
  if (maxLength == null) {
    return minLength == 0 ? name : '$name of at least $minLength';
  }
  if (minLength == 0) return '$name up to $maxLength';
  if (minLength == maxLength) return '$name of length $minLength';
  return '$name $minLength–$maxLength';
}

/// Throws an [ArgumentError] when [minLength] and [maxLength] can't be a
/// range. [nonNegativeFix] and [swappedFix] are the corrected calls.
void checkLength({
  required String name,
  required int minLength,
  required int? maxLength,
  required String nonNegativeFix,
  required String swappedFix,
}) {
  if (minLength < 0) {
    misuse(
      '$name(minLength: $minLength): minLength is negative, and a length '
      'is at least 0.',
      nonNegativeFix,
    );
  }
  if (maxLength != null && minLength > maxLength) {
    misuse(
      '$name(minLength: $minLength, maxLength: $maxLength): minLength is '
      'greater than maxLength.',
      swappedFix,
    );
  }
}
