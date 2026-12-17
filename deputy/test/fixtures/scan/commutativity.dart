// Commutativity (spec §6.3): a function `(T, T) → T` named add, merge,
// union, combine, max or min.

/// The larger of two numbers.
int maxOf(int a, int b) => a > b ? a : b;

/// Every tag in either set.
Set<String> union(Set<String> a, Set<String> b) => {...a, ...b};

/// The shape doesn't fit: `(String, int) → String`.
String combine(String text, int times) => text * times;

/// A score that can be added to another.
class Score {
  const Score(this.points);

  final int points;

  /// The sum of two scores.
  Score add(Score other) => Score(points + other.points);
}
