# sheriff

Property-based testing for Dart and Flutter. You write the law, and sheriff
checks the code against it.

A property is a test that draws its inputs from generators and checks a claim
about the code on many cases. When a case fails, sheriff shrinks it to a simpler
case that fails the same way, and prints a reproduce string that replays it. A
property that passes on random cases gets the **tested** verdict.

v0.1 has:

- `property` and the typed shorthands `forAll1`–`forAll4`
- generators for numbers, text, collections, records, enums and recursive
  values, with `map`, `flatMap`, `where` and `composite` to build your own
- stateful testing with `stateful`: random action sequences checked against a
  model
- shrinking, reproduce strings, and `SHERIFF/1` JSON records for tools
- `assume`, `note`, `collect`, `classify` and `cover` on the test case
- health checks, and misuse errors that give the fix as code

`example/` has one complete, runnable test file per pattern: round
trip, invariant, monotonicity, error contract, the whole type and the documented
range, a stateful model, and `assume`, `note`, `collect`, `classify` and `cover`.

Not in v0.1: exhaustive mode and its **exhaustive** verdict, laws
(`law1`–`law4`), proofs and the **proven** verdict, and `sheriff_flutter` for
widget properties. They come later.

## Install

sheriff isn't on pub.dev. Add it as a git dev-dependency:

```yaml
dev_dependencies:
  sheriff:
    git:
      url: https://github.com/a-ghazaly3/sheriff.git
      path: sheriff
      ref: v0.1.0 # or main, for the latest development version
  test: ^1.25.6 # in a Flutter app, flutter_test instead
```

Or from the command line, in a Dart package:

```sh
dart pub add 'dev:sheriff:{"git":{"url":"https://github.com/a-ghazaly3/sheriff.git","path":"sheriff","ref":"v0.1.0"}}'
dart pub add dev:test
```

In a Flutter app, run the first command with `flutter pub add` instead. The app
already has `flutter_test`. `deputy init` adds the dependency for you (see
deputy and the skills, below).

sheriff needs Dart 3.5 or later. It depends on `test_api`, `matcher` and `meta`,
not on `package:test`, so it resolves next to `flutter_test`.

## A first property

Properties live in `test/`, next to your other tests, and run with `dart test`:

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  property('sorting keeps every element', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    final sorted = [...xs]..sort();
    expect(sorted.length, xs.length);
    for (final x in xs) {
      expect(sorted, contains(x));
    }
  });

  forAll2('max is at least both inputs', integers(), integers(), (a, b) {
    final m = a > b ? a : b;
    expect(m >= a && m >= b, isTrue);
  }, labels: ['a', 'b']);
}
```

- `property` hands the body a `TestCase`, `t`. Draw every input through it with
  `t.draw`, and give each draw a label: the label names the value in a failure
  report.
- `forAll1` to `forAll4` draw one input per generator and pass them to the body,
  typed. `labels:` names them. Without it they're `arg1`, `arg2`, and so on.
- The body fails the way any test does: by throwing, usually through `expect`.
  It may be `async`. Await everything inside it.
- Declare properties where you'd declare a `test`: at the top level of `main`,
  or in a `group`.

Each property runs 100 random cases by default. A passing property prints
nothing.

## Generators

| Generator | Draws |
|---|---|
| `integers({min, max})`, `doubles({min, max, allowNaN, allowInfinity})`, `booleans()` | numbers and booleans. Random cases favour edge values such as the bounds, -1, 0, 1 and powers of two. |
| `strings({alphabet, minLength, maxLength, unicode})`, `characters({alphabet, unicode})` | text. The default alphabet is printable ASCII plus `\u0000`, a tab, `é` and an emoji. `unicode: true` draws from all of Unicode instead. |
| `runes({min, max})` | Unicode code points, never a surrogate |
| `bigInts({min, max})`, `durations({min, max})` | `BigInt`s, and `Duration`s in whole microseconds |
| `dateTimes({min, max, utc})` | `DateTime`s, favouring month ends, February 29 and midnight |
| `bytes({minLength, maxLength})`, `uris({schemes})` | `Uint8List`s, and `Uri`s with a host |
| `lists(of, {minLength, maxLength, unique, uniqueBy})`, `sets(...)`, `maps(keys, values, {...})` | collections |
| `tuples2(a, b)` to `tuples8(...)` | records, such as `(int, bool)` |
| `just(value)`, `sampled(values, {weights})`, `enums(E.values)`, `oneOf(generators, {weights})`, `nullable(g)` | a fixed value, one of a list, or `null` |
| `recursive(base, extend, {maxDepth})`, `deferred(() => g)` | trees and other recursive values |

Build your own with `.map`, `.flatMap`, `.where` and `composite`:

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

class Rect {
  Rect({required this.width, required this.height});
  final int width;
  final int height;
  int get area => width * height;
}

Generator<Rect> rects() => composite((t) => Rect(
      width: t.draw(integers(min: 1, max: 100), label: 'width'),
      height: t.draw(integers(min: 1, max: 100), label: 'height'),
    ));

void main() {
  forAll1('a rect is at least as big as its sides', rects(), (r) {
    expect(r.area, greaterThanOrEqualTo(r.width));
    expect(r.area, greaterThanOrEqualTo(r.height));
  }, labels: ['r']);
}
```

