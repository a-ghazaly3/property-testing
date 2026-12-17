// The golden vectors at the bottom of this file come from
// tool/prng_reference.py, an independent Python implementation, never from
// the Dart code. CI runs this file on the VM, on Chrome (JS) and on Chrome
// (wasm), so all three must give exactly these values (spec §3.1, §8).
import 'package:sheriff/src/random/prng.dart';
import 'package:test/test.dart';

const twoPow32 = 4294967296;
const twoPow53 = 9007199254740992;

List<int> uint32s(Prng prng, int count) =>
    [for (var i = 0; i < count; i++) prng.nextUint32()];

void main() {
  group('nextUint32 matches the reference', () {
    test('seed 0', () => expect(uint32s(Prng(0), 8), uint32Seed0));
    test('seed 1', () => expect(uint32s(Prng(1), 8), uint32Seed1));
    test('seed 0xDEADBEEF', () {
      expect(uint32s(Prng(0xDEADBEEF), 8), uint32SeedDeadbeef);
    });

    test('over 100,000 outputs', () {
      final prng = Prng(0xDEADBEEF);
      var folded = 0;
      for (var i = 0; i < 100000; i++) {
        folded ^= prng.nextUint32();
      }
      expect(folded, longRunDeadbeef.xor);
      expect(prng.nextUint32(), longRunDeadbeef.next);
    });

    test('every output is an unsigned 32-bit word', () {
      final prng = Prng(7);
      for (var i = 0; i < 10000; i++) {
        final x = prng.nextUint32();
        expect(x >= 0 && x < twoPow32, isTrue, reason: 'output $i is $x');
      }
    });
  });

  group('seeding', () {
    test('only the low 32 bits of the seed count', () {
      expect(uint32s(Prng(-1), 8), uint32s(Prng(0xFFFFFFFF), 8));
      expect(uint32s(Prng(twoPow32 + 1), 8), uint32Seed1);
      expect(uint32s(Prng(0x7DEADBEEF), 8), uint32SeedDeadbeef);
    });

    test('forProperty XORs the seed with fnv1a32 of the description', () {
      const description = 'xs reversed twice is xs';
      expect(uint32s(Prng.forProperty(0xDEADBEEF, description), 4),
          uint32ForProperty);
      expect(uint32s(Prng.forProperty(0xDEADBEEF, description), 4),
          uint32s(Prng(0xDEADBEEF ^ fnv1a32(description)), 4));
    });
  });

  group('nextDouble', () {
    test('matches the reference', () {
      final prng = Prng(0xDEADBEEF);
      expect([for (var i = 0; i < 4; i++) prng.nextDouble()], doublesDeadbeef);
    });

    test('is a multiple of 2^-53 in [0, 1)', () {
      final prng = Prng(3);
      for (var i = 0; i < 10000; i++) {
        final d = prng.nextDouble();
        expect(d >= 0 && d < 1, isTrue, reason: 'draw $i is $d');
        final scaled = d * twoPow53;
        expect(scaled, scaled.truncateToDouble(), reason: 'draw $i is $d');
      }
    });

    test('uses the same 53 bits as nextBelow53(2^53)', () {
      final doubles = Prng(0xDEADBEEF);
      final ints = Prng(0xDEADBEEF);
      for (var i = 0; i < 1000; i++) {
        expect(doubles.nextDouble(), ints.nextBelow53(twoPow53) / twoPow53);
      }
    });
  });

  group('bounded draws match the reference', () {
    for (final draw in boundedDraws) {
      test('${draw.method}(${draw.n})', () {
        final prng = Prng(42);
        final next = draw.method == 'nextBelow'
            ? () => prng.nextBelow(draw.n)
            : () => prng.nextBelow53(draw.n);
        expect([for (final _ in draw.values) next()], draw.values);
        // The next raw output shows how many outputs the draws consumed,
        // rejected ones included.
        expect(prng.nextUint32(), draw.next);
      });
    }

    test('the goldens include rejected outputs for both methods', () {
      for (final method in ['nextBelow', 'nextBelow53']) {
        expect(boundedDraws.any((d) => d.method == method && d.rejected > 0),
            isTrue,
            reason: method);
      }
    });
  });

  group('nextBelow', () {
    test('nextBelow(3) stays in range and hits every value', () {
      final prng = Prng(0xDEADBEEF);
      final counts = List.filled(3, 0);
      for (var i = 0; i < 3000; i++) {
        counts[prng.nextBelow(3)]++;
      }
      // Expected 1000 each; 850 is more than 5 standard deviations away.
      for (final count in counts) {
        expect(count, greaterThan(850));
      }
    });

    test('nextBelow(2^31 + 1) stays in range when half the outputs reject', () {
      final prng = Prng(5);
      var high = 0;
      for (var i = 0; i < 2000; i++) {
        final x = prng.nextBelow(0x80000001);
        expect(x >= 0 && x <= 0x80000000, isTrue, reason: 'draw $i is $x');
        if (x >= 0x40000000) high++;
      }
      // About half the draws land in the upper half of the range.
      expect(high, inInclusiveRange(800, 1200));
    });

    test('nextBelow(1) is 0 and takes one output', () {
      final prng = Prng(0);
      expect(prng.nextBelow(1), 0);
      expect(prng.nextUint32(), uint32Seed0[1]);
    });

    test('nextBelow(2^32) returns the outputs unchanged', () {
      final prng = Prng(0);
      expect(
          [for (var i = 0; i < 8; i++) prng.nextBelow(twoPow32)], uint32Seed0);
    });

    test('rejects n outside [1, 2^32]', () {
      final prng = Prng(0);
      for (final n in [0, -1, twoPow32 + 1, twoPow53]) {
        expect(() => prng.nextBelow(n), throwsRangeError, reason: 'n = $n');
      }
    });
  });

  group('nextBelow53', () {
    test('nextBelow53(3) stays in range and hits every value', () {
      final prng = Prng(0xDEADBEEF);
      final counts = List.filled(3, 0);
      for (var i = 0; i < 3000; i++) {
        counts[prng.nextBelow53(3)]++;
      }
      for (final count in counts) {
        expect(count, greaterThan(850));
      }
    });

    test('nextBelow53(2^52 + 1) stays in range when half reject', () {
      final prng = Prng(5);
      const n = 4503599627370497;
      for (var i = 0; i < 2000; i++) {
        final x = prng.nextBelow53(n);
        expect(x >= 0 && x < n, isTrue, reason: 'draw $i is $x');
      }
    });

    test('nextBelow53(1) is 0 and takes two outputs', () {
      final prng = Prng(0);
      expect(prng.nextBelow53(1), 0);
      expect(prng.nextUint32(), uint32Seed0[2]);
    });

    test('nextBelow53(2^53) matches the reference', () {
      final prng = Prng(0xDEADBEEF);
      expect([for (var i = 0; i < 4; i++) prng.nextBelow53(twoPow53)],
          below53FullDeadbeef);
    });

    test('rejects n outside [1, 2^53]', () {
      final prng = Prng(0);
      for (final n in [0, -1, twoPow53 * 2]) {
        expect(() => prng.nextBelow53(n), throwsRangeError, reason: 'n = $n');
      }
    });
  });

  test('fnv1a32 matches the reference', () {
    fnv1a32Vectors.forEach((text, hash) {
      expect(fnv1a32(text), hash, reason: text);
    });
  });

  test('mul32 matches exact products mod 2^32', () {
    for (final (a, b, product) in mul32Vectors) {
      expect(mul32(a, b), product, reason: '$a * $b');
      expect(mul32(b, a), product, reason: '$b * $a');
    }
  });
}

