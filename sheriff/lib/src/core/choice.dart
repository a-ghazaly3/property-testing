/// The choices a test case records, and the simplicity order the shrinker
/// compares them by (spec §3.2, design §3.1).
///
/// Every random decision a generator makes is one [Choice]: an integer, a
/// boolean or a float, with its constraints, its value and whether it was
/// forced. A case's choices, in order, are everything needed to replay it.
///
/// ## Unbounded integers
///
/// An [IntegerChoice] with a `null` [IntegerChoice.min] or
/// [IntegerChoice.max] has no bound on that side, and is
/// [IntegerChoice.unbounded]. Its range then runs to the platform's limit on
/// that side: [minDrawableInt] or [maxDrawableInt]. On the VM and wasm those
/// are the 64-bit `int` limits. On JS, where an `int` is a double, they are
/// ±(2^53 − 1), the largest integers JS holds exactly (spec §3.2, design
/// §11). A replayed value beyond them is clamped to them.
library;

/// Whether `int`s are JS numbers: true when compiled by dart2js, false on the
/// VM and on wasm.
///
/// On JS, `0` and `0.0` are the same number, so they are identical. On the VM
/// and wasm they are different objects.
const bool intsAreDoubles = identical(0, 0.0);

/// The largest value an unbounded integer draw produces: 2^63 − 1 on the VM
/// and wasm, and 2^53 − 1 on JS.
///
/// Written so that no literal is out of range for JS: `-1 >>> 1` is 2^63 − 1
/// on a 64-bit `int`.
const int maxDrawableInt = intsAreDoubles ? 9007199254740991 : -1 >>> 1;

/// The smallest value an unbounded integer draw produces: −2^63 on the VM
/// and wasm, and −(2^53 − 1) on JS.
const int minDrawableInt = intsAreDoubles ? -9007199254740991 : -(-1 >>> 1) - 1;

/// The kind of a [Choice], in the order the simplicity order puts kinds.
///
/// The order matches the tags of reproduce strings (spec §4.4): integers,
/// then booleans, then floats.
enum ChoiceKind {
  /// An [IntegerChoice].
  integer,

  /// A [BooleanChoice].
  boolean,

  /// A [FloatChoice].
  float,
}

/// One recorded random decision: its kind, constraints, value, and whether
/// it was forced.
///
/// Choices are ordered by simplicity with [compareTo], and the simplest value
/// the constraints allow is [simplest]. The shrinker (spec §3.5) works on
/// lists of choices: it changes values with [withValue] and replays the list,
/// and keeps a result only if it's smaller by [compareShortlex].
///
/// A choice's constraints are those of the draw that made it. Its [value] is
/// normally one they permit. A choice made by [withValue], or decoded from a
/// reproduce string, may hold any value of its kind: replay clamps it
/// (spec §3.3).
sealed class Choice<T extends Object> implements Comparable<Choice<Object>> {
  /// A choice of [value]. [forced] says the draw fixed the value, so the
  /// shrinker leaves it alone.
  const Choice(this.value, {this.forced = false});

  /// The value drawn.
  final T value;

  /// Whether the draw fixed this value instead of choosing it.
  ///
  /// A collection forces its "continue?" boolean below its minimum length and
  /// at its maximum (spec §3.2). A forced choice is recorded, so the sequence
  /// stays aligned on replay, but it is never shrunk.
  final bool forced;

  /// This choice's kind.
  ChoiceKind get kind;

  /// The simplest value the constraints permit: the first in the simplicity
  /// order.
  T get simplest;

  /// Whether [value] is [simplest].
  bool get isSimplest => _compareValues(value, simplest) == 0;

  /// Whether the constraints permit [candidate].
  bool permits(T candidate);

  /// [candidate] if the constraints permit it, otherwise the nearest value
  /// they do permit. Replay uses it on values that no longer fit (spec §3.3).
  T clamp(T candidate);

  /// A choice with the same constraints and forcing, holding [newValue].
  ///
  /// [newValue] isn't checked against the constraints. Replaying the choice
  /// clamps it.
  Choice<T> withValue(T newValue);