Prefer a bounded generator, such as `integers(min: 1)`, to rejecting cases with
`.where` or `t.assume`. A property that rejects too many cases fails its health
check.

`Alphabet` names common alphabets for `alphabet:`, such as `Alphabet.digits`,
`Alphabet.letters` and `Alphabet.ascii`. They're plain strings, so
`Alphabet.uppercase + Alphabet.digits` works too.

## Moving from kiri_check or glados

Each generator maps to one sheriff call. sheriff has no named shortcut where a
bound says the same thing.

| kiri_check | glados | sheriff |
|---|---|---|
| `integer(min: a, max: b)` | `any.intInRange(a, b)` (`b` exclusive) | `integers(min: a, max: b)` (`b` inclusive: write `b - 1` for glados's) |
| | `any.int`, `any.positiveInt`, `any.positiveIntOrZero`, `any.negativeInt`, `any.negativeIntOrZero` | `integers()`, `integers(min: 1)`, `integers(min: 0)`, `integers(max: -1)`, `integers(max: 0)` |
| | `any.int8`, `any.int16`, `any.int32`, `any.uint8`, `any.uint16`, `any.uint32`, `any.int64` | `integers(min: -128, max: 127)`, `integers(min: -32768, max: 32767)`, `integers(min: -0x80000000, max: 0x7FFFFFFF)`, `integers(min: 0, max: 255)`, `integers(min: 0, max: 65535)`, `integers(min: 0, max: 0xFFFFFFFF)`, `integers()` |
| `float(min, max, …)` | `any.double`, `any.doubleInRange(a, b)`, `any.positiveDouble`, … | `doubles(min: a, max: b, allowNaN: …, allowInfinity: …)` |
| | `any.bigInt`, `any.bigIntInRange(a, b)` | `bigInts()`, `bigInts(min: a, max: b)` |
| `boolean()` | `any.bool` | `booleans()` |
| `string(minLength, maxLength)` (any Unicode) | `any.letterOrDigits`, `any.lowercaseLetters`, `any.nonEmptyLetters`, … | `strings(unicode: true, minLength: …, maxLength: …)`, `strings(alphabet: Alphabet.alphanumeric)`, `strings(alphabet: Alphabet.lowercase)`, … |
| `string(characterSet: CharacterSet.fromCharacters('abc'))` | `any.stringOf('abc')`, `any.nonEmptyStringOf('abc')` | `strings(alphabet: 'abc')`, `strings(alphabet: 'abc', minLength: 1)` |
| `CharacterSet.all(ascii)`, `.alphanum(ascii)`, `.letter(ascii)`, `.lower(ascii)`, `.upper(ascii)`, `.digit(ascii)`, `.hexDigit()`, `.symbol(ascii)`, `.whitespace(ascii)` | | `Alphabet.ascii`, `.alphanumeric`, `.letters`, `.lowercase`, `.uppercase`, `.digits`, `.hexDigits`, `.symbols`, `.whitespace` |
| `runes()` | | `runes()`, or `strings(unicode: true)` for text |
| `list(a, minLength, maxLength, unique: true)` | `any.list(a)`, `any.nonEmptyList(a)`, `any.listWithLengthInRange(min, max, a)` | `lists(a, minLength: …, maxLength: …, unique: true)`, `lists(a, minLength: 1)`, `lists(a, minLength: min, maxLength: max - 1)` |
| `list(a, uniqueBy: (x, y) => x.id == y.id)` | | `lists(a, uniqueBy: (x) => x.id)` |
| `set(a)`, `map(k, v)` | `any.set(a)`, `any.nonEmptySet(a)`, `any.map(k, v)` | `sets(a)`, `sets(a, minLength: 1)`, `maps(k, v)` |
| `combine2(a, b)` … `combine8(…)` | `any.combine2(a, b, f)` … `any.combine8(…)` | `tuples2(a, b)` … `tuples8(…)`; for glados, `tuples2(a, b).map((r) => f(r.$1, r.$2))`. Past 8 parts, use `composite` |
| `constant(x)`, `constantFrom([…])`, `null_()` | `any.always(x)`, `any.choose([…])` | `just(x)`, `sampled([…])`, `just(null)` |
| `oneOf([null_(), g]).cast<T?>()` | `g.nullable`, `any.null_` | `nullable(g)`, `just(null)` |
| `oneOf([…])`, `frequency([(3, a), (1, b)])` | `any.either(a, b)`, `any.oneOf([…])` | `oneOf([…])`, `oneOf([a, b], weights: [3, 1])` |
| `constantFrom(E.values)` | `any.choose(E.values)` | `enums(E.values)` |
| `dateTime()`, `duration()`, `binary()`, `uri()` | `any.dateTime`, `any.duration`, `any.positiveDuration`, … | `dateTimes()`, `durations()`, `bytes()`, `uris()`; bounds for the rest, e.g. `durations(min: const Duration(microseconds: 1))` |
| `recursive(base, extend)`, `build(…)`, `deck()` | | `recursive(base, extend)`, `composite((t) => …)`, `t.draw` in the body |
| `.map(f)`, `.filter(p)`, `.flatMap(f)` | `.map(f)` | `.map(f)`, `.where(p)`, `.flatMap(f)` |

A property moves the same way:

| kiri_check | glados | sheriff |
|---|---|---|
| `property('d', () { forAll(combine2(a, b), (x) { … }); })` | `Glados2(a, b).test('d', (x, y) { … })` | `forAll2('d', a, b, (x, y) { … })`, or `property('d', (t) { … t.draw(a) … })` |
| `forAll(…, maxExamples: 500, seed: 42)` | `Glados(a, ExploreConfig(numRuns: 500, random: Random(42)))` | `settings: const Settings(runs: 500, seed: 42)` |
| `property(…, skip: …)` | `.test(…, skip: …)` | `property(…, skip: …)`: every `package:test` option works |
| `runBehavior(MyBehavior(), maxCycles: 60, maxSteps: 25)` | | `stateful('d', MyBehaviour(), settings: const Settings(runs: 60, maxSteps: 25))` |
| `Behavior`: `initialState`, `createSystem`, `destroySystem`, `generateCommands` | | `Behaviour`: `initial()`, `Harness(create: …, dispose: …)`, `actions` |
| `Action(name, arbitrary, nextState:, run:, precondition:, postcondition:)` | | `action(name, args: (t) => t.draw(arbitrary), update:, run:, precondition:, postcondition:)`; `update` runs before `postcondition` |
| `Initialize(command)`, `Finalize(command)` | | `initialActions`, `finalActions` on the `Behaviour` |
| `Sequence(name, [commands])` | | one `action` whose `run` makes each call |
| `arbitrary.example()` | | `generator.example()`, outside tests |
| `for (…) check(arbitrary.example())` inside `testWidgets` | | `await checkProperty('d', (t) async { … })` inside `testWidgets`: it shrinks |
| `forAll(…, setUp: …, tearDown: …)` | | setup at the top of the body, teardown in a `try`/`finally` (or `Harness.dispose` for stateful) |
| `onFalsify`, `onShrink`, `onGenerate` | | the `PropertyFailure` message, the `SHERIFF/1` record, and `t.note`, `t.collect` |
| `shrinkingPolicy: ShrinkingPolicy.off`, `maxShrinkingTries: n` | | `Settings(phases: [for (final p in Phase.values) if (p != Phase.shrink) p])`, `Settings(maxShrinks: n)` |
| `ignoreFalsify: true` | | `skip: 'why it fails'` |
| `generationPolicy: GenerationPolicy.exhaustive` | | `exhaustive: const Exhaustive()`: walks every input within the bounds, and gives the exhaustive verdict |
| `generationPolicy: GenerationPolicy.auto` (the default) | | the default random run, which favours edge values; add `exhaustive:` where the space is small enough to check in full |
| | `Glados<Cart>().test('d', (cart) { … })`, `Glados2<int, String>()` | `forAll1('d', generatorFor<Cart>(), (cart) { … })`, `forAll2('d', generatorFor<int>(), generatorFor<String>(), …)` |
| | `Any.setDefault<Cart>(any.cart)` | `registerGenerator<Cart>(carts())`, in `main` before the properties |
| | `extension on Any { Generator<Cart> get cart => … }` | a top-level `Generator<Cart> carts() => composite((t) => …)` |

sheriff's generators by type are called `generatorFor` and `registerGenerator`,
not `any`, so they don't clash with mocktail's `any()`.

## Reading a failure

Here is a property that fails, because `dedupe` sorts its result:

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

/// Removes repeated values, keeping the first of each.
List<int> dedupe(List<int> xs) => xs.toSet().toList()..sort();

void main() {
  property('dedupe keeps the first-seen order', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    final seen = <int>{};
    expect(dedupe(xs), [for (final x in xs) if (seen.add(x)) x]);
  });
}
```

`dart test` reports the original error, then the shrunk counterexample:

```text
  Expected: [0, -1]
    Actual: [-1, 0]
     Which: at location [0] is <-1> instead of <0>

  Falsified after 1 case, shrunk 9 times.
    xs = [0, -1]
  Reproduce: add reproduce: 'sheriff1:AgAAAgABAQ' to property('dedupe keeps the first-seen order')
