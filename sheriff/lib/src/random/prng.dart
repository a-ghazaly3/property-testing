/// sheriff's pseudo-random number generator (spec §3.1, design §3.2).
///
/// A seed gives the same sequence on the Dart VM, JS and wasm. On JS an `int`
/// is a double, exact only up to 2^53, and bitwise operators truncate to 32
/// bits. So every value here stays an unsigned 32-bit word, or below 2^53 when
/// two words are combined, and every operation is one whose result is the same
/// on all three platforms:
///
/// - after every `<<`, the result is masked with `& 0xFFFFFFFF`;
/// - right shifts use `>>>`, on values already in `[0, 2^32)`;
/// - two words are multiplied with [mul32], never with a plain `*`;
/// - nothing uses `dart:math`'s `Random` or `String.hashCode`.
///
/// `tool/prng_reference.py` is an independent Python implementation. The golden
/// vectors in `test/random/prng_test.dart` come from it.
library;

/// Masks an `int` to its low 32 bits, as an unsigned value.
const int _mask32 = 0xFFFFFFFF;

/// 2^32, the number of distinct [Prng.nextUint32] values.
const int _twoPow32 = 4294967296;

/// 2^53, the number of distinct values that [Prng.nextBelow53] combines from
/// two outputs.
const int _twoPow53 = 9007199254740992;

/// 2^26, the factor that puts the high 27 bits of one output above the 26
/// bits taken from the next.
const int _twoPow26 = 67108864;

/// Multiplies two unsigned 32-bit words and returns the product mod 2^32.
///
/// Works like JavaScript's `Math.imul`, but returns an unsigned result. A plain
/// `a * b` is exact on the VM and wasm, but on JS it is a double product that
/// loses its low bits once it passes 2^53. Here each word is split into 16-bit
/// halves, so every partial product stays below 2^33.
///
/// Both arguments must be in `[0, 2^32)`.
int mul32(int a, int b) {
  final aHigh = a >>> 16;
  final aLow = a & 0xFFFF;
  final bHigh = b >>> 16;
  final bLow = b & 0xFFFF;
  // aHigh * bHigh only affects bits 32 and up, so it drops out mod 2^32.
  final cross = (((aHigh * bLow + aLow * bHigh) & 0xFFFF) << 16) & _mask32;
  return (aLow * bLow + cross) & _mask32;
}

/// The 32-bit FNV-1a hash of [text], over its UTF-16 code units.
///
/// Starts from the offset basis `0x811C9DC5`. For each code unit `u` in
/// order, it sets `hash = (hash XOR u) * 0x01000193 mod 2^32`. Each 16-bit code
/// unit is XORed in whole, not byte by byte, so for ASCII text the result is
/// the standard FNV-1a hash of its bytes. A character outside the Basic
/// Multilingual Plane counts as its two surrogate code units.
///
/// The result is in `[0, 2^32)` and is the same on every platform, which
/// `String.hashCode` is not. [Prng.forProperty] uses it to give each property
/// its own stream.
int fnv1a32(String text) {
  var hash = 0x811C9DC5;
  for (var i = 0; i < text.length; i++) {
    hash = mul32(hash ^ text.codeUnitAt(i), 0x01000193);
  }
  return hash;
}

/// A xoshiro128** generator: four 32-bit words of state, period 2^128 - 1.
///
/// The output function and the state update follow the reference C code by
/// Blackman and Vigna, <https://prng.di.unimi.it/xoshiro128starstar.c>.
///
/// ## Seeding
///
/// A seed is any `int`. Only its low 32 bits count (`seed & 0xFFFFFFFF`), so
/// `-1` and `0xFFFFFFFF` give the same stream. Those 32 bits start a splitmix32
/// generator, and its first four outputs become the state words `s[0]` to
/// `s[3]`, in that order. One splitmix32 output, with every operation mod 2^32
/// and `>>>` an unsigned right shift:
///
/// ```text
/// z = z + 0x9E3779B9          (z starts as the seed's low 32 bits)
/// x = z
/// x = x ^ (x >>> 16)
/// x = x * 0x21F0AAAD
/// x = x ^ (x >>> 15)
/// x = x * 0x735A2D97
/// x = x ^ (x >>> 15)
/// output x
/// ```
///
/// `0x9E3779B9` is 2^32 divided by the golden ratio, rounded down. The mixer
/// is the two-round hash `[16 21f0aaad 15 735a2d97 15]` from
/// <https://github.com/skeeto/hash-prospector>. Each step of the mixer is a
/// bijection on 32-bit words, and the four `z` values are distinct, so at most
/// one state word is zero and the state is never all zero, which xoshiro
/// requires.
///
/// ## Not for security
///
/// This generator is fast and reproducible, not cryptographically secure.
final class Prng {
  /// A generator seeded from the low 32 bits of [seed], as described in the
  /// class documentation.
  factory Prng(int seed) {
    var z = seed & _mask32;
    int splitmix32() {
      z = (z + 0x9E3779B9) & _mask32;
      var x = z;
      x ^= x >>> 16;
      x = mul32(x, 0x21F0AAAD);
      x ^= x >>> 15;
      x = mul32(x, 0x735A2D97);
      x ^= x >>> 15;
      return x;
    }

    // Dart evaluates arguments left to right: s[0] first.
    return Prng._(splitmix32(), splitmix32(), splitmix32(), splitmix32());
  }

