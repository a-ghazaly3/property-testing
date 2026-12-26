# sheriff API sheet

Everything `package:sheriff/sheriff.dart` exports, and nothing else. If a name isn't on this
sheet, sheriff doesn't export it: don't guess one.

Every Dart block on this sheet is a complete test file, and sheriff's CI runs each one
(`sheriff/test/skills/skill_examples_test.dart`), so they compile and pass against this version.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart'; // in a Flutter package: package:flutter_test/flutter_test.dart

void main() {
  property('reverse twice is identity', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    expect(xs.reversed.toList().reversed.toList(), xs);
  });
}
```

## Declaring properties

Each one declares a `package:test` test. Call them at the top level of `main` or inside a
`group`, never inside another property or test.

- `property(String description, FutureOr<void> Function(TestCase t) body, {Settings? settings, String? reproduce, String? testOn, Timeout? timeout, Object? skip, Object? tags, Map<String, dynamic>? onPlatform})`:
  the general form. The body draws its inputs through `t` and fails by throwing, usually
  through `expect`.
- `forAll1<A>(String description, Generator<A> a, FutureOr<void> Function(A a) body, {List<String>? labels, …})`:
  one generator per input, the inputs passed typed to the body. `labels:` names them in the
  report (otherwise `arg1`, `arg2`, …). Takes every named parameter of `property` too.
- `forAll2<A, B>`, `forAll3<A, B, C>`, `forAll4<A, B, C, D>`: the same with 2, 3 or 4
  generators. `labels:` must have one label per generator.

The body may be `async`. Await everything inside it.

Explicit examples run before any random case, every time: `forAll1`–`forAll4` take
`examples:` as values or records of the inputs (`examples: [(0, ''), (-1, 'x')]`), and
`property` and `checkProperty` take maps from label to value (`examples: [{'amount': 'NaN'}]`).
Give a value for every top-level draw. A failing example is reported as it is, unshrunk. Use them
for the inputs someone already knows are risky, so they're checked on every run.

- `Future<void> checkProperty(String description, FutureOr<void> Function(TestCase t) body, {Settings? settings, String? reproduce})`:
  runs a property inside the test that calls it, with the same phases, shrinking and failures as
  `property`. Use it where `property` can't declare the test, above all inside Flutter's
  `testWidgets`, so the body can use `tester`:
  `testWidgets('…', (tester) async { await checkProperty('…', (t) async { … await tester.pumpWidget(…); … }); });`.
  Always `await` it. Never call it inside a property body.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  group('List.sort', () {
    property('sorting keeps the length', (t) {
      final xs = t.draw(lists(integers()), label: 'xs');
      expect(([...xs]..sort()).length, xs.length);
    });

    forAll1('sorting twice is sorting once', lists(integers()), (xs) {
      final once = [...xs]..sort();
      expect([...once]..sort(), once);
    }, labels: ['xs']);

    forAll2('max of two is one of them', integers(), integers(), (a, b) {
      final m = a > b ? a : b;
      expect(m == a || m == b, isTrue);
    }, labels: ['a', 'b'], examples: [(0, 0), (-1, 1)]);

    forAll3('addition is associative', integers(min: -1000, max: 1000),
        integers(min: -1000, max: 1000), integers(min: -1000, max: 1000),
        (a, b, c) {
      expect((a + b) + c, a + (b + c));
    }, labels: ['a', 'b', 'c']);

    test('checkProperty runs a property inside a test', () async {
      await checkProperty('abs is never negative', (t) {
        final n = t.draw(integers(min: -1000, max: 1000), label: 'n');
        expect(n.abs(), greaterThanOrEqualTo(0));
      });
    });

    forAll4('substring stays inside the string', strings(),
        integers(min: 0, max: 10), integers(min: 0, max: 10), booleans(),
        (s, i, j, fromStart) async {
      final start = fromStart ? 0 : (i < j ? i : j).clamp(0, s.length);
      final end = (i < j ? j : i).clamp(start, s.length);
      final part = await Future.value(s.substring(start, end));
      expect(s.contains(part), isTrue);
    }, labels: ['s', 'i', 'j', 'fromStart']);
  });
}
```

## Laws