```

Each run starts from a fresh seed, so your run may find another counterexample,
such as `xs = [1, 0]`, with its own reproduce string.

- `Falsified after N cases, shrunk M times.` counts the cases before the failure
  and the shrink steps.
- Each `  label = value` line is a drawn value of the shrunk case. Notes from
  `t.note` follow, as `  note: …`.
- `Reproduce:` is the exact change that replays this case. Add it to the
  property:

```dart
  property('dedupe keeps the first-seen order', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    final seen = <int>{};
    expect(dedupe(xs), [for (final x in xs) if (seen.add(x)) x]);
  }, reproduce: 'sheriff1:AgAAAgABAQ');
```

With `reproduce:`, only that case runs. Debug with it, and remove it once the
code is fixed, so the property goes back to random cases.

A stateful failure lists the steps instead, and the check that failed:

```text
  Falsified after 12 cases, shrunk 40 times.
    1. push(x: 0)
    2. pop()
    invariant 'sizes match' failed after step 2
```

## Health checks and misuse errors

Some failures are about how a property draws its inputs, not about the code
under test. They throw a `HealthCheckFailure`, which says what's wrong and how
to fix it:

```text
  Too many cases were rejected: 51 rejected, 1 valid.
  Most were rejected by `assume` at shapes_test.dart:7 (51 of 51).
  Use a bounded generator, e.g. integers(min: 1), instead of .where or assume:
      integers(min: 1)
