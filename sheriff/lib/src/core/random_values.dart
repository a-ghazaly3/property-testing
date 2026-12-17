/// How the generate phase picks a choice's value from the PRNG, with edge
/// bias (spec §3.2, D7).
///
/// Only a value is recorded, never the PRNG calls that picked it, so replay
/// doesn't depend on anything here. These functions only decide what random
/// cases look like.
///
/// ## Same values on every platform
///
/// A draw whose range holds at most 2^53 values takes the same path, and so
/// the same value from the same PRNG state, on the VM, JS and wasm. A wider
/// range, such as an unbounded integer draw, can't: the platforms' ranges
/// differ (see `choice.dart`), so their edge sets and uniform draws differ
/// too. The report records the platform (spec §3.2).
library;

import 'dart:typed_data';

import '../random/prng.dart';
import 'choice.dart';

/// The chance that an integer or float draw picks an edge value, in the
/// first 10% of a run's cases (spec §3.2).
const double earlyEdgeBias = 0.5;

/// The chance that an integer or float draw picks an edge value, after the
/// first 10% of a run's cases (spec §3.2).
const double lateEdgeBias = 0.2;

/// 2^53, the most values `Prng.nextBelow53` draws from.
const int _twoPow53 = 9007199254740992;

/// The powers of two 2^k for k in 8, 16, 31, 32 and 53: the edge exponents
/// below 63. Literals, because `1 << k` is 32-bit on JS.
const List<int> _edgePowers = [
  256,
  65536,
  2147483648,
  4294967296,
  9007199254740992,
];

/// The edge values of an integer draw from [lower] to [upper], in a fixed
/// order, without duplicates (spec §3.2).
///
/// The candidates, in this order: [lower], `lower + 1`, −1, 0, 1,
/// `upper - 1`, [upper], then for each k in 8, 16, 31, 32, 53 and 63: 2^k,
/// −2^k, 2^k − 1 and −(2^k − 1). Only those inside the range are kept. 2^63
/// itself doesn't fit in an `int`, and k = 63 is skipped on JS, where it's
/// beyond [maxDrawableInt].
///
/// For an unbounded draw, pass the platform's limit, [minDrawableInt] or
/// [maxDrawableInt], for the missing bound: those are edges too.
List<int> integerEdges(int lower, int upper) {
  final edges = <int>[];
  void add(int candidate) {
    if (candidate >= lower &&
        candidate <= upper &&
        !edges.contains(candidate)) {
      edges.add(candidate);
    }
  }

  // `lower + 1` and `upper - 1` may wrap at the int limits on the VM. The
  // wrapped value is outside the range, so `add` drops it.
  add(lower);
  add(lower + 1);
  add(-1);
  add(0);
  add(1);
  add(upper - 1);
  add(upper);
  for (final power in _edgePowers) {
    add(power);
    add(-power);
    add(power - 1);
    add(-(power - 1));
  }
  if (!intsAreDoubles) {
    // k = 63. 2^63 doesn't fit in an int, so only its neighbours are left:
    // 2^63 − 1 is the largest int, −2^63 the smallest.
    add(maxDrawableInt);
    add(minDrawableInt);
    add(minDrawableInt + 1);
  }
  return edges;
}

/// The edge values of a float draw with [constraints], in a fixed order,
/// without duplicates (spec §3.2).
///
/// The candidates, in this order: 0.0, −0.0, 1.0, −1.0, the finite bounds,
/// [double.minPositive] and its negation, [double.maxFinite] and its
/// negation, NaN, +∞ and −∞. Only those [constraints] permit are kept.
List<double> floatEdges(FloatChoice constraints) {
  final edges = <double>[];
  void add(double? candidate) {
    if (candidate != null &&
        constraints.permits(candidate) &&
        !edges.any((e) => e.compareTo(candidate) == 0)) {
      edges.add(candidate);
    }
  }

  add(0.0);
  add(-0.0);
  add(1.0);
  add(-1.0);
  add(constraints.min);
  add(constraints.max);
  add(double.minPositive);
  add(-double.minPositive);
  add(double.maxFinite);
  add(-double.maxFinite);
  add(double.nan);
  add(double.infinity);
  add(double.negativeInfinity);
  return edges;
}