// BEGIN GOLDENS: generated by tool/prng_reference.py. Do not edit.

// Prng(0x00000000): the first 8 nextUint32() values.
const uint32Seed0 = [
  0x6AB03720,
  0x02AE349E,
  0x96495024,
  0xE5671339,
  0x43D97292,
  0x2CA867B9,
  0x71383CFE,
  0x76EC2C7F,
];

// Prng(0x00000001): the first 8 nextUint32() values.
const uint32Seed1 = [
  0x177119D4,
  0x81962DE5,
  0xE3609AB3,
  0x7CBCC17A,
  0x6F2C548E,
  0x81E3835F,
  0xBF2CF5BE,
  0xAA5F01AD,
];

// Prng(0xDEADBEEF): the first 8 nextUint32() values.
const uint32SeedDeadbeef = [
  0xE5076515,
  0x34691D44,
  0xDC3818F8,
  0xA62DF8AA,
  0x37AE13B7,
  0x29E51BD9,
  0xCBF9D062,
  0x0A13FC11,
];

// Prng(0xDEADBEEF): the first 4 nextDouble() values.
const doublesDeadbeef = [
  0.8946440831179091,
  0.8602309796895009,
  0.21749995025733238,
  0.7967806088877278,
];

// Prng(0xDEADBEEF): the first 4 nextBelow53(2^53) values.
const below53FullDeadbeef = [
  8058237518718069,
  7748271839164386,
  1959065389864047,
  7176761706565616,
];

