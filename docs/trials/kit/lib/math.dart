/// Integer helpers.
library;

/// The midpoint of [a] and [b], rounded toward zero.
///
/// Works for any two ints, in either order. The result is never smaller than
/// the smaller of the two, and never larger than the larger.
int midpoint(int a, int b) => (a + b) ~/ 2;

/// [value] limited to the range from [low] to [high], inclusive.
///
/// Throws an [ArgumentError] when [low] is greater than [high].
int clampTo(int value, int low, int high) {
  if (low > high) {
    throw ArgumentError('low ($low) is greater than high ($high)');
  }
  if (value < low) return low;
  if (value > high) return high;
  return value;
}