```

The checks are: too many rejected cases, too many cases that make more choices
than a case may make, and a `cover` that wasn't met. A mistake in using sheriff,
such as `integers(min: 10, max: 1)`, an empty `sampled([])`, or a property
declared inside another property, fails at once with the fix as code:

```text
  Invalid argument(s): integers(min: 10, max: 1): min is greater than max.
      integers(min: 1, max: 10)
```

## Looking at the cases

The test case has four ways to see what a property is doing. None of them
changes which cases are drawn.

- `t.note(message)` adds a line to the failure report, if this case is the one
  reported.
- `t.collect(value, label: ...)` counts each value, to show how cases are spread.
- `t.classify(condition, label)` counts the cases in which `condition` held.
- `t.cover(percent, condition, label)` asks that `condition` holds in at least
  `percent`% of the cases. When it doesn't, the property fails its health check.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  property('sorting keeps the length', (t) {
    final xs = t.draw(lists(integers(min: 0, max: 9)), label: 'xs');
    t.collect(xs.length, label: 'length');
    t.classify(xs.isEmpty, 'empty');
    t.cover(5, xs.length > 5, 'long lists');
    final sorted = [...xs]..sort();
    t.note('sorted = $sorted');
    expect(sorted.length, xs.length);
  }, settings: const Settings(verbosity: Verbosity.verbose));
}
```