- `law1<A>(String description, Generator<A> a, bool Function(A a) body, {…})`, and `law2`–`law4`:
  a property whose body **returns** its condition. A law runs like `forAll1`–`forAll4` and takes
  the same named arguments; it fails with "law returned false" and a shrunk counterexample.
  Write it in the restricted style `deputy prove` can translate: zero or more `assume(…);` lines,
  then `final` locals, then `return <condition>;`.
- `void assume(bool condition)`: the top-level `assume`, for law bodies, which have no `t`. It
  rejects the case like `t.assume`. Outside a property it throws a `StateError`.

```dart
import 'package:sheriff/sheriff.dart';

void main() {
  law1('clamping stays in range', integers(), (n) {
    final clamped = n.clamp(0, 100);
    return 0 <= clamped && clamped <= 100;
  }, labels: ['n']);

  law2('integer division undoes multiplication', integers(min: -1000, max: 1000),
      integers(min: -1000, max: 1000), (a, b) {
    assume(b != 0);
    final product = a * b;
    return product ~/ b == a;
  }, labels: ['a', 'b']);
}
```

## `TestCase`

The `t` a property body gets. sheriff creates it; you only call it.

- `T draw<T>(Generator<T> generator, {String? label})`: draws one value. The label names it in
  the report (`xs = [3, 1]`). Unlabelled draws show up as `draw 1`, `draw 2`. Label every draw.
- `void assume(bool condition)`: rejects the case when `condition` is false. Rejected cases
  don't count toward `runs` and aren't failures. Too many rejections fail the health check.
  It's a method on `t`: there's no top-level `assume` in this version.
- `void note(String message)`: adds `message` to the failure report, if this case is the one
  reported. Use it for values the report doesn't show by itself, such as an intermediate result.
  The report lists each note after the drawn values, as `  note: <message>`.
- `void collect(Object? value, {String label = 'collect'})`: counts each distinct `value` (by
  `toString()`) under `label`, to show how the cases are spread.
- `void classify(bool condition, String label)`: counts the cases in which `condition` held.
- `void cover(double percent, bool condition, String label)`: asks that `condition` holds in at
  least `percent` percent (0 to 100) of the valid cases. When fewer do, the property fails its
  health check: the generators didn't make the cases the law needs. Ask for well below what
  the generators usually give, since the share varies with the seed.

- `void target(double score, {String label = 'target'})`: asks sheriff to make `score` as high as
  it can. After the random cases, the target phase changes the best case a little at a time and
  keeps changes that raise the score, to reach inputs random cases rarely do: the largest total,
  the longest queue. The score must be finite.

`collect`, `classify` and `cover` never change which cases are drawn. A passing property prints
their counts only with `Verbosity.verbose`; the `SHERIFF/1` record always carries them, under
`statistics`.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  property('the first element is the smallest after sorting', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    t.assume(xs.isNotEmpty); // better: lists(integers(), minLength: 1)
    final sorted = [...xs]..sort();
    t.note('sorted = $sorted'); // shown only if this case fails
    expect(sorted.first, xs.reduce((a, b) => a < b ? a : b));
  });

  property('a word and its reverse have the same length', (t) {
    final word = t.draw(strings(alphabet: 'ab', maxLength: 6), label: 'word');
    final flag = t.draw(booleans(), label: 'flag');
    t.collect(word.length, label: 'length');
    t.classify(word.isEmpty, 'empty');
    t.cover(10, flag, 'flag is true'); // about half the cases: 10 is safe
    t.target(word.length.toDouble(), label: 'length'); // seek long words
    expect(word.split('').reversed.join().length, word.length);
  });
}
```

## `Settings`, `Phase`, `Verbosity`

- `const Settings({int runs = 100, int? seed, int maxShrinks = 500, int maxSteps = 50, List<Phase> phases = Phase.values, Verbosity verbosity = Verbosity.normal, Duration? deadline, bool? database})`:
  pass as `settings:` to any property. `runs` counts valid cases. `maxSteps` is the most steps
  in one `stateful` case (at least 1); other properties ignore it. `deadline` fails a case whose
  body takes longer. `database` turns the failure database on or off; `null` (the default) means
  on, on the VM, unless `SHERIFF_DB=off`. With it on, a failure is saved under
  `.dart_tool/sheriff/database/` and replayed first on the next run, until it passes.
- `enum Phase { reproduce, explicit, reuse, exhaust, generate, target, shrink }`: always run in
  this order. `explicit` runs the `examples:`, `reuse` the database's saved failures, `exhaust`
  only with `exhaustive:`, and `target` only when a case called `t.target`.
- `enum Verbosity { quiet, normal, verbose }`: `normal` prints nothing for a passing property.
- Environment overrides, on the VM only: `SHERIFF_SEED` (hex), `SHERIFF_RUNS`,
  `SHERIFF_REPORT=json` (one `SHERIFF/1 {…}` line per property), and `SHERIFF_DB` (`off`, or a
  directory for the failure database). Under `flutter test`, pass the
  same names as `--dart-define=NAME=value`.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  property('reverse twice is identity', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    expect(xs.reversed.toList().reversed.toList(), xs);
  },
      settings: const Settings(
        runs: 500,
        seed: 0x2a,
        phases: [Phase.generate, Phase.shrink],
        verbosity: Verbosity.quiet,
      ));
}
```