  Prng._(this._s0, this._s1, this._s2, this._s3);

  /// The generator for the property named [description] under [seed]:
  /// `Prng(seed ^ fnv1a32(description))` (spec §3.1).
  ///
  /// Each property in a run gets its own stream from the same seed, so adding
  /// or reordering properties doesn't change the cases another property sees.
  factory Prng.forProperty(int seed, String description) =>
      Prng(seed ^ fnv1a32(description));

  // The state words s[0] to s[3], each in `[0, 2^32)`.
  int _s0;
  int _s1;
  int _s2;
  int _s3;

  /// The next output: a uniform integer in `[0, 2^32)`.
  ///
  /// This is the reference `next()` of xoshiro128**: the result is
  /// `rotl(s[1] * 5, 7) * 9`, and the state then advances by one step.
  int nextUint32() {
    final result = mul32(_rotl(mul32(_s1, 5), 7), 9);
    final t = (_s1 << 9) & _mask32;
    _s2 ^= _s0;
    _s3 ^= _s1;
    _s1 ^= _s2;
    _s0 ^= _s3;
    _s2 ^= t;
    _s3 = _rotl(_s3, 11);
    return result;
  }

  /// A uniform double in `[0, 1)`, a multiple of 2^-53.
  ///
  /// Takes two outputs, `a` then `b`, and returns
  /// `((a >>> 5) * 2^26 + (b >>> 6)) / 2^53`: the high 27 bits of `a` above
  /// the high 26 bits of `b`.
  double nextDouble() => _next53() / _twoPow53;

  /// A uniform integer in `[0, n)`, for 1 <= [n] <= 2^32.
  ///
  /// Uses rejection sampling, so there is no modulo bias. Let
  /// `limit = 2^32 - (2^32 mod n)`, the largest multiple of `n` that is at
  /// most 2^32. Take outputs until one, `x`, is below `limit`, and return
  /// `x mod n`. Each output is rejected with probability below 1/2, and never
  /// when [n] is a power of two. Every call takes at least one output, even
  /// when [n] is 1.
  ///
  /// Throws a [RangeError] if [n] is outside `[1, 2^32]`.
  int nextBelow(int n) {
    if (n < 1 || n > _twoPow32) {
      throw RangeError.range(n, 1, _twoPow32, 'n');
    }
    final limit = _twoPow32 - _twoPow32 % n;
    while (true) {
      final x = nextUint32();
      if (x < limit) return x % n;
    }
  }

  /// A uniform integer in `[0, n)`, for 1 <= [n] <= 2^53.
  ///
  /// Works like [nextBelow], but each candidate is a 53-bit value built from
  /// two outputs exactly as in [nextDouble]: `(a >>> 5) * 2^26 + (b >>> 6)`.
  /// With `limit = 2^53 - (2^53 mod n)`, it takes candidates until one is
  /// below `limit` and returns it mod [n]. Every attempt takes two outputs,
  /// even when [n] is small. 2^53 is the most a JS `int` holds exactly.
  ///
  /// Throws a [RangeError] if [n] is outside `[1, 2^53]`.
  int nextBelow53(int n) {
    if (n < 1 || n > _twoPow53) {
      throw RangeError.range(n, 1, _twoPow53, 'n');
    }
    final limit = _twoPow53 - _twoPow53 % n;
    while (true) {
      final v = _next53();
      if (v < limit) return v % n;
    }
  }

  /// A uniform integer in `[0, 2^53)` from the next two outputs.
  ///
  /// The largest intermediate value is below 2^53, so this is exact on JS.
  int _next53() {
    final a = nextUint32();
    final b = nextUint32();
    return (a >>> 5) * _twoPow26 + (b >>> 6);
  }

  /// Rotates the 32-bit word [x] left by [k] bits, for 0 < [k] < 32.
  static int _rotl(int x, int k) => ((x << k) & _mask32) | (x >>> (32 - k));
}