/// A random value for an integer draw with [constraints].
///
/// With probability [edgeBias], one of the [integerEdges] of the range,
/// uniformly. Otherwise it picks a bit width from 8, 16, 32 and 64
/// uniformly, and draws uniformly from a window of that width around the
/// simplest value, cut to the range. The 8-bit window, for example, runs from
/// 128 below the simplest value to 127 above it, so small widths give values
/// near where shrinking ends up, whatever the range. The 64-bit window is
/// the whole range.
///
/// On JS the range is first cut to ±(2^53 − 1), even when the bounds were
/// given, so every value drawn is exact. A range wholly outside that gets
/// its simplest value.
int randomInteger(Prng prng, IntegerChoice constraints, double edgeBias) {
  var lo = constraints.lower;
  var hi = constraints.upper;
  if (intsAreDoubles) {
    if (lo < minDrawableInt) lo = minDrawableInt;
    if (hi > maxDrawableInt) hi = maxDrawableInt;
    if (lo > hi) return constraints.simplest;
  }
  if (edgeBias > 0 && prng.nextDouble() < edgeBias) {
    // Never empty: `lo` is always an edge.
    final edges = integerEdges(lo, hi);
    return edges[prng.nextBelow(edges.length)];
  }

  final width = prng.nextBelow(4);
  if (width == 3) return _uniformInteger(prng, lo, hi);
  final half = const [128, 32768, 2147483648][width];
  final simplest = lo > 0 ? lo : (hi < 0 ? hi : 0);
  // How far the window reaches below and above the simplest value. A
  // distance that wraps negative is over 2^63, so wider than any window.
  var below = simplest - lo;
  if (below < 0 || below > half) below = half;
  var above = hi - simplest;
  if (above < 0 || above > half - 1) above = half - 1;
  return _uniformInteger(prng, simplest - below, simplest + above);
}

/// A uniform integer from [lo] to [hi], both inclusive.
///
/// A range of at most 2^53 values takes the same PRNG outputs on every
/// platform: `nextBelow` up to 2^32 values, `nextBelow53` beyond.
int _uniformInteger(Prng prng, int lo, int hi) {
  // On the VM, `hi - lo` wraps negative when the range holds 2^63 values or
  // more. On JS it's exact below 2^53, and at least 2^53 otherwise.
  final span = hi - lo;
  if (span >= 0 && span <= 0xFFFFFFFF) return lo + prng.nextBelow(span + 1);
  if (span >= 0 && span < _twoPow53) return lo + prng.nextBelow53(span + 1);
  return intsAreDoubles
      ? _uniformWideJs(prng, lo, hi)
      : _uniformWide64(prng, lo, hi);
}

/// A uniform integer from [lo] to [hi] on JS, for a range of more than 2^53
/// values inside ±(2^53 − 1).
///
/// Draws a sign and a 53-bit magnitude, uniform over ±(2^53 − 1) with −0
/// rejected, and rejects values outside the range. At least half are kept.
int _uniformWideJs(Prng prng, int lo, int hi) {
  while (true) {
    final negative = prng.nextBelow(2) == 1;
    final magnitude = prng.nextBelow53(_twoPow53);
    if (negative && magnitude == 0) continue;
    final candidate = negative ? -magnitude : magnitude;
    if (candidate >= lo && candidate <= hi) return candidate;
  }
}

/// A uniform integer from [lo] to [hi] on the VM and wasm, for a range of more
/// than 2^53 values. Never called on JS.
///
/// Treats `hi - lo` as an unsigned 64-bit span, draws 64-bit words masked to
/// its bit length, and rejects those above it. At least half are kept. The
/// result `lo + offset` may wrap in between, but lands inside the range.
int _uniformWide64(Prng prng, int lo, int hi) {
  final span = hi - lo;
  final mask = span < 0 ? -1 : (1 << span.bitLength) - 1;
  while (true) {
    final offset = ((prng.nextUint32() << 32) | prng.nextUint32()) & mask;
    // An unsigned comparison: flipping the sign bit maps unsigned order onto
    // signed order.
    if ((offset ^ minDrawableInt) <= (span ^ minDrawableInt)) {
      return lo + offset;
    }
  }
}