  /// Compares this choice with [other] in the simplicity order. Negative
  /// means this one is simpler.
  ///
  /// Choices of the same kind compare by value, ignoring constraints and
  /// forcing: see [IntegerChoice.compareValues], [BooleanChoice.compareValues]
  /// and [FloatChoice.compareValues]. Choices of different kinds compare by
  /// [kind], integers first. That only happens when shrinking changes the
  /// structure of a case, and it keeps the order total.
  @override
  int compareTo(Choice<Object> other) {
    if (kind != other.kind) return kind.index.compareTo(other.kind.index);
    return _compareValues(value, other.value as T);
  }

  int _compareValues(T a, T b);
}

/// Compares two choice sequences in shortlex order (spec §3.5): fewer
/// choices first, then the first choice that differs, by
/// [Choice.compareTo]. Negative means [a] is smaller.
///
/// The shrinker accepts a candidate only if it's smaller in this order, so
/// shrinking always ends, and its result doesn't depend on the order it
/// tried candidates in.
int compareShortlex(List<Choice<Object>> a, List<Choice<Object>> b) {
  if (a.length != b.length) return a.length.compareTo(b.length);
  for (var i = 0; i < a.length; i++) {
    final c = a[i].compareTo(b[i]);
    if (c != 0) return c;
  }
  return 0;
}

/// An integer drawn from [min] to [max], both inclusive.
///
/// A `null` bound means none on that side: the range runs to [minDrawableInt]
/// or [maxDrawableInt], and the choice is [unbounded]. Strings, `sampled`,
/// `oneOf` and the like draw integer choices too, as indexes.
///
/// **Simplicity order:** 0, 1, −1, 2, −2, …: smaller magnitude first, and
/// positive before negative at the same magnitude. The [simplest] value is 0
/// clamped into the range, so `[5, 10]` shrinks toward 5 and `[−10, −5]`
/// toward −5.
final class IntegerChoice extends Choice<int> {
  /// A choice of [value] from [min] to [max]. A `null` bound means none on
  /// that side.
  const IntegerChoice(super.value, {this.min, this.max, super.forced});

  /// The smallest value permitted, or `null` for no lower bound.
  final int? min;

  /// The largest value permitted, or `null` for no upper bound.
  final int? max;

  @override
  ChoiceKind get kind => ChoiceKind.integer;

  /// Whether a bound is missing on either side.
  ///
  /// Under `exhaustive:`, reaching an unbounded draw fails the unbounded
  /// health check, which names the bound to add (spec §3.4).
  bool get unbounded => min == null || max == null;

  /// The smallest value permitted: [min], or [minDrawableInt] when there's
  /// no lower bound.
  int get lower => min ?? minDrawableInt;

  /// The largest value permitted: [max], or [maxDrawableInt] when there's no
  /// upper bound.
  int get upper => max ?? maxDrawableInt;

  @override
  int get simplest {
    final lo = lower;
    if (lo > 0) return lo;
    final hi = upper;
    if (hi < 0) return hi;
    return 0;
  }

  @override
  bool permits(int candidate) => candidate >= lower && candidate <= upper;

  @override
  int clamp(int candidate) {
    final lo = lower;
    if (candidate < lo) return lo;
    final hi = upper;
    if (candidate > hi) return hi;
    return candidate;
  }

  @override
  IntegerChoice withValue(int newValue) =>
      IntegerChoice(newValue, min: min, max: max, forced: forced);

  /// Compares [a] and [b] in the integer simplicity order: 0, 1, −1, 2, −2,
  /// …. Negative means [a] is simpler.
  ///
  /// Works on the whole `int` range, including the smallest `int`, whose
  /// magnitude doesn't fit in an `int`.
  static int compareValues(int a, int b) {
    if (a == b) return 0;
    // Mirror both onto the non-positive side, where negation can't overflow:
    // the larger mirror has the smaller magnitude.
    final mirroredA = a > 0 ? -a : a;
    final mirroredB = b > 0 ? -b : b;
    if (mirroredA != mirroredB) return mirroredA > mirroredB ? -1 : 1;
    // Same magnitude, different values: the positive one is simpler.
    return a > 0 ? -1 : 1;
  }

  @override
  int _compareValues(int a, int b) => compareValues(a, b);