A passing property prints the counts only with `Verbosity.verbose`:

```text
held on 100 random cases (seed 0000002a). With 95% confidence, fewer than 3.0% of generated inputs break it.
  length: 0 (13), 2 (9), 1 (8), 10 (6), …
  empty: 13 of 100 cases
  long lists: 60 of 100 cases (needs 5)
```

The first line is the tested verdict: the claim covers the generated inputs, at
the seed given, and nothing more.

## Checking every input: `exhaustive:`

When the inputs are few enough, sheriff can check all of them instead of a
random sample. Pass `exhaustive:` and keep every draw bounded:

```dart
forAll2('a discount never exceeds the subtotal', enums(Promo.values),
    lists(integers(min: 0, max: 99), maxLength: 3), (promo, prices) {
  expect(discount(promo, prices), lessThanOrEqualTo(prices.fold(0, (a, b) => a + b)));
}, labels: ['promo', 'prices'], exhaustive: const Exhaustive());
```

If every case passes within the budget (100,000 cases by default), the
verdict is **exhaustive**, and with `Verbosity.verbose` or
`SHERIFF_REPORT=json` it names the bounds it covered: `held for all 255
cases: promo = every Promo, prices = lists up to 3 at its representative values
{0, 1, 98, 99}`. An integer draw with more than 64 values is checked at its
representative values only. If the budget runs out, sheriff carries on with
random cases, and the tested verdict says how much of the space it covered. A
failure is shrunk as usual.

## Laws

A law is a property whose body returns its condition, in a restricted style
that `deputy prove` can turn into a theorem: `assume(…)` lines, then `final`
locals, then `return`. It runs like `forAll1`–`forAll4`:

```dart
law1('clamping stays in range', integers(), (n) {
  final clamped = n.clamp(0, 100);
  return 0 <= clamped && clamped <= 100;
}, labels: ['n']);
```

A false law fails with `law returned false` and a shrunk counterexample.

## Known inputs, slow cases and saved failures

- **Explicit examples** run before any random case: `examples: [(0, '')]` on
  `forAll1`–`forAll4`, or `examples: [{'amount': 'NaN'}]` (label to value) on
  `property`. A failing example is reported as is.
- **`Settings(deadline: Duration(milliseconds: 200))`** fails any case whose
  body takes longer, and shrinks it to the simplest slow case.
- **`t.target(score, label: …)`** asks sheriff to push `score` up: after the
  random cases, it hill-climbs from the best case to reach inputs random cases
  rarely do.