## Exhaustive mode

- `const Exhaustive({int budget = 100000, int maxSteps = 5, bool mergeStates = true})`: pass as
  `exhaustive:` to `property`, `forAll1`–`forAll4` or `checkProperty` to check every input within
  the generators' bounds before any random case, up to `budget` cases. If the whole space fits and
  passes, the verdict is **exhaustive**: `held for all 20 cases: n = integers 0–9, flag = booleans`.
  If the budget runs out, the verdict stays tested and says how much was covered. `maxSteps` and
  `mergeStates` are for stateful search, which `stateful` doesn't take yet.
- Every draw must be bounded: `integers(min: …, max: …)`, `lists(…, maxLength: …)`,
  `strings(…, maxLength: …)`. An unbounded draw, a `doubles`, `recursive` or `deferred` fails the
  unbounded health check, which names the label and the bound to add.
- An integer draw with more than 64 values is tried only at its representative values (the bounds,
  the values next to them, and -1, 0 and 1 when in range), and the verdict says so.
- `Phase.exhaust` runs between `Phase.reproduce` and `Phase.generate`. Leave it out of
  `Settings(phases: …)` to skip the exhaust phase.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

enum Size { small, medium, large }

void main() {
  forAll2('every size has a price for every quantity up to 5', enums(Size.values),
      integers(min: 1, max: 5), (size, quantity) {
    final price = switch (size) {
      Size.small => 1,
      Size.medium => 2,
      Size.large => 3,
    };
    expect(price * quantity, greaterThan(0));
  }, labels: ['size', 'quantity'], exhaustive: const Exhaustive());
}
```

## Generators

`Generator<T>` describes how to draw a `T`. Draw from one with `t.draw`, never by calling it.
To build a custom generator, use `composite` or the combinators: don't extend `Generator`.

| Generator | Draws | Shrinks toward |
|---|---|---|
| `integers({int? min, int? max})` | `int`, biased toward edge values; unbounded means the whole `int` range | 0, or the bound nearest 0 |
| `booleans()` | `bool` | `false` |
| `doubles({double? min, double? max, bool? allowNaN, bool? allowInfinity})` | `double`; NaN and infinities only when the matching bound is missing, unless set | 0.0, then whole numbers |
| `strings({String? alphabet, int minLength = 0, int? maxLength, bool unicode = false})` | `String`; the default alphabet is printable ASCII plus `\u0000`, tab, `é` and an emoji. `unicode: true` draws any Unicode instead (no `alphabet` with it), lengths in code points | shorter, then the alphabet's first character (`a` with `unicode`) |
| `characters({String? alphabet, bool unicode = false})` | a one-character `String` | the alphabet's first character (`a` with `unicode`) |
| `runes({int min = 0, int max = 0x10FFFF})` | `int`: a Unicode scalar value, never a surrogate | `min` |
| `bigInts({BigInt? min, BigInt? max})` | `BigInt`; unbounded reaches about 2^256 | 0, or the bound nearest 0 |
| `durations({Duration? min, Duration? max})` | `Duration`, in whole microseconds; unbounded like `integers` | zero, or the bound nearest zero |
| `dateTimes({DateTime? min, DateTime? max, bool utc = true})` | `DateTime`, years 1 to 9999 by default; favours month ends, February 29 and midnight. `utc: false` returns the same instant as local time | 2000-01-01T00:00:00Z, or the bound nearest it |
| `bytes({int minLength = 0, int? maxLength})` | `Uint8List` (import `dart:typed_data` to name the type) | shorter, then zero bytes |
| `uris({List<String> schemes = const ['http', 'https']})` | `Uri` with a host, and maybe a port, path, query and fragment that need percent-encoding | `http://a` |
| `lists(Generator<T> of, {int minLength = 0, int? maxLength, bool unique = false, Object? Function(T)? uniqueBy})` | `List<T>`; `unique: true` or `uniqueBy: (e) => key` keeps elements (or their keys) distinct, in draw order | shorter, then simpler elements |
| `sets(Generator<T> of, {int minLength = 0, int? maxLength})` | `Set<T>` | as `lists` |
| `maps(Generator<K> keys, Generator<V> values, {int minLength = 0, int? maxLength})` | `Map<K, V>` | as `lists` |
| `tuples2(a, b)` … `tuples8(a, …, h)` | a record `(A, B)` … | each part |
| `just(T value)` | always `value` | n/a |
| `sampled(List<T> values, {List<double>? weights})` | one of `values` | the first value |
| `enums(List<E> values)` | one of an enum's values, e.g. `enums(Color.values)` | the first value |
| `oneOf(List<Generator<T>> generators, {List<double>? weights})` | a value from one of the generators | the first generator |
| `nullable(Generator<T> g)` | `T?` | `null` |
| `recursive(Generator<T> base, Generator<T> Function(Generator<T> inner) extend, {int maxDepth = 5})` | nested values, at most `maxDepth` deep | the base case |
| `deferred(Generator<T> Function() g)` | the value of `g()`, created on first use, for generators that refer to each other | as `g()` |
| `composite(T Function(TestCase t) body)` | whatever `body` builds from its own draws | as its draws |