/// A random value for a float draw with [constraints].
///
/// With probability [edgeBias], one of the [floatEdges], uniformly.
/// Otherwise a finite value from one of three shapes, picked uniformly:
///
/// - a whole number below 2^8, 2^16, 2^32 or 2^53 in magnitude, either sign;
/// - a fraction in [−1, 1) scaled by 1, 2^8, 2^16 or 2^32;
/// - when the range has finite bounds on both sides, a uniform value between
///   them; otherwise any finite double, from 64 random bits.
///
/// A value from the first two shapes that's outside the range is moved into
/// it. When the range has finite bounds on both sides, it's replaced by a
/// uniform value between them. When it's open on one side, its magnitude is
/// measured from the finite bound into the range. When the range holds no
/// finite value at all, the draw gets its simplest value.
double randomFloat(Prng prng, FloatChoice constraints, double edgeBias) {
  if (edgeBias > 0 && prng.nextDouble() < edgeBias) {
    final edges = floatEdges(constraints);
    if (edges.isNotEmpty) return edges[prng.nextBelow(edges.length)];
  }
  final lo = constraints.lower;
  final hi = constraints.upper;
  final finiteLo = lo < -double.maxFinite ? -double.maxFinite : lo;
  final finiteHi = hi > double.maxFinite ? double.maxFinite : hi;
  if (finiteLo.compareTo(finiteHi) > 0) return constraints.simplest;
  final openBelow = finiteLo == -double.maxFinite;
  final openAbove = finiteHi == double.maxFinite;

  final double candidate;
  switch (prng.nextBelow(3)) {
    case 0:
      final limit =
          const [256, 65536, 4294967296, _twoPow53][prng.nextBelow(4)];
      final magnitude = prng.nextBelow53(limit).toDouble();
      final negative = prng.nextBelow(2) == 1;
      candidate = negative && magnitude != 0 ? -magnitude : magnitude;
    case 1:
      final scale =
          const [1.0, 256.0, 65536.0, 4294967296.0][prng.nextBelow(4)];
      candidate = (prng.nextDouble() * 2 - 1) * scale;
    default:
      if (!openBelow && !openAbove) {
        return _between(prng, finiteLo, finiteHi);
      }
      candidate = _anyFiniteDouble(prng);
  }

  if (finiteLo.compareTo(candidate) <= 0 &&
      candidate.compareTo(finiteHi) <= 0) {
    return candidate;
  }
  if (openAbove && !openBelow) {
    return _clampFloat(finiteLo + candidate.abs(), finiteLo, finiteHi);
  }
  if (openBelow && !openAbove) {
    return _clampFloat(finiteHi - candidate.abs(), finiteLo, finiteHi);
  }
  return _between(prng, finiteLo, finiteHi);
}

/// A uniform double from [lo] to [hi], both finite.
double _between(Prng prng, double lo, double hi) {
  final u = prng.nextDouble();
  // Never overflows, unlike `lo + (hi - lo) * u`.
  return _clampFloat(lo * (1 - u) + hi * u, lo, hi);
}

/// [x] moved into [lo] to [hi], for results that rounding, or an overflow to
/// infinity, put just outside.
double _clampFloat(double x, double lo, double hi) {
  if (x.compareTo(lo) < 0) return lo;
  if (x.compareTo(hi) > 0) return hi;
  return x;
}

/// Scratch space for turning 64 random bits into a double.
final ByteData _bits = ByteData(8);

/// Any finite double, from 64 random bits.
///
/// An infinity or NaN means the exponent bits were all ones, 1 time in
/// 2,048, so it draws again.
double _anyFiniteDouble(Prng prng) {
  while (true) {
    _bits.setUint32(0, prng.nextUint32());
    _bits.setUint32(4, prng.nextUint32());
    final value = _bits.getFloat64(0);
    if (value.isFinite) return value;
  }
}

/// A random value for a boolean draw: `true` with probability [p].
///
/// [p] of 0 or less gives `false`, and 1 or more gives `true`, without
/// taking from the PRNG.
bool randomBoolean(Prng prng, double p) {
  if (p <= 0) return false;
  if (p >= 1) return true;
  return prng.nextDouble() < p;
}