// Bounded draws from a fresh Prng(42): n, the values, the next
// nextUint32() after them, and how many outputs were rejected.
const boundedDraws = [
  (
    method: 'nextBelow',
    n: 3,
    values: [2, 2, 0, 0, 0, 2, 2, 2, 1, 2, 0, 1, 0, 0, 2, 1],
    next: 0x6C48E38D,
    rejected: 0,
  ),
  (
    method: 'nextBelow',
    n: 1000,
    values: [221, 732, 526, 633, 756, 677, 64, 476],
    next: 0x92AA4BFF,
    rejected: 0,
  ),
  (
    method: 'nextBelow',
    n: 0x80000001,
    values: [
      660444221,
      77672526,
      910233633,
      1891482476,
      1235700567,
      1302851675,
      1816716173,
      1605389910,
      1329528888,
      1818053963,
      1178798507,
      1740196647,
      907679367,
      147453293,
      588236482,
      1789506069,
    ],
    next: 0xFDD4FD0F,
    rejected: 14,
  ),
  (
    method: 'nextBelow',
    n: 0xFFFFFFFF,
    values: [
      660444221,
      3652823732,
      77672526,
      910233633,
      2297337756,
      3786072677,
      3123505064,
      1891482476,
    ],
    next: 0x92AA4BFF,
    rejected: 0,
  ),
  (
    method: 'nextBelow53',
    n: 6,
    values: [4, 2, 5, 3, 1, 1, 3, 5],
    next: 0x6C48E38D,
    rejected: 0,
  ),
  (
    method: 'nextBelow53',
    n: 1000000000000007,
    values: [
      385051915216547,
      162891078108224,
      817866470108013,
      550464904754883,
      160323736301172,
      591451907591445,
      660147028200046,
      732277985824669,
    ],
    next: 0x6C48E38D,
    rejected: 0,
  ),
  (
    method: 'nextBelow53',
    n: 4503599627370497,
    values: [
      1385051915216554,
      162891078108224,
      2591451907591459,
      2732277985824683,
      3809929953460537,
      3812735499963430,
      3649456905912800,
      1903541587486677,
      1233621338465992,
      2554845154282792,
      2952000099768529,
      4088629282935432,
      1182762695315587,
      1489827546416130,
      2230000937134154,
      1276563707445326,
    ],
    next: 0x2A9DE243,
    rejected: 11,
  ),
];

// fnv1a32 over UTF-16 code units.
const fnv1a32Vectors = {
  '': 0x811C9DC5,
  'a': 0xE40C292C,
  'foobar': 0xBF9CF968,
  'xs reversed twice is xs': 0x8A94B5E7,
  'caf\u{E9} \u{1F600}': 0xF1B38D91,
  '\u{3A9} \u{2248} \u{F8}': 0xDFDEC554,
};

// Prng(0xDEADBEEF): the XOR of the first 100,000 nextUint32() values,
// then the 100,001st.
const longRunDeadbeef = (xor: 0x7C8A01EB, next: 0x3FE7F9F7);

// mul32: (a, b, a * b mod 2^32).
const mul32Vectors = [
  (0xFFFFFFFF, 0xFFFFFFFF, 0x00000001),
  (0x12345678, 0x9ABCDEF0, 0x242D2080),
  (0xDEADBEEF, 0x01000193, 0x7A83923D),
  (0x80000000, 0x00000002, 0x00000000),
  (0x0000FFFF, 0x00010001, 0xFFFFFFFF),
  (0x9E3779B9, 0x21F0AAAD, 0xB8C21C05),
  (0x00000000, 0xFFFFFFFF, 0x00000000),
];

// Prng.forProperty(0xDEADBEEF, 'xs reversed twice is xs'):
// the first 4 nextUint32() values.
const uint32ForProperty = [0x4F99D883, 0xCBE34FA4, 0x1A876586, 0x880F2DDF];

// END GOLDENS