`Alphabet` names common alphabets as `String` constants, for `alphabet:`: `Alphabet.lowercase`,
`uppercase`, `letters`, `digits`, `alphanumeric`, `hexDigits`, `octalDigits`, `binaryDigits`,
`symbols`, `whitespace` (space and tab), `newlines`, `printableAscii` and `ascii` (all 128, control
characters included). Join them with `+`: `strings(alphabet: Alphabet.uppercase + Alphabet.digits)`.

`generatorFor<T>()` returns the generator registered for `T` with `registerGenerator<T>(g)`, or
sheriff's default for `bool`, `int`, `double`, `String`, `BigInt`, `DateTime`, `Duration`, `Uri`
and `Uint8List` (each also as `T?` and, but for the last two, `List<T>`). Register in `main`,
before the properties: `registerGenerator<Size>(enums(Size.values));`. An unregistered type with
no default is a misuse error.

There are no named shortcuts for what a bound says: a non-empty list is `lists(g, minLength: 1)`,
a positive int `integers(min: 1)`, an `int8` `integers(min: -128, max: 127)`.

List the simplest generator first in `oneOf`. A failure shrinks within its own branch, and
toward the first branch only when that branch fails too, so a counterexample found in a later
branch can stop short of a simpler one in an earlier branch. For integers, one
`integers(min: …, max: …)` over the whole range shrinks further than `oneOf` over sub-ranges.

On every `Generator<T>`:

- `Generator<R> map<R>(R Function(T value) convert)`: converts each value.
- `Generator<R> flatMap<R>(Generator<R> Function(T value) next)`: a second draw that depends on
  the first.
- `Generator<T> where(bool Function(T value) test)`: keeps values that pass; tries 3 times, then
  rejects the case. Prefer a bounded generator: `integers(min: 1)`, not
  `integers().where((n) => n > 0)`.
- `String get bounds`: the values it covers in words, e.g. `integers 1–5`.
- `T example({int? seed})`: one value, outside a property, to see what a generator makes. Not
  for tests: it isn't shrunk or reproduced. Inside a property, draw with `t.draw`.

`sets` and `maps` need distinct elements or keys. When they come from a small space, keep
`maxLength` at most the number of distinct values: `sets(integers(min: 0, max: 9), maxLength: 10)`.
Otherwise most cases are rejected and the property fails its health check.

A wrong bound or an empty list throws at once, with the corrected call in the message, e.g.
`integers(min: 10, max: 1)`.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

enum Size { small, medium, large }

