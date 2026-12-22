# Property patterns

One short example per pattern. Each `deputy scan` candidate names one of these patterns:
`round-trip`, `idempotence`, `ordering`, `equality`, `commutativity`, `model-based` or
`invariant`. The oracle and metamorphic patterns fit when scan says `invariant` and you know
more about the code.

Each example is a complete test file that passes. The code under test sits at the bottom of the
file only so that the example runs; in a real package it lives in `lib/`, and the test imports it.

For a longer, commented test file per pattern, see [examples/README.md](examples/README.md).
Those files put the code under test at the top, so they read top to bottom, and the README shows
what a failure report looks like and what to do next.

| Pattern | The law | Fits |
|---|---|---|
| [Round trip](#round-trip) | `decode(encode(x)) == x` | `encode`/`decode`, `toJson`/`fromJson`, `format`/`parse` |
| [Oracle](#oracle) | `fast(x) == obvious(x)` | an optimised version of something simple |
| [Invariant](#invariant) | `check(f(x))` always holds | any pure function |
| [Idempotence](#idempotence) | `f(f(x)) == f(x)` | `normalize`, `sanitize`, `trim`, `dedupe`, `sort` |
| [Ordering](#ordering) | `compareTo` is a total order | `Comparable`, comparators |
| [Equality](#equality) | `a == b` implies `a.hashCode == b.hashCode` | `==` overrides |
| [Commutativity](#commutativity) | `f(a, b) == f(b, a)` | `add`, `merge`, `union`, `combine`, `max`, `min` |
| [Metamorphic](#metamorphic) | `f(change(x))` relates to `f(x)` | no oracle, but a known relation between inputs |
| [Expected errors](#expected-errors) | invalid input throws the documented error | documented `throws` |
| [Model-based](#model-based) | the SUT matches a model after every step | a class whose methods change its state |

## Round trip

Draw the value, not its encoding, so every value the encoder accepts is covered.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

// Channels are 0–255, as Rgb documents, so the generator draws exactly that.
final colors = composite((t) => Rgb(
      t.draw(integers(min: 0, max: 255), label: 'r'),
      t.draw(integers(min: 0, max: 255), label: 'g'),
      t.draw(integers(min: 0, max: 255), label: 'b'),
    ));

void main() {
  group('Rgb', () {
    property('fromHex undoes toHex', (t) {
      final color = t.draw(colors, label: 'color');
      expect(Rgb.fromHex(color.toHex()), color);
    });
  });
}

// The code under test.
final class Rgb {
  const Rgb(this.r, this.g, this.b);
  final int r;
  final int g;
  final int b;

  String toHex() =>
      '#${[r, g, b].map((c) => c.toRadixString(16).padLeft(2, '0')).join()}';

  static Rgb fromHex(String hex) => Rgb(
        int.parse(hex.substring(1, 3), radix: 16),
        int.parse(hex.substring(3, 5), radix: 16),
        int.parse(hex.substring(5, 7), radix: 16),
      );

  @override
  bool operator ==(Object other) =>
      other is Rgb && other.r == r && other.g == g && other.b == b;

  @override
  int get hashCode => Object.hash(r, g, b);

  @override
  String toString() => 'Rgb($r, $g, $b)';
}
```

## Oracle

Compare the code with a slower implementation that is obviously right, often one from the SDK.
Small ranges make interesting cases (here: `x` in the list) common.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

final sortedLists =
    lists(integers(min: -20, max: 20)).map((xs) => xs..sort());

void main() {
  group('containsSorted', () {
    forAll2('agrees with List.contains', sortedLists, integers(min: -20, max: 20),
        (xs, x) {
      expect(containsSorted(xs, x), xs.contains(x));
    }, labels: ['xs', 'x']);
  });
}

// The code under test: binary search.
bool containsSorted(List<int> sorted, int x) {
  var lo = 0;
  var hi = sorted.length - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (sorted[mid] == x) return true;
    if (sorted[mid] < x) {
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return false;
}
```

## Invariant

Something that always holds of the result, whatever the input. Check several facts in one
property when they describe the same result.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  group('chunk', () {
    forAll2('chunks are 1 to size long, and lose nothing', lists(integers()),
        integers(min: 1, max: 10), (xs, size) {
      final chunks = chunk(xs, size);
      for (final c in chunks) {
        expect(c.length, inInclusiveRange(1, size));
      }
      expect(chunks.expand((c) => c).toList(), xs);
    }, labels: ['xs', 'size']);
  });
}

// The code under test. size must be at least 1.
List<List<T>> chunk<T>(List<T> xs, int size) => [
      for (var i = 0; i < xs.length; i += size)
        xs.sublist(i, i + size > xs.length ? xs.length : i + size),
    ];
```

## Idempotence

Applying the function twice gives the same as once. Pair it with an invariant on the result.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  group('slugify', () {
    forAll1('slugifying twice is slugifying once', strings(), (s) {
      expect(slugify(slugify(s)), slugify(s));
    }, labels: ['s']);

    forAll1('a slug has only a-z, 0-9 and single dashes', strings(), (s) {
      expect(slugify(s), matches(RegExp(r'^([a-z0-9]+(-[a-z0-9]+)*)?$')));
    }, labels: ['s']);
  });
}

// The code under test.
String slugify(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[^a-z0-9]+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '');
```

## Ordering

`compareTo` must be a total order: antisymmetric, transitive, and consistent with `==`. Sorting
with it, then checking every neighbouring pair, covers transitivity without an `assume`.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

final versions = composite((t) => Version(
      t.draw(integers(min: 0, max: 3), label: 'major'),
      t.draw(integers(min: 0, max: 3), label: 'minor'),
    ));

void main() {
  group('Version.compareTo', () {
    forAll2('is antisymmetric', versions, versions, (a, b) {
      expect(a.compareTo(b).sign, -b.compareTo(a).sign);
    }, labels: ['a', 'b']);

    forAll1('sorting puts every pair in order', lists(versions), (vs) {
      final sorted = [...vs]..sort();
      for (var i = 0; i + 1 < sorted.length; i++) {
        expect(sorted[i].compareTo(sorted[i + 1]), lessThanOrEqualTo(0));
      }
    }, labels: ['vs']);

    forAll2('compares equal exactly when ==', versions, versions, (a, b) {
      expect(a.compareTo(b) == 0, a == b);
    }, labels: ['a', 'b']);
  });
}

// The code under test.
final class Version implements Comparable<Version> {
  const Version(this.major, this.minor);
  final int major;
  final int minor;

  @override
  int compareTo(Version other) => major != other.major
      ? major.compareTo(other.major)
      : minor.compareTo(other.minor);

  @override
  bool operator ==(Object other) =>
      other is Version && other.major == major && other.minor == minor;

  @override
  int get hashCode => Object.hash(major, minor);

  @override
  String toString() => '$major.$minor';
}
```

## Equality

Equal values must have equal hash codes. Draw from a small space, so two draws are often equal.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

final money = composite((t) => Money(
      t.draw(integers(min: 0, max: 3), label: 'cents'),
      t.draw(sampled(['EUR', 'USD']), label: 'currency'),
    ));

void main() {
  group('Money ==', () {
    forAll2('equal values have equal hash codes', money, money, (a, b) {
      if (a == b) expect(a.hashCode, b.hashCode);
    }, labels: ['a', 'b']);

    forAll1('is reflexive', money, (a) {
      expect(a == a, isTrue);
    }, labels: ['a']);
  });
}

// The code under test.
final class Money {
  const Money(this.cents, this.currency);
  final int cents;
  final String currency;

  @override
  bool operator ==(Object other) =>
      other is Money && other.cents == cents && other.currency == currency;

  @override
  int get hashCode => Object.hash(cents, currency);

  @override
  String toString() => '$cents $currency';
}
```

## Commutativity

The order of the arguments doesn't matter. Associativity often comes with it.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

// Three possible keys, so at most three entries: see sets and maps in api.md.
final tallies =
    maps(sampled(['a', 'b', 'c']), integers(min: 0, max: 100), maxLength: 3);

void main() {
  group('mergeTallies', () {
    forAll2('is commutative', tallies, tallies, (x, y) {
      expect(mergeTallies(x, y), mergeTallies(y, x));
    }, labels: ['x', 'y']);

    forAll3('is associative', tallies, tallies, tallies, (x, y, z) {
      expect(mergeTallies(mergeTallies(x, y), z),
          mergeTallies(x, mergeTallies(y, z)));
    }, labels: ['x', 'y', 'z']);
  });
}

// The code under test.
Map<String, int> mergeTallies(Map<String, int> a, Map<String, int> b) => {
      ...a,
      for (final MapEntry(:key, :value) in b.entries)
        key: (a[key] ?? 0) + value,
    };
```

## Metamorphic

When there's no oracle, change the input in a way whose effect on the output you know.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

// Spaces are common in this alphabet, so word boundaries come up often.
final texts = strings(alphabet: 'ab ', maxLength: 12);

void main() {
  group('countWords', () {
    forAll2('joining with a space adds the counts', texts, texts, (a, b) {
      expect(countWords('$a $b'), countWords(a) + countWords(b));
    }, labels: ['a', 'b']);

    forAll1('extra spaces change nothing', texts, (s) {
      expect(countWords('  ${s.replaceAll(' ', '   ')} '), countWords(s));
    }, labels: ['s']);
  });
}

// The code under test.
int countWords(String s) =>
    s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
```

## Expected errors

When the code documents an error for some inputs, check that it throws exactly then. Draw the
invalid inputs directly instead of filtering valid ones out.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  group('percentOf', () {
    forAll2('a negative percent throws ArgumentError',
        integers(min: -1000, max: -1), integers(min: 0, max: 1000), (p, n) {
      expect(() => percentOf(p, n), throwsArgumentError);
    }, labels: ['percent', 'n']);

    forAll2('0 to 100 percent stays within 0 and n', integers(min: 0, max: 100),
        integers(min: 0, max: 1000), (p, n) {
      expect(percentOf(p, n), inInclusiveRange(0, n));
    }, labels: ['percent', 'n']);
  });
}

// The code under test. Throws an ArgumentError when percent is negative.
int percentOf(int percent, int n) {
  if (percent < 0) throw ArgumentError.value(percent, 'percent');
  return n * percent ~/ 100;
}
```

## Model-based

A class whose methods change its state gets a behaviour: a model that is a plain, obviously
correct version of that state, and one action per method. See the stateful section of
[api.md](api.md) for pools, which pass ids and keys from one action to later ones.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

final class QueueModel {
  final items = <String>[];
  String? taken;
}

final class TicketQueueBehaviour extends Behaviour<QueueModel, TicketQueue> {
  @override
  Harness<TicketQueue> get harness => Harness(create: TicketQueue.new);

  @override
  QueueModel initial() => QueueModel();

  @override
  List<Action<QueueModel, TicketQueue>> get actions => [
        action('join',
            args: (t) => t.draw(strings(alphabet: 'abc', maxLength: 3),
                label: 'name'),
            run: (sut, name) => sut.join(name),
            update: (model, name) => model.items.add(name)),
        action('serve',
            precondition: (model) => model.items.isNotEmpty,
            run: (sut, _) => sut.serve(),
            update: (model, _) => model.taken = model.items.removeAt(0),
            postcondition: (model, _, served) => expect(served, model.taken)),
      ];

  @override
  List<Invariant<QueueModel, TicketQueue>> get properties => [
        Invariant('waiting matches the model',
            (model, sut) => expect(sut.waiting, model.items.length)),
      ];
}

void main() {
  stateful('TicketQueue serves in arrival order', TicketQueueBehaviour());
}

// The code under test.
final class TicketQueue {
  final _names = <String>[];
  int get waiting => _names.length;
  void join(String name) => _names.add(name);
  String serve() => _names.removeAt(0);
}
```