- **The failure database** saves each failure under
  `.dart_tool/sheriff/database/` and replays it first on the next run, until
  it passes, whatever the seed. It's on by default on the VM: turn it off with
  `SHERIFF_DB=off` or `Settings(database: false)`.

## Settings and environment variables

Pass `Settings` to any property:

```dart
property('...', (t) {
  // ...
}, settings: const Settings(runs: 500, seed: 0x2a));
```

| Setting | Default | Meaning |
|---|---|---|
| `runs` | 100 | valid cases to run. Rejected cases don't count. |
| `seed` | a fresh one each run | the random seed. The report gives the seed each run used. |
| `maxShrinks` | 500 | the most shrink steps before reporting the simplest case found |
| `maxSteps` | 50 | in a `stateful` property, the most steps in one case |
| `deadline` | none | the longest one case may take. A slower case fails, and is shrunk like any other failure. |
| `database` | on on the VM, off on the web | whether failures are saved and replayed first on the next run. `null` leaves it to `SHERIFF_DB`. |
| `phases` | all | which of `Phase.reproduce`, `Phase.explicit`, `Phase.reuse`, `Phase.exhaust`, `Phase.generate`, `Phase.target` and `Phase.shrink` run. They always run in this order. `exhaust` runs only with `exhaustive:`, and `target` only when a case called `t.target`. |
| `verbosity` | `Verbosity.normal` | `verbose` also reports on passing properties |

Environment variables override the code, for every property in the run:

| Variable | Effect |
|---|---|
| `SHERIFF_SEED` | the seed, in hex, such as `SHERIFF_SEED=2a` |
| `SHERIFF_RUNS` | the number of runs |
| `SHERIFF_REPORT=json` | print a `SHERIFF/1` record for every property (see below) |
| `SHERIFF_DB` | `off` turns the failure database off, and a path moves it there. Unlike the others, a property's `database` setting wins over it. |

```sh
SHERIFF_RUNS=1000 SHERIFF_SEED=2a dart test
```

On the web, settings come only from code.

## Stateful testing

A stateful property runs random sequences of actions on the system under test
and on a small model of it, and checks that the two agree after every step.

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

class Stack<T> {
  final _items = <T>[];
  int get length => _items.length;
  void push(T value) => _items.add(value);
  T pop() => _items.removeLast();
  T peek() => _items.last;
}

final class StackBehaviour extends Behaviour<List<int>, Stack<int>> {
  @override
  Harness<Stack<int>> get harness => Harness(create: Stack.new);

  @override
  List<int> initial() => [];

  @override
  List<Action<List<int>, Stack<int>>> get actions => [
        action('push',
            args: (t) => t.draw(integers(), label: 'x'),
            run: (sut, x) => sut.push(x),
            update: (model, x) => model.add(x)),
        action('pop',
            precondition: (model) => model.isNotEmpty,
            run: (sut, _) => sut.pop(),
            update: (model, _) => model.removeLast()),
        action('peek',
            precondition: (model) => model.isNotEmpty,
            run: (sut, _) => sut.peek(),
            postcondition: (model, _, top) => expect(top, model.last)),
      ];

  @override
  List<Invariant<List<int>, Stack<int>>> get properties => [
        Invariant('sizes match',
            (model, sut) => expect(sut.length, model.length)),
      ];
}

void main() {
  stateful('stack matches its model', StackBehaviour());
}
```

- The `Harness` creates a fresh system under test for each case, and disposes
  of it with `dispose:` when the case ends.
- `initial()` returns a fresh model.
- Each `action` has an optional `precondition` on the model, `args` drawn
  through a `TestCase`, `run` on the system under test, `update` on the model,
  and an optional `postcondition` on `run`'s result.
- Every `Invariant` is checked before the first step and after every step.
- Values that later actions need, such as ids, go through a `Pool`: `run` adds
  them, and a later action's `args` draws them with `pool.draw()` or
  `pool.consume()`. List pools in `Behaviour.pools`, and give an action that
  draws from one `precondition: (_) => !pool.isEmpty`.

A failing sequence is shrunk to fewer steps with simpler arguments.

Each random case turns about half the actions off (swarm testing), so some
cases repeat a few actions many times, which finds bugs that need a long run of
one action. To check every sequence of up to a few steps instead, pass
`exhaustive: const Exhaustive(maxSteps: 5)` to `stateful`. With a model whose
`toString()` shows its state, states already reached are merged, and the
verdict reads `held in every reachable state within 5 steps (16 states, merged
by model).`

## Use it in a Flutter app

sheriff runs under `flutter test` next to widget tests, on the same `test/`
files. Import `flutter_test` in place of `package:test`:

```dart
import 'package:flutter/material.dart' hide Action;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheriff/sheriff.dart';