  @override
  bool operator ==(Object other) =>
      other is IntegerChoice &&
      other.value == value &&
      other.min == min &&
      other.max == max &&
      other.forced == forced;

  @override
  int get hashCode => Object.hash(ChoiceKind.integer, value, min, max, forced);

  @override
  String toString() => 'IntegerChoice($value, min: $min, max: $max'
      '${forced ? ', forced' : ''})';
}

/// A boolean drawn as `true` with probability [p].
///
/// [p] of 0 permits only `false`, and [p] of 1 only `true`. Collections draw
/// a "continue?" boolean before each element (spec §3.2).
///
/// **Simplicity order:** `false` before `true`.
final class BooleanChoice extends Choice<bool> {
  /// A choice of [value], drawn `true` with probability [p].
  const BooleanChoice(super.value, {this.p = 0.5, super.forced});

  /// The probability of drawing `true`, from 0 to 1.
  final double p;

  @override
  ChoiceKind get kind => ChoiceKind.boolean;

  @override
  bool get simplest => p >= 1;

  @override
  bool permits(bool candidate) => candidate ? p > 0 : p < 1;

  @override
  bool clamp(bool candidate) => permits(candidate) ? candidate : !candidate;

  @override
  BooleanChoice withValue(bool newValue) =>
      BooleanChoice(newValue, p: p, forced: forced);

  /// Compares [a] and [b] in the boolean simplicity order: `false` first.
  /// Negative means [a] is simpler.
  static int compareValues(bool a, bool b) => a == b ? 0 : (a ? 1 : -1);

  @override
  int _compareValues(bool a, bool b) => compareValues(a, b);

  @override
  bool operator ==(Object other) =>
      other is BooleanChoice &&
      other.value == value &&
      other.p == p &&
      other.forced == forced;

  @override
  int get hashCode => Object.hash(ChoiceKind.boolean, value, p, forced);

  @override
  String toString() =>
      'BooleanChoice($value, p: $p${forced ? ', forced' : ''})';
}

/// A float drawn from [min] to [max], both inclusive, with NaN only when
/// [allowNaN] and the infinities only when [allowInfinity].
///
/// A `null` bound, or an infinite one, means none on that side. The range
/// then runs to the infinity on that side when [allowInfinity] is set, and to
/// the largest finite double otherwise. So an infinity is permitted only on a
/// side with no finite bound.
///
/// Comparisons tell −0.0 from 0.0, as `double.compareTo` does: −0.0 is below
/// 0.0, so `min: 0.0` doesn't permit −0.0.
///
/// **Simplicity order:** finite before infinite before NaN, then whole
/// numbers before fractions, then smaller magnitude, then positive before
/// negative. So 0.0, −0.0, 1.0, −1.0, 2.0, … come before any fraction, and
/// the smallest fractions are those nearest 0.
final class FloatChoice extends Choice<double> {
  /// A choice of [value] from [min] to [max]. A `null` bound means none on
  /// that side.
  const FloatChoice(super.value,
      {this.min,
      this.max,
      this.allowNaN = false,
      this.allowInfinity = false,
      super.forced});

  /// The lower bound, or `null` for none.
  final double? min;

  /// The upper bound, or `null` for none.
  final double? max;

  /// Whether NaN is permitted.
  final bool allowNaN;

  /// Whether an infinity is permitted, on a side with no finite bound.
  final bool allowInfinity;

  @override
  ChoiceKind get kind => ChoiceKind.float;

  /// The smallest non-NaN value permitted.
  ///
  /// [min] when it's given and not −∞. Otherwise −∞ when [allowInfinity],
  /// and −[double.maxFinite] when not.
  double get lower {
    final m = min;
    if (m == null || m == double.negativeInfinity) {
      return allowInfinity ? double.negativeInfinity : -double.maxFinite;
    }
    return m;
  }

  /// The largest non-NaN value permitted.
  ///
  /// [max] when it's given and not +∞. Otherwise +∞ when [allowInfinity],
  /// and [double.maxFinite] when not.
  double get upper {
    final m = max;
    if (m == null || m == double.infinity) {
      return allowInfinity ? double.infinity : double.maxFinite;
    }
    return m;
  }

