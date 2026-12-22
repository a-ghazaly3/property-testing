/// Half-open integer ranges.
library;

/// The integers from [start], inclusive, to [end], exclusive.
///
/// A range whose [end] is not greater than its [start] is empty.
class IntRange {
  /// The range from [start] to [end], excluding [end].
  const IntRange(this.start, this.end);

  /// The first integer in the range.
  final int start;

  /// The first integer after the range.
  final int end;

  /// How many integers the range holds. Never negative.
  int get length => end - start;

  /// Whether the range holds no integers.
  bool get isEmpty => end <= start;

  /// Whether [value] is in the range.
  bool contains(int value) => value >= start && value < end;

  /// The integers in both this range and [other].
  ///
  /// When the two ranges don't overlap, the result is empty.
  IntRange intersect(IntRange other) {
    final s = start > other.start ? start : other.start;
    final e = end < other.end ? end : other.end;
    return IntRange(s, e);
  }

  @override
  bool operator ==(Object other) =>
      other is IntRange &&
      ((isEmpty && other.isEmpty) ||
          (start == other.start && end == other.end));

  @override
  int get hashCode => isEmpty ? 0 : Object.hash(start, end);

  @override
  String toString() => 'IntRange($start, $end)';
}