void main() {
  property('reverse twice is identity', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    expect(xs.reversed.toList().reversed.toList(), xs);
  });

  testWidgets('a widget test runs next to the properties', (tester) async {
    await tester.pumpWidget(
      const Directionality(textDirection: TextDirection.ltr, child: Text('ok')),
    );
    expect(find.text('ok'), findsOneWidget);
  });
}
```

A property that needs a widget tree runs inside `testWidgets` with
`checkProperty`, so its body can use `tester`, and a failure still shrinks:

```dart
testWidgets('the label shows any amount', (tester) async {
  await checkProperty('the label shows any amount', (t) async {
    final cents = t.draw(integers(min: 0, max: 100000000), label: 'cents');
    await tester.pumpWidget(MaterialApp(home: AmountLabel(cents: cents)));
    expect(find.text(formatCents(cents)), findsOneWidget);
  });
});
```

Flutter's widgets library also exports a class called `Action`. A test file that
names sheriff's `Action`, as a stateful behaviour does, imports Flutter with
`hide Action`. The `action(...)` function doesn't clash.

Under `flutter test`, the settings variables work as environment variables and
as `--dart-define` values. When both are set, the environment variable wins:

```sh
SHERIFF_SEED=2a flutter test
flutter test --dart-define=SHERIFF_SEED=2a --dart-define=SHERIFF_RUNS=1000
```

Under `dart test`, only environment variables reach sheriff.

## Records for tools: `SHERIFF_REPORT=json`

With `SHERIFF_REPORT=json`, every property prints exactly one line: `SHERIFF/1 `
followed by a JSON object with the property, its status, its verdict and its
wording, the evidence (cases, seed, platform), and, for a failure, the error,
counterexample or steps, notes and reproduce string.

```text
SHERIFF/1 {"schema":1,"property":"sorting keeps every element","kind":"property","status":"passed","verdict":"tested","wording":"held on 100 random cases (seed 700d19c2). With 95% confidence, fewer than 3.0% of generated inputs break it.","evidence":{"cases":100,"invalid":0,"seed":"700d19c2","platform":"vm","exhaustive":null},"failure":null,"statistics":{"collect":{},"classify":{},"cover":[]},"healthCheck":null}
```

Run with `dart test --reporter json` (or `flutter test --reporter json`) to tie
each record to its test. sheriff never writes files. The record's JSON Schema is
`doc/schema/record-1.schema.json`.

## Platforms

- **The Dart VM** is where sheriff is developed and tested first.
- **Android and iOS**, through Flutter, are the main target: `flutter test`
  runs properties as above.
- **Web** (JS and wasm) runs too, but isn't required for v0.1. On JS,
  unbounded integer draws stay within ±2^53, and settings come only from code.

A seed gives the same random sequence on every platform, so a seed from one
run gives the same cases on another, within the ±2^53 limit on JS.

## deputy and the skills

deputy is a command-line tool, in the `deputy/` directory of sheriff's
repository, that hands property-test work to an AI agent and checks the result
with sheriff: the agent writes the tests, and nothing counts until they compile
and run. `deputy init` adds sheriff to a package.

The agent skills in this package's `skills/` directory teach an agent to write
sheriff properties (`sheriff-write-properties`, with an API sheet and a
catalogue of patterns) and to drive deputy (`sheriff-use-deputy`).

`CHANGELOG.md` lists what each version ships.