  @override
  double get simplest {
    final lo = lower;
    final hi = upper;
    // The finite part of the range.
    final finiteLo = lo < -double.maxFinite ? -double.maxFinite : lo;
    final finiteHi = hi > double.maxFinite ? double.maxFinite : hi;
    if (finiteLo.compareTo(finiteHi) <= 0) {
      if (finiteLo.compareTo(0.0) <= 0 && finiteHi.compareTo(0.0) >= 0) {
        return 0.0;
      }
      if (finiteLo.compareTo(-0.0) <= 0 && finiteHi.compareTo(-0.0) >= 0) {
        return -0.0;
      }
      if (finiteLo > 0) {
        // The whole number nearest 0, else the fraction nearest 0.
        final whole = finiteLo.ceilToDouble();
        return whole <= finiteHi ? whole : finiteLo;
      }
      final whole = finiteHi.floorToDouble();
      return whole >= finiteLo ? whole : finiteHi;
    }
    if (permits(double.infinity)) return double.infinity;
    if (permits(double.negativeInfinity)) return double.negativeInfinity;
    // No ordinary value is permitted, so only NaN can be.
    return double.nan;
  }

  @override
  bool permits(double candidate) {
    if (candidate.isNaN) return allowNaN;
    return lower.compareTo(candidate) <= 0 && candidate.compareTo(upper) <= 0;
  }

  @override
  double clamp(double candidate) {
    if (candidate.isNaN) return allowNaN ? candidate : simplest;
    final lo = lower;
    if (candidate.compareTo(lo) < 0) return lo;
    final hi = upper;
    if (candidate.compareTo(hi) > 0) return hi;
    return candidate;
  }

  @override
  FloatChoice withValue(double newValue) => FloatChoice(newValue,
      min: min,
      max: max,
      allowNaN: allowNaN,
      allowInfinity: allowInfinity,
      forced: forced);

  /// Compares [a] and [b] in the float simplicity order: finite before
  /// infinite before NaN, then whole before fraction, then smaller
  /// magnitude, then positive before negative. Negative means [a] is
  /// simpler. All NaNs compare equal.
  static int compareValues(double a, double b) {
    final byClass = _floatClass(a) - _floatClass(b);
    if (byClass != 0) return byClass.sign;
    if (a.isNaN) return 0;
    if (a.isFinite) {
      final byWhole = _fractionRank(a) - _fractionRank(b);
      if (byWhole != 0) return byWhole;
    }
    final byMagnitude = a.abs().compareTo(b.abs());
    if (byMagnitude != 0) return byMagnitude;
    return (a.isNegative ? 1 : 0) - (b.isNegative ? 1 : 0);
  }

  /// 0 for a finite value, 1 for an infinity, 2 for NaN.
  static int _floatClass(double x) => x.isNaN ? 2 : (x.isInfinite ? 1 : 0);

  /// 0 for a whole number, 1 for a fraction. [x] must be finite.
  static int _fractionRank(double x) => x == x.truncateToDouble() ? 0 : 1;

  @override
  int _compareValues(double a, double b) => compareValues(a, b);

  @override
  bool operator ==(Object other) =>
      other is FloatChoice &&
      _sameDouble(other.value, value) &&
      _sameDouble(other.min, min) &&
      _sameDouble(other.max, max) &&
      other.allowNaN == allowNaN &&
      other.allowInfinity == allowInfinity &&
      other.forced == forced;

  @override
  int get hashCode => Object.hash(ChoiceKind.float, _hashDouble(value),
      _hashDouble(min), _hashDouble(max), allowNaN, allowInfinity, forced);

  @override
  String toString() => 'FloatChoice($value, min: $min, max: $max'
      '${allowNaN ? ', allowNaN' : ''}'
      '${allowInfinity ? ', allowInfinity' : ''}'
      '${forced ? ', forced' : ''})';
}

/// Whether [a] and [b] are the same double: NaN equals NaN, and −0.0
/// differs from 0.0.
bool _sameDouble(double? a, double? b) {
  if (a == null || b == null) return a == b;
  return a.compareTo(b) == 0;
}

/// A hash consistent with [_sameDouble]: every NaN hashes alike.
int _hashDouble(double? x) => x == null || x.isNaN ? 0 : x.hashCode;