final class Point {
  const Point(this.x, this.y);
  final int x;
  final int y;
  @override
  String toString() => 'Point($x, $y)';
}

// A domain object: draw its parts inside composite. Only the outer label
// ('p') appears in the report, so give the class a readable toString.
final points = composite((t) => Point(
      t.draw(integers(min: -100, max: 100), label: 'x'),
      t.draw(integers(min: -100, max: 100), label: 'y'),
    ));

// Generators that refer to each other: a top-level variable and deferred.
final Generator<Object> json = oneOf([
  integers(),
  strings(maxLength: 5),
  lists(deferred(() => json), maxLength: 3),
]);

void main() {
  property('every generator draws what it says', (t) {
    final n = t.draw(integers(min: 1, max: 5), label: 'n');
    final flag = t.draw(booleans(), label: 'flag');
    final ratio = t.draw(doubles(min: 0, max: 1), label: 'ratio');
    final word = t.draw(strings(alphabet: 'abc', maxLength: 4), label: 'word');
    final letter = t.draw(characters(alphabet: 'xyz'), label: 'letter');
    final xs = t.draw(lists(integers(), maxLength: 3), label: 'xs');
    final ids = t.draw(sets(integers(min: 0, max: 9), maxLength: 3), label: 'ids');
    final queue = t.draw(
        lists(integers(min: 0, max: 9), maxLength: 3, unique: true),
        label: 'queue');
    final pin = t.draw(
        strings(alphabet: Alphabet.digits, minLength: 4, maxLength: 4),
        label: 'pin');
    final stock =
        t.draw(maps(strings(maxLength: 2), integers(min: 0)), label: 'stock');
    final pair = t.draw(tuples2(integers(), booleans()), label: 'pair');
    final triple =
        t.draw(tuples3(booleans(), booleans(), booleans()), label: 'triple');
    final answer = t.draw(just(42), label: 'answer');
    final method = t.draw(sampled(['GET', 'POST', 'PUT']), label: 'method');
    final coin =
        t.draw(sampled(['heads', 'tails'], weights: [3, 1]), label: 'coin');
    final size = t.draw(enums(Size.values), label: 'size');
    final key = t.draw(
        oneOf([integers(min: 0, max: 9), integers(min: 100, max: 109)]),
        label: 'key');
    final maybe = t.draw(nullable(integers()), label: 'maybe');
    final nested = t.draw(
        recursive<Object>(
            integers(min: 0, max: 9), (inner) => lists(inner, maxLength: 3),
            maxDepth: 3),
        label: 'nested');
    final value = t.draw(json, label: 'json');
    final p = t.draw(points, label: 'p');

    expect(n, inInclusiveRange(1, 5));
    expect(flag, isA<bool>());
    expect(ratio, inInclusiveRange(0, 1));
    expect(word.length, lessThanOrEqualTo(4));
    expect('xyz'.contains(letter), isTrue);
    expect(xs.length, lessThanOrEqualTo(3));
    expect(ids.every((id) => id >= 0 && id <= 9), isTrue);
    expect(queue.toSet().length, queue.length);
    expect(int.tryParse(pin), isNotNull);
    expect(stock.values.every((v) => v >= 0), isTrue);
    expect(pair.$2, isA<bool>());
    expect(triple.$1, isA<bool>());
    expect(answer, 42);
    expect(['GET', 'POST', 'PUT'], contains(method));
    expect(['heads', 'tails'], contains(coin));
    expect(Size.values, contains(size));
    expect(key < 10 || key >= 100, isTrue);
    expect(maybe, anyOf(isNull, isA<int>()));
    expect(nested, anyOf(isA<int>(), isA<List<Object>>()));
    expect(value, anyOf(isA<int>(), isA<String>(), isA<List<Object>>()));
    expect(p.x.abs() <= 100 && p.y.abs() <= 100, isTrue);
  });

  property('combinators', (t) {
    final even =
        t.draw(integers(min: 0, max: 50).map((n) => n * 2), label: 'even');
    final odd = t.draw(integers(min: 0, max: 99).where((n) => n.isOdd),
        label: 'odd');
    // A list and a valid index into it: the second draw depends on the first.
    final (list, index) = t.draw(
        integers(min: 1, max: 10).flatMap((n) => tuples2(
            lists(booleans(), minLength: n, maxLength: n),
            integers(min: 0, max: n - 1))),
        label: 'listAndIndex');
    expect(even.isEven, isTrue);
    expect(odd.isOdd, isTrue);
    expect(index, lessThan(list.length));
  });

  test('generatorFor finds a registered or default generator', () {
    registerGenerator<Size>(enums(Size.values));
    expect(Size.values, contains(generatorFor<Size>().example(seed: 1)));
    expect(generatorFor<int>().example(seed: 1), isA<int>());
  });

  test('example draws one value outside a property', () {
    expect(integers(min: 1, max: 5).example(seed: 1), inInclusiveRange(1, 5));
  });

  test('bounds describes the values', () {
    expect(integers(min: 1, max: 5).bounds, 'integers 1–5');
    expect(lists(booleans(), maxLength: 3).bounds, 'lists up to 3');
    expect(sampled([2, 4, 8]).bounds, 'one of {2, 4, 8}');
  });
}
```

## Stateful testing

Checks a system with state (the SUT) against a model: a small, obviously correct version of its
state. Each case creates a fresh SUT and model, runs a random sequence of actions on both, and
checks every invariant after every step. A failure is shrunk to a short sequence of steps.

- `stateful<M, S>(String description, Behaviour<M, S> behaviour, {Settings? settings, Exhaustive? exhaustive, String? reproduce, String? testOn, Timeout? timeout, Object? skip, Object? tags, Map<String, dynamic>? onPlatform})`:
  declares the test. `Settings(maxSteps: …)` sets the most steps per case (default 50). Each
  random case turns about half the actions off (swarm testing), so some cases hammer a few
  actions; shrinking and replay are unaffected.
- `exhaustive: const Exhaustive(maxSteps: 5)` checks every action sequence of up to `maxSteps`
  steps (every argument draw must be bounded). With `mergeStates` (default `true`), a model state
  already reached in as few steps isn't explored again; give the model a `toString()` that shows
  its whole state, or states aren't merged.
- `abstract class Behaviour<M, S>`: extend it and override
  `Harness<S> get harness`, `M initial()`, `List<Action<M, S>> get actions`,
  `List<Invariant<M, S>> get properties`, and, when actions share values,
  `List<Pool<Object?>> get pools` (default `const []`). To run fixed steps first or last in
  every case, such as logging in or closing an account, override
  `List<Action<M, S>> get initialActions` or `get finalActions` (default `const []`): each runs
  as a full step, before or after the random ones, and is skipped when its precondition is false.
- `Harness<S>({required FutureOr<S> Function() create, FutureOr<void> Function(S sut)? dispose})`:
  makes a fresh SUT per case, and disposes of it when the case ends, pass or fail.
- `Action<M, S> action<M, S, A>(String name, {bool Function(M model)? precondition, A Function(TestCase t)? args, required FutureOr<Object?> Function(S sut, A args) run, FutureOr<void> Function(M model, A args)? update, FutureOr<void> Function(M model, A args, Object? result)? postcondition})`:
  makes one kind of step. A step checks `precondition` on the model, draws `args` (label each
  draw), runs `run` on the SUT, applies `update` to the model, then checks `postcondition`
  against `run`'s result. Without `args`, the arguments are `null` (write `_`).
- `Action<M, S>`: the type `action` returns. Never construct or extend it. Flutter's
  `widgets.dart` and `material.dart` export an `Action` too: in a test file that imports either,
  write `import 'package:flutter/material.dart' hide Action;`.
- `Invariant<M, S>(String name, FutureOr<void> Function(M model, S sut) check)`: must hold
  after every step; fails by throwing, usually through `expect`.
- `Pool<T>(String name)`: values one action makes for later ones (ids, keys). `add(T value)`
  from `run`; draw with `t.draw(pool.draw(), …)` (the value stays) or `pool.consume()` (it's
  removed); `bool get isEmpty`. A pool is empty at the start of every case, so an action that
  draws from it needs `precondition: (_) => !pool.isEmpty`.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

// The code under test, normally in lib/.
final class Stack<T> {
  final _items = <T>[];
  int get length => _items.length;
  void push(T value) => _items.add(value);
  T pop() => _items.removeLast();
  T get peek => _items.last;
}

// The model: the state the stack should have, as a plain list.
final class StackModel {
  final items = <int>[];
  int? popped;
}

final class StackBehaviour extends Behaviour<StackModel, Stack<int>> {
  @override
  Harness<Stack<int>> get harness => Harness(create: Stack<int>.new);

  @override
  StackModel initial() => StackModel();

  @override
  List<Action<StackModel, Stack<int>>> get actions => [
        action('push',
            args: (t) => t.draw(integers(), label: 'value'),
            run: (sut, value) => sut.push(value),
            update: (model, value) => model.items.add(value)),
        action('pop',
            precondition: (model) => model.items.isNotEmpty,
            run: (sut, _) => sut.pop(),
            update: (model, _) => model.popped = model.items.removeLast(),
            // Runs after update: compare the SUT's result with the model.
            postcondition: (model, _, result) => expect(result, model.popped)),
        action('peek',
            precondition: (model) => model.items.isNotEmpty,
            run: (sut, _) => sut.peek,
            postcondition: (model, _, result) =>
                expect(result, model.items.last)),
      ];

  @override
  List<Invariant<StackModel, Stack<int>>> get properties => [
        Invariant('length matches the model',
            (model, sut) => expect(sut.length, model.items.length)),
      ];
}

// Pools: ids that `add` returns, used by later `remove` steps.
final class Registry {
  final _names = <int, String>{};
  var _next = 0;
  int get length => _names.length;
  int add(String name) {
    _names[_next] = name;
    return _next++;
  }

  void remove(int id) => _names.remove(id);
}

final class RegistryModel {
  var count = 0;
}

final class RegistryBehaviour extends Behaviour<RegistryModel, Registry> {
  final ids = Pool<int>('ids');

  @override
  Harness<Registry> get harness => Harness(create: Registry.new);

  @override
  RegistryModel initial() => RegistryModel();

  @override
  List<Pool<Object?>> get pools => [ids];

  @override
  List<Action<RegistryModel, Registry>> get actions => [
        action('add',
            args: (t) => t.draw(strings(maxLength: 5), label: 'name'),
            run: (sut, name) {
              final id = sut.add(name);
              ids.add(id);
              return id;
            },
            update: (model, name) => model.count++),
        action('remove',
            precondition: (_) => !ids.isEmpty,
            args: (t) => t.draw(ids.consume(), label: 'id'),
            run: (sut, id) => sut.remove(id),
            update: (model, id) => model.count--),
      ];

  @override
  List<Invariant<RegistryModel, Registry>> get properties => [
        Invariant('count matches the model',
            (model, sut) => expect(sut.length, model.count)),
      ];
}

void main() {
  stateful('a stack matches a list', StackBehaviour());
  stateful('a registry counts what it holds', RegistryBehaviour(),
      settings: const Settings(maxSteps: 20));
}
```

## Failures

A property fails by throwing a `TestFailure` subclass, so `package:test` reports it as failed.
You don't catch or throw these yourself.

- `PropertyFailure`: a case failed. Its message is the original error, then the report: the
  shrunk counterexample (or a stateful property's steps) and a `Reproduce:` line.
- `HealthCheckFailure`: the property couldn't be checked properly. The message says what to
  change in the test, as code. The code under test isn't at fault, and fixing the health check
  doesn't change the law. There are three:
  - **Too many rejected cases**: `where` or `assume` rejected more than ten times the valid
    cases (and more than 50). The message names the `where` or `assume` that rejected the most,
    and gives a bounded generator to use instead, such as `integers(min: 1)`.
  - **Cases too large**: more than one case in ten made too many random choices. The message
    names the largest draw's label and gives it a bound, such as `maxLength: 3`; for `stateful`,
    it can also say to lower `Settings(maxSteps: …)`.
  - **Coverage not met**: a `t.cover(percent, …)` held in too few cases. Draw more of the cases
    it asks for, for example with `oneOf([generator, generatorWhereItHolds])`, or ask for a
    lower percentage. Don't remove the `cover`.

A misused API throws at once, with the fix as code in the message: a wrong bound, an empty
`sampled` or `oneOf`, a draw after the case ended, a property declared inside another, a draw
from an empty pool, or a `stateful` step where no action's precondition holds.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  test('both are TestFailures', () {
    expect(PropertyFailure('boom'), isA<TestFailure>());
    expect(HealthCheckFailure('too many rejected cases'), isA<TestFailure>());
  });
}
```
