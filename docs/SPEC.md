# v0.1 spec

Status: draft, 2026-12-16, updated 2026-12-18 for the scope cut (D31), the Dart 3.11 floor (D32),
exporting only what works (D33), and stateful testing (A11: §2.5, §3.5, §4.1, §4.2, §8). This is the concrete form of the v0.1 scope in `PLAN.md`:
exact names, files, formats and algorithms. A bare § number refers to this spec, and "design §x"
to `DESIGN.md`. Where this spec settles something the design left open, the decision is recorded
in design §10 (D21 to D33). If the code and this spec disagree, fix one of them in the same PR.
Parts marked *stretch* are built only if a stream finishes early (`PLAN.md`).

## 1. Repository layout

```
pubspec.yaml                  workspace: sheriff, deputy, examples/cart
.github/workflows/ci.yaml
sheriff/
  lib/sheriff.dart            the only public library
  lib/src/
    random/prng.dart          xoshiro128**, splitmix32 seeding, mul32
    core/choice.dart          choice kinds, constraints, simplicity order
    core/test_case.dart       the public TestCase interface
    core/case.dart            ConcreteTestCase: draws, choices, spans, status, replay
    core/random_values.dart   how the generate phase picks a value, with edge bias
    runner/runner.dart        phases: reproduce, generate, shrink
    runner/shrink.dart        the shrinker passes (§3.5)
    runner/health.dart        health checks
    runner/exhaust.dart       choice-tree walk, budget, size estimate (A12, stretch)
    gen/                      generators, one file per family
    api/                      property, forAll1–4, Settings; law1–4, assume, Exhaustive as stubs
    stateful/                 Behaviour, Harness, Action, action(), Invariant, Pool, runner (A11)
    report/                   records, wording, reproduce strings, printer
    platform/                 env.dart, env_io.dart, overrides.dart (conditional import)
  test/                       unit tests; random/prng_test.dart holds the PRNG golden vectors
  example/                    one runnable file per pattern, pulled into dartdoc (§10.1)
  doc/schema/                 record-1.schema.json (§4.2)
  skills/                     sheriff-write-properties/, sheriff-use-deputy/ (§10.3)
  tool/sync_skill_examples.dart
deputy/
  bin/deputy.dart
  lib/src/
    commands/                 init, scan, generate, verify (prove: stretch)
    config.dart               deputy.yaml
    scan/                     analyzer visitors, patterns, reach tags
    brief/                    brief builder, embedded API sheet and pattern catalogue
    agents/                   AgentAdapter; claude, print, custom
    guard.dart                diff guard
    git.dart                  git work tree: status, ignored files, restore
    verify/                   tool runs, test-event parsing, rounds, the property lock, report
    prove/                    stretch (stream C)
  doc/schema/                 one JSON Schema per command's --json output (§10.2)
  tool/embed_assets.dart      embeds the skill's references/api.md and patterns.md for the brief
examples/cart/                small package with planted bugs (§9)
  lib/                        cart.dart, counter.dart, codec.dart, discount.dart
  properties/                 prepared properties that find the bugs; they fail, so not in test/
  test/                       runs properties/ and checks each counterexample
```

## 2. sheriff public API

This is the whole v0.1 API. `package:sheriff/sheriff.dart` exports a name only once it works
(D33). Until its ticket lands, a name stays in `lib/src`, as a stub or as a recorder nothing
reports yet, and a pending API-shape test pins its signature. The ticket that builds it exports
it, and moves its checks to `test/api_shape_test.dart`. Since 0.2 (P7) every name in this section
is exported: the laws' checks are in `test/api_shape_laws_test.dart`.

| Exported with | Names |
|---|---|
| A2 to A9 (exported now) | `property`, `forAll1`–`forAll4`, `TestCase.draw` and `TestCase.assume`, `Settings` without `maxSteps`, `Phase` without `exhaust`, `Verbosity`, `Generator` and every generator in §2.4, `PropertyFailure`, `HealthCheckFailure` |
| A10 | `TestCase.note`, `collect`, `classify` and `cover` |
| A11 | `stateful`, `action`, `Action`, `Behaviour`, `Harness`, `Invariant`, `Pool`, `Settings.maxSteps` |
| A12 (stretch) | `Exhaustive`, the `exhaustive:` argument, `Phase.exhaust` |
| A13 (stretch) | `law1`–`law4`, top-level `assume` |

### 2.1 Declaring properties

```dart
@isTest
void property(String description, FutureOr<void> Function(TestCase t) body,
    {Settings? settings, Exhaustive? exhaustive, String? reproduce,
     String? testOn, Timeout? timeout, Object? skip, Object? tags,
     Map<String, dynamic>? onPlatform});

@isTest
void forAll1<A>(String description, Generator<A> a, FutureOr<void> Function(A a) body,
    {List<String>? labels, /* plus every named parameter of property */});
// forAll2<A, B>, forAll3<A, B, C> and forAll4<A, B, C, D> take one generator per input.

@isTest
void law1<A>(String description, Generator<A> a, bool Function(A a) body,
    {List<String>? labels, /* plus every named parameter of property */});
// law2 to law4 likewise. The body returns the law's condition (design §8.1).

void assume(bool condition); // top level, for law bodies; same as t.assume inside property
```

- `law1`–`law4` and top-level `assume` (A13) are built in 0.2 (P7). A law runs like
  `forAll1`–`forAll4` and takes the same named arguments, `examples:` included; its record's
  `kind` is `law`. Top-level `assume` finds the running case through a zone value.
  `exhaustive:` (A12) is built in 0.2 (P4): `property`, `forAll1`–`forAll4`, `checkProperty`,
  the laws and `stateful` take it.
- The number in `forAll2` or `law2` is how many generated inputs there are. Dart has no variadic
  generics, so one name per arity is what keeps every input statically typed.
- Dart can't read parameter names at run time. Inputs are labelled `arg1`, `arg2`, and so on,
  unless `labels:` names them. deputy always passes `labels:`.
- A `law` body that returns `false` fails with "law returned false". One that throws fails with the
  thrown error, like any property.
- Top-level `assume` finds the current test case through a zone value. Outside a property it throws
  a `StateError`.
- **Running a property inside a test (0.2, P3).**
  `Future<void> checkProperty(String description, FutureOr<void> Function(TestCase t) body, {Settings? settings, String? reproduce})`
  runs the same reproduce, generate and shrink phases as `property`, inside whatever test calls
  it, and completes with a `PropertyFailure` or `HealthCheckFailure` the same way. It's for test
  bodies that `property` can't make, above all Flutter's `testWidgets`, whose `tester` only
  exists inside its own body: `await checkProperty('…', (t) async { … await
  tester.pumpWidget(…); … })` shrinks a widget-bound failure, where kiri_check's workaround
  (drawing values with `example()` in a loop) can't. Await it. Calling it inside a property body
  is the nested-property misuse error. Its report reads `Reproduce: add reproduce: '…' to
  checkProperty('…')`, and its record's `kind` is `property`.
- **Hooks (0.2, P3).** kiri_check's per-property hooks have no sheriff option, because the
  body already does each job: setup at the top of the body (or `package:test`'s `setUp`, which
  runs once per property), teardown in a `try`/`finally` in the body or `Harness.dispose` for
  stateful, `onFalsify` is the `PropertyFailure` message and the `SHERIFF/1` record, and
  `ShrinkingPolicy.off` and `maxShrinkingTries` are `Settings(phases: [Phase.generate])` and
  `Settings(maxShrinks: n)`. `ignoreFalsify` has no equivalent: a property that may fail is
  `skip:`ped with the reason.

### 2.2 `TestCase`

```dart
abstract interface class TestCase {
  T draw<T>(Generator<T> generator, {String? label});
  void assume(bool condition);
  void note(String message);
  void collect(Object? value, {String label = 'collect'});
  void classify(bool condition, String label);
  void cover(double percent, bool condition, String label);
  void target(double score, {String label = 'target'});  // 0.2, P6
}
```

Unlabelled draws show up as `draw 1`, `draw 2`, and so on. deputy's conventions require a label on
every draw.

- **`target` (0.2, P6).** Records a score to maximise for this case, under `label`. A finite
  score only: NaN or an infinity is a misuse error. Calling it twice with one label keeps the
  higher score. After the generate phase, the target phase (§3.3) hill-climbs on each label's
  best case. A passing property's record lists each label's best score under
  `statistics.target`, and `Verbosity.verbose` prints `target <label>: <best>`.

### 2.3 Settings

```dart
final class Settings {
  const Settings({this.runs = 100, this.seed, this.maxShrinks = 500,
      this.maxSteps = 50, this.phases = Phase.values, this.verbosity = Verbosity.normal,
      this.deadline, this.database});  // deadline and database: 0.2, P6
}
enum Phase { reproduce, explicit, reuse, exhaust, generate, target, shrink }
enum Verbosity { quiet, normal, verbose }

final class Exhaustive {
  const Exhaustive({this.budget = 100000, this.maxSteps = 5, this.mergeStates = true});
}
```

- `maxSteps` is exported with stateful testing (A11). Only `stateful` reads it, and it throws a
  `MisuseError` when `maxSteps` is below 1. Other properties ignore it. `Exhaustive` and
  `Phase.exhaust` are exported in 0.2 (P4). `Exhaustive.budget` below 1 is a misuse error.
  `maxSteps` and `mergeStates` are for stateful exhaustive (A14, built in 0.2 P7).
- `runs` counts valid cases. Cases rejected by `assume` or `where` don't count.
- **`deadline` (0.2, P6)** is a `Duration?`, off by default. A case whose body takes longer fails
  with `DeadlineExceeded` (a `TestFailure`): `case took 312ms, longer than the deadline of
  200ms`. While shrinking, a candidate counts only if it exceeds the deadline too. When the shrunk
  case's fresh replay is faster, since timing varies, the shrink's own error is reported. Under
  Flutter's fake async, the time measured is real time.
- **`database` (0.2, P6)** is a `bool?`. `null` means on when the environment allows it: on the
  VM, unless `SHERIFF_DB=off` (or `0`, `false`); never on the web, which has no files. `true` or
  `false` overrides that. See §3.7.
- `SHERIFF_DB` also takes a directory, which then holds the database instead of the default.
- **Explicit examples (0.2, P6, D43).** `forAll1`–`forAll4` take `examples:`, a list of the
  inputs as `forAll1` values or `forAll2`–`forAll4` records: `examples: [(0, ''), (-1, 'x')]`.
  `property` and `checkProperty` take `examples:` as a list of maps from label to value:
  `examples: [{'xs': <int>[]}]`. In an example, a draw whose label is in the map returns that
  value, unchecked against the generator, and the generator isn't called. A top-level draw whose
  label isn't in the map is a misuse error naming the label; a nested draw (inside `composite` or
  `flatMap`) whose label isn't there runs as a replay with no prefix, so it takes its simplest
  value. A value of the wrong type is a misuse error. The explicit phase runs every example
  first. A failing example is reported at once, unshrunk, as `Explicit example 2 of 3 failed.`
  with its values and no reproduce line. Examples don't count toward `runs`, and `stateful`
  doesn't take them.
- Environment overrides are read on the VM only: `SHERIFF_SEED` (hex), `SHERIFF_RUNS` and
  `SHERIFF_REPORT=json`. Under `flutter test`, the same names also work as `--dart-define` values.
  When both are set, the environment variable wins. On the web, settings come only from code.

### 2.4 Generators

| Generator | Shrinks toward | Exhaustible |
|---|---|---|
| `integers({int? min, int? max})` | 0, or the bound nearest 0 | when both bounds are given (D23) |
| `booleans()` | `false` | yes |
| `doubles({double? min, double? max, bool? allowNaN, bool? allowInfinity})` | 0.0, then whole numbers | no |
| `strings({String? alphabet, int minLength = 0, int? maxLength})` | shorter, then the alphabet's first character | with `maxLength` |
| `characters({String? alphabet})` | the alphabet's first character | yes |
| `lists(Generator<T> of, {int minLength = 0, int? maxLength, bool unique = false, Object? Function(T)? uniqueBy})` | shorter, then simpler elements | with `maxLength` and exhaustible elements |
| `sets(...)`, `maps(Generator<K>, Generator<V>, {...})` | as `lists` | as `lists` |
| `tuples2(a, b)` … `tuples8(...)` | each part | when every part is |
| `just(value)` | n/a | yes |
| `sampled(List<T> values, {List<double>? weights})` | the first value | yes |
| `enums(List<E> values)` | the first value | yes |
| `oneOf(List<Generator<T>> generators, {List<double>? weights})` | the first generator | when every option is |
| `nullable(Generator<T> g)` | `null` | when `g` is |
| `recursive(base, extend, {int maxDepth = 5})`, `deferred(() => g)` | the base case | no |
| `bigInts({BigInt? min, BigInt? max})` (0.2, P1) | 0, or the bound nearest 0 | when both bounds are given |
| `durations({Duration? min, Duration? max})` (0.2, P1) | zero, or the bound nearest zero | when both bounds are given |
| `dateTimes({DateTime? min, DateTime? max, bool utc = true})` (0.2, P1) | 2000-01-01T00:00:00Z, or the bound nearest it | no |
| `bytes({int minLength = 0, int? maxLength})` (0.2, P1) | shorter, then zero bytes | with `maxLength` |
| `runes({int min = 0, int max = 0x10FFFF})` (0.2, P1) | `min` | yes |
| `uris({List<String> schemes = const ['http', 'https']})` (0.2, P1) | `http://a` (the first scheme, host `a`, nothing else) | no |

- Combinators: `.map`, `.flatMap`, `.where` (tries 3 times, then rejects the case), and
  `composite((t) => ...)`. To write a custom generator, use `composite`.
- `T example({int? seed})` (0.2, P3) draws one value outside a property, to look at what a
  generator makes or to build a fixture. It uses a mid-run case (edge bias 0.2, collection mean
  5), draws again with the next seed when `where` rejects the case, up to 100 times, and then
  throws a `StateError`. A missing seed is the time in microseconds plus a counter, so calls in a
  row differ. Values from `example()` aren't shrunk or reproduced, so a test draws with `t.draw`
  instead; calling `example()` inside a property body is a misuse error whose fix is `t.draw`.
- `allowNaN` and `allowInfinity` default to `true` when the matching bound is missing, and to
  `false` otherwise.
- The default alphabet is printable ASCII, starting with `a`, plus a few awkward characters:
  `\u0000`, `\t`, `é`, and an emoji made of a surrogate pair.
- Every generator has a `String get bounds` for exhaustive wording, e.g. `integers 1–5`,
  `lists up to 3`, `one of {0, 1, 5, 99}` or `every Promo`.
- `strings` and `characters` also take `bool unicode = false` (0.2, P1). With `unicode: true`,
  each character is a Unicode scalar value (any code point but a surrogate) instead of a
  character of the alphabet, and giving an `alphabet` too is a misuse error. Each character
  draws a class first, then a code point in it: ASCII, then the Basic Multilingual Plane, then
  all of Unicode, so ASCII, accented letters, CJK and characters outside the BMP (surrogate
  pairs in a Dart `String`) all show up. Within ASCII the order starts at `a`, so a string
  shrinks toward `a`s, as with the default alphabet. Lengths count code points. Bounds text:
  `strings unicode`, `strings unicode up to 4`, `characters unicode`.
- The 0.2 generators (P1), in detail:
  - **`bigInts`** is an origin (0, or the bound nearest 0) plus or minus a magnitude, with a
    sign choice when both directions are open. A magnitude that can be at most 2^53 − 1 is
    one `int` draw, so it's exact on JS and the shrinker's binary search finds the smallest
    failing value. Past that, the low 53 bits are one `int` draw, and when they're at least
    2^52 a 0-or-1 `int` choice (1 one time in eight) makes the magnitude wide: a bit length k
    from 54 up, then the bits between the low 53 and the top bit, as 32-bit limbs from the
    most significant down. When the shrinker binary-searches the low bits below 2^52, the wide
    part drops away, so a failure that holds below 2^53 shrinks to the smallest failing value.
    One that needs more shrinks to the smallest failing bit length, within a factor of 2: a
    choice holds at most 64 bits, so the shrinker can't binary-search the whole magnitude (a
    later engine change could). Limbs stay at or below the bound's while the limbs above equal
    the bound's.
    A missing bound means no limit on that side, and an unbounded side reaches 2^256. Bounds
    text as `integers`: `bigInts`, `bigInts from 1`, `bigInts 0–255`.
  - **`durations`** is `integers` over microseconds: a missing bound means no limit (on JS,
    ±2^53 µs, about 285 years), and edge values include zero, ±1 µs and the bounds. Bounds
    text: `durations`, `durations from 0:00:00.000000`, `durations 0:00:00.000000–1:00:00.000000`.
  - **`dateTimes`** compares bounds as instants. The defaults are 0001-01-01T00:00:00Z and
    9999-12-31T23:59:59.999999Z. It draws the UTC fields one at a time, year (as an offset from
    2000), month, day, hour, minute, second, millisecond, microsecond, and keeps each inside
    the bounds while the fields before it equal the bound's. Every field favours its edges, so
    random cases hit month ends, February 29, midnight and the last microsecond of a day. With
    `utc: false` the same instant comes back as local time (`toLocal()`), so a seed gives the
    same instant everywhere but local fields depend on the machine's time zone. On the web,
    `DateTime` has no microseconds, so the microsecond field is drawn and dropped. Bounds text:
    `dateTimes`, or `dateTimes <min ISO 8601>–<max ISO 8601>` when a bound is given.
  - **`bytes`** draws a `Uint8List`, each byte an `int` draw from 0 to 255. Bounds text as
    `lists`: `bytes`, `bytes up to 16`.
  - **`runes`** draws a Unicode scalar value from `min` to `max`, skipping the surrogates
    (U+D800–U+DFFF): an index into the scalars of the range, so it shrinks toward `min`. A
    bound outside 0–0x10FFFF, `min` greater than `max`, or a range of surrogates only is a misuse
    error. Bounds text: `runes`, or `runes U+0041–U+005A` when a bound is given.
  - **`uris`** draws a hierarchical URI with a host: a scheme from `schemes`, a host of one to
    three labels (lowercase letters and digits, one to eight each), an optional port, zero to
    three path segments, zero to two query parameters and an optional fragment. Path, query and
    fragment text includes characters that need percent-encoding, and the `Uri` constructor
    encodes them. An empty `schemes` or a scheme that isn't `[a-zA-Z][a-zA-Z0-9+.-]*` is a misuse
    error. Bounds text: `uris http, https`. Not covered: `file:`, `mailto:` and `data:` URIs.
- **Ready-made variants (0.2, P2).** A bound already says most of what other libraries give a
  name to, so sheriff adds names only where a bound can't say it as clearly:
  - `lists` takes `unique: true` (no two elements equal) or `uniqueBy: (e) => key` (no two
    elements with equal keys; implies `unique`). It draws each element up to 3 times, as `sets`
    does, keeps the list order, and rejects the case when all 3 repeat, with the same message
    as `sets` (spec §3.4) naming `lists(of, unique: true, maxLength: n)`. Bounds text:
    `unique lists up to 3`.
  - `Alphabet` holds named alphabets as `String` constants, to pass as `alphabet:` or to join:
    `lowercase`, `uppercase`, `letters`, `digits`, `alphanumeric`, `hexDigits`, `octalDigits`,
    `binaryDigits`, `symbols` (ASCII punctuation and symbols), `whitespace` (space and tab),
    `newlines` (`\n` and `\r`), `printableAscii` (U+0020–U+007E) and `ascii` (U+0000–U+007F).
    Each lists its characters in code-point order, except that `alphanumeric` and `letters`
    put lowercase first, so strings shrink toward `a`, or `0` for the digit alphabets.
  - Fixed-width integers and non-empty collections stay bounds: `int8` is
    `integers(min: -128, max: 127)`, `positiveInt` is `integers(min: 1)`, `nonEmptyList(g)` is
    `lists(g, minLength: 1)`. The sheriff README's migration table maps every glados and
    kiri_check generator to one sheriff call.
- **Generators by type (0.2, P5, D42).** `Generator<T> generatorFor<T>()` returns the generator
  registered for `T` with `void registerGenerator<T>(Generator<T> generator)`, or else sheriff's
  default. Defaults, each the generator called with no arguments: `bool`, `int`, `double`,
  `String`, `BigInt`, `DateTime`, `Duration`, `Uri` and `Uint8List`; each also as `T?`
  (`nullable`) and, but for `Uri` and `Uint8List`, as `List<T>` (`lists`). Lookup is by exact
  `Type`, so `List<Cart>` needs its own registration. A type with neither is a misuse error whose
  fix is the `registerGenerator<T>(composite((t) => ...))` call. Registration is global: do it in
  `main` before declaring the properties that use it.
- Not yet: `emails`, `uuids`, `fromRegex` (design §4), and Unicode categories (kiri_check's
  `CharacterSet.letter(utf8)` and the like).

### 2.5 Stateful testing

Flutter's `widgets.dart` (and `material.dart`) also exports an `Action`. A widget test file that
names sheriff's `Action` imports Flutter with `hide Action` (D38):

```dart
import 'package:flutter/material.dart' hide Action;
import 'package:sheriff/sheriff.dart';
```

```dart
abstract class Behaviour<M, S> {
  Harness<S> get harness;
  M initial();
  List<Action<M, S>> get actions;
  List<Invariant<M, S>> get properties;
  List<Pool<Object?>> get pools => const [];
  List<Action<M, S>> get initialActions => const [];  // 0.2: kiri_check's Initialize
  List<Action<M, S>> get finalActions => const [];    // 0.2: kiri_check's Finalize
}

final class Harness<S> {
  Harness({required FutureOr<S> Function() create, FutureOr<void> Function(S sut)? dispose});
}

/// Made with [action]. Opaque to users.
abstract final class Action<M, S> { String get name; }

Action<M, S> action<M, S, A>(String name, {
  bool Function(M model)? precondition,
  A Function(TestCase t)? args,
  required FutureOr<Object?> Function(S sut, A args) run,
  FutureOr<void> Function(M model, A args)? update,
  FutureOr<void> Function(M model, A args, Object? result)? postcondition,
});

final class Invariant<M, S> {
  Invariant(String name, FutureOr<void> Function(M model, S sut) check);
}

final class Pool<T> {
  Pool(String name);
  void add(T value);
  Generator<T> draw();     // reuses values
  Generator<T> consume();  // removes the drawn value
  bool get isEmpty;
}

@isTest
void stateful<M, S>(String description, Behaviour<M, S> behaviour,
    {Settings? settings, Exhaustive? exhaustive, String? reproduce, /* test params */});
```

- **Stateful exhaustive (A14, 0.2 P7).** `stateful(…, exhaustive: Exhaustive(maxSteps: 5))`
  runs the exhaust phase over action sequences: the §3.6 walk over the case's choices (whether to
  take another step, which enabled action, its arguments) checks every sequence of up to
  `Exhaustive.maxSteps` steps, whose arguments must be bounded, and every case runs up to that
  many steps. With `mergeStates` (the default), a case that reaches a model state another path
  already reached in as few steps or fewer stops there, as a pruned branch: states are told
  apart by the model's `toString()`, so a model left with the default `Instance of …` isn't
  merged. The wording is `held in every reachable state within 5 steps (16 states, merged by
  model).`, or `(… action sequences)` without merging.
- **Swarm testing (A15, 0.2 P7).** Each random stateful case turns about half its actions off
  (each one with probability ½, from the case's own PRNG), as it draws the D36 weights. When every
  action whose precondition holds is off, they all come back for that step. As with the weights,
  only the chosen index is recorded, so replay, shrinking and reproduce strings don't see it.

- **Why `action(...)` and not an `Action(...)` constructor (D25):** inside a
  `List<Action<M, S, Object?>>`, Dart infers an action's argument type from the list, not from
  `args`, so `run: (sut, by) => sut.add(by)` fails to compile. A generic function returning a
  non-generic `Action<M, S>` lets Dart infer `A` from `args`. This was checked with the Dart 3.13
  analyzer.
- Values that later actions use (ids, keys) go into a pool from `run`. A pool is empty at the start
  of every case. An action that draws from a pool needs `precondition: (_) => !ids.isEmpty`.
  `draw()` and `consume()` record the value's index in the pool as an integer choice, so a pool
  value shrinks toward the one added first. A pool also empties itself when a new case first uses
  it, so one missing from `Behaviour.pools` still starts each case empty.
- One case runs like this. Create the SUT and `initial()`, and check every invariant. Then repeat
  up to `maxSteps` times: evaluate every precondition on the model, draw "another step?" (a
  boolean), pick one of the enabled actions (an integer index into the enabled ones), draw its
  args, run, update, check the postcondition, then check every invariant. Dispose of the SUT in a
  `finally`. Each step is a span labelled `step` that holds all of its choices, from "another
  step?" on, so the shrinker removes steps by deleting spans.
- Because the index counts only enabled actions, replay and shrinking never run a disabled
  action: an index past the end is clamped to an enabled one (§3.3).
- **Generate phase.** "Another step?" is `true` with probability 1 − 2⁻¹⁶, so random cases nearly
  always run `maxSteps` steps, as in Hypothesis. `false` stays the simplest value, so the shrinker
  can end a sequence early. Each case gives each action a weight `1 / 2^k`, with `k` drawn
  uniformly from 0 to 8, and picks among the enabled actions in proportion to their weights. Some
  cases then run one action far more than another, which reaches states that need long runs, such
  as the counter's total above 100 (§9). The weights come from the PRNG only inside the index
  choice's generate step, so replay and reproduce strings don't see them.
- **How a case fails.** The report names the step and the check that failed, and the shrinker
  keeps a candidate only when the same check fails (an invariant's name, or an action's
  postcondition, run, update, args or precondition), as well as the same exception type (§3.3).
  An error from `dispose` after the case already failed is dropped, so the original error is
  reported.
- Misuse errors (§10.1): a behaviour with no actions, `action('')`, an action whose argument type
  isn't nullable and that has no `args`, no enabled action, and a draw from an empty pool.
- **Fixed steps (0.2).** `initialActions` run first in every case, in order, before the random
  steps, and `finalActions` run last, after them. Each is a full step: its arguments are drawn,
  `run`, `update`, the postcondition and every invariant run, and the report lists it with the
  random steps, numbered with them. A fixed action whose precondition is false is skipped. They
  don't count toward `maxSteps`. kiri_check's `Sequence` needs no counterpart: one action's `run`
  makes several calls.

## 3. Engine internals

### 3.1 PRNG (design §3.2)

- xoshiro128**, seeded through splitmix32. State is four 32-bit words. Seeding (ticket A3):
  only the seed's low 32 bits count. They start a splitmix32 generator whose first four outputs
  become the state. Each output, all mod 2^32: `z += 0x9E3779B9; x = z; x ^= x >>> 16;
  x *= 0x21F0AAAD; x ^= x >>> 15; x *= 0x735A2D97; x ^= x >>> 15`. The mixer is the
  `[16 21f0aaad 15 735a2d97 15]` hash from hash-prospector.
- Only 32-bit operations. After every `<<`, mask with `& 0xFFFFFFFF`. Multiply with a `mul32`
  helper that splits into 16-bit halves, like `Math.imul`, because `x * c` is inexact on JS once
  the product passes 2^53.
- `nextDouble()` builds 53 bits from two outputs: `((a >>> 5) * 67108864 + (b >>> 6)) / 2^53`.
- Each property gets its own stream: `seed XOR fnv1a32(description)`. Never use
  `String.hashCode`, which differs between platforms.
- Golden test: the first 8 outputs for seeds `0`, `1` and `0xDEADBEEF`, identical on VM, Chrome and
  wasm.

### 3.2 Choices (design §3.1)

```dart
sealed class Choice { }  // IntegerChoice(min, max, value, unbounded)
                         // BooleanChoice(p, value), FloatChoice(min, max, allowNaN, allowInfinity, value)
```

- `bytes` isn't needed in v0.1. Strings are integer choices that index into the alphabet.
- The simplicity order for integers runs 0, 1, -1, 2, -2, … after clamping into `[min, max]`. For
  booleans `false` comes first. For floats: finite before infinite before NaN, then whole numbers
  before fractions, then smaller magnitude, then positive before negative.
- Collections draw a "continue?" boolean before each element. It's forced `true` below `minLength`
  and forced `false` at `maxLength`. A forced choice is recorded but never shrunk. This makes
  exhaust mode enumerate lengths 0 to `maxLength` with no extra code.
- **Edge bias (D7).** In the generate phase, an integer draw picks an edge value with probability
  0.5 for the first 10% of cases and 0.2 after that. The edge values, kept only if inside the
  range, are: `min`, `min + 1`, -1, 0, 1, `max - 1`, `max`, and ±2^k and ±(2^k − 1) for
  k in {8, 16, 31, 32, 53, 63}. Otherwise it picks a bit width from {8, 16, 32, 64} and draws
  uniformly within it, clamped to the range. Doubles mix in 0.0, -0.0, ±1, the bounds,
  `double.minPositive`, `double.maxFinite`, NaN and ±∞ when allowed. Collections use a mean length
  of 2 during the first 10% of cases, then grow linearly to a mean of 20. The runner stores that
  mean on `ConcreteTestCase.collectionMean` (default 2). Generators read it for the continue
  choice. A generator that can't be exhausted calls `noteUnboundedDraw(hint)` while its span is
  open. The hint names the bound to add, such as `give maxLength`, and the exhaust phase reads
  the case's `unboundedDraws`.
- `sampled` and `oneOf` record an integer index. In the generate phase the index is uniform, or
  follows the weights. Integer edge bias stays off this choice, so each entry keeps the probability
  the weights describe. Replay, shrinking and the exhaust phase still see an integer choice: the
  first entry is simplest, and every index can be walked.
- **Ints on JS (D35):** unbounded integer draws stay within ±2^53 on JS. The VM, Android, iOS and
  wasm draw the full 64-bit range. The report records the platform.

### 3.3 Running a property

1. **reproduce:** if `reproduce:` is given, replay only that choice sequence, then pass or fail
   with it. Nothing else runs.
2. **explicit:** run each of the `examples:` (§2.3, 0.2).
3. **reuse:** replay the failures the database holds for this property (§3.7, 0.2).
4. **exhaust:** only with `exhaustive:` (§3.6).
5. **generate:** draw cases until `runs` valid ones pass, or one fails.
6. **target:** only when some case called `t.target` (0.2). For each label, starting from its
   best case, mutate one choice at a time and keep a mutant whose score for that label is
   higher. Each mutation picks a random integer or float choice in the case and moves it by a
   random step of ±1, ±2, ±4 … up to a quarter of its range, clamped; a boolean flips. The phase
   runs `runs ~/ 2` cases in all (at least 10), shared across labels round-robin, and stops early
   for a label after 20 mutants in a row bring no gain. A failing mutant is shrunk and reported
   like any failure. The tested wording still counts only generate-phase cases.
7. **shrink:** see §3.5.

- **Replay rules.** A replayed value that no longer fits its constraints is clamped into range.
  Once the prefix is used up, every further draw takes its simplest value. A case that makes more
  than 8,192 choices stops as an *overrun* and counts as invalid.
- **Failure.** A body that throws, or a law that returns false, makes the case *interesting*.
  During shrinking, a candidate counts only if it fails with the same exception type as the
  original, and, in a stateful property, in the same check (§2.5). This stops the shrinker from
  sliding onto a different bug.
- **Misuse.** A misuse error (§10.1) fails the test at once during generation, and when replaying a
  reproduce string. During shrinking, a candidate that hits one is rejected instead, so the
  failure the generated case found is the one reported.
- **Reporting a failure.** sheriff runs the shrunk case once more to get a fresh error and stack
  trace. It then throws a `PropertyFailure` whose message is the original error followed by the
  §4.1 report, using `Error.throwWithStackTrace` with the original stack.
- **Async.** The runner is async from end to end, and every body is awaited.

### 3.4 Health checks (M3)

| Check | Fails when | Message names |
|---|---|---|
| filter | invalid cases exceed `max(50, 10 × valid)` | the `where`, `assume`, set or map that rejected the most cases: `` `.where` on `n` `` by its draw's label, `` `assume` at cart_test.dart:12 `` by its line (on the VM; just `` `assume` `` where the stack trace names no Dart file) |
| too large | more than 10% of cases overrun | the label of the largest draw, skipping stateful `step` spans; for a stateful property, also `Settings(maxSteps: …)` with half the steps |
| cover | at the end of the generate phase, a `cover(percent, condition, label)` held in fewer than `percent`% of the valid cases, rounded up | each such label, as `t.cover(10, ..., 'long lists') held in 3 of 100 cases, and needs 10.` |
| unbounded (exhaust only) | a draw with no bounds is reached | the label, and the bound to add, e.g. "label `xs`: give `maxLength` to enable exhaustive mode" |

A set or map rejects its case when 3 draws in a row give an element or key it already holds. When
the filter check blames one, and its element or key generator can produce fewer distinct values
than its `minLength` or `maxLength` allows, the message says how many, and gives the call with the
`maxLength` that fits, e.g. `maps(keys, values, maxLength: 3)` for three keys. Otherwise it gives
the length the set or map had reached.

Health checks throw `HealthCheckFailure`. "Too slow" waits for v0.2.

### 3.5 Shrinker (design §3.4)

The passes run in this order and repeat until a full round changes nothing, or `maxShrinks`
accepted steps have been made:

1. Delete spans, largest first. Then delete runs of 8, 4, 2 and 1 consecutive choices.
2. Zero spans: replace every choice in a span with its simplest value.
3. Minimise each integer by binary search toward its simplest value.
4. Simplify floats: toward 0, then truncate to a whole number.
5. Reorder: sort adjacent spans that share a label.
6. Redistribute: for pairs of nearby integers, move value from one to the other while keeping the
   sum the same. Then, for each integer, move as much value as fits toward its simplest value into
   the next integer with the same label, however far apart. The label is the innermost span's.
7. Delete and redistribute: delete a span, largest first, and add the value of each integer in it
   to the nearest integers outside it with the same label, as much as each can take, so each
   label's sum stays the same. Each span is also tried with the unforced boolean just before it,
   a collection's "continue?" choice. Plain deletion stalls when a failure needs a total and
   every value is at its bound: a list of `integers(min: 1, max: 10)` that must sum past 100, or
   the counter's adds (§9). This pass shrinks both to `[1, 10, …, 10]`, eleven values.

A candidate is accepted only if it's interesting (§3.3) and smaller in shortlex order: fewer
choices first, then lexicographically smaller by the simplicity order.

### 3.6 Exhaust phase (design §3.5; A12, built in 0.2 as P4)

- **Order (D22).** Walk the choice tree depth-first, simplest value first. After each run, mark its
  leaf done and backtrack to the deepest choice that still has an untried value. This order isn't
  shortlex, so the first failure found is shrunk like any other failure.
- **Representative sets (D23).** A bounded integer draw with more than 64 possible values is
  enumerated as its representative set: `min`, `min + 1`, -1, 0, 1, `max - 1` and `max`, keeping
  only the values inside the range. The report names the exact set used for each label.
- **Budget** counts test-case runs. When the budget runs out first, the verdict stays `tested`,
  and the wording gives the number explored and an estimate of the total, from Knuth's tree-size
  estimator over 100 random probes. The generate phase then runs as usual. A probe that fails is
  shrunk and reported like any other failure.
- **Walk.** Each case replays a prefix of choices and takes the simplest value past it. After a
  case, the deepest choice with a value not yet tried moves to its next value, simplest first,
  and every choice after it is dropped. The walk is complete when no choice has a value left.
  A forced choice has only its own value. A float choice can't be walked: `doubles` already notes
  its draw as unbounded.
- **Verdict.** When the walk completes and no case failed, the property gets the exhaustive
  verdict and the generate phase doesn't run. The wording lists each top-level label with its
  generator's `bounds`, in the order first drawn; a label with a representative set adds `at its
  representative values {…}`. `N` counts the valid cases. `evidence.exhaustive.bounds` holds
  the same label-to-text map.
- **Pruned branches.** A branch pruned by `assume` or `where` counts as explored.
- **Stateful exhaustive (stretch).** Search breadth-first over step sequences up to
  `Exhaustive.maxSteps`, replaying each prefix on a fresh SUT. With `mergeStates`, a model state
  seen before at the same or a smaller depth is not expanded again. The report says "states merged
  by model".

### 3.7 Failure database (0.2, P6; design §3.3)

- **Where:** `.dart_tool/sheriff/database/` under the working directory (the package root under
  `dart test` and `flutter test`), or the directory `SHERIFF_DB` names. The code that touches
  files sits behind a conditional import, so `sheriff/lib` stays free of `dart:io` on the web.
- **Key:** one file per property, named by the 8-hex-digit FNV-1a hash of `<declarer>
  <description>`, holding one reproduce string per line, at most 10.
- **Save:** when a property fails, the shrunk case's reproduce string is added to its file,
  unless already there. A health check saves nothing.
- **Reuse:** before exhaust and generate, each saved string is replayed. One that still fails is
  shrunk and reported like any failure, so a fixed seed or a new seed alike see the old bug
  first. One that passes, or no longer decodes, is removed. When every saved string passes, the
  property carries on as usual.
- **Misuse and I/O:** a file that can't be read or written is skipped silently; the database
  never fails a property.

## 4. Report

### 4.1 Human output

```
Falsified after 37 cases, shrunk 112 times.
  xs = [0, -1]
Reproduce: add reproduce: 'sheriff1:AAEC…' to property('reverse twice is identity')
```

Notes from `t.note` follow the values, one per line, each cut at 500 characters like a value:

```
Falsified after 3 cases, shrunk 5 times.
  xs = [0, -1]
  note: sorted = [-1, 0]
Reproduce: …
```

The notes are the reported case's, after shrinking. The JSON record's `failure.notes` holds them
in full. A passing property prints none of them.

Stateful failures list the steps instead of labelled values:

```
Falsified after 12 cases, shrunk 40 times.
  1. increment(by: 10)
  2. reset()
  invariant 'value matches model' failed after step 2
```

A step lists the values its `args` drew, as `label: value`, or just the value for a draw with no
label. The line after the steps says how the case failed, always with its step, since the list
may be cut at 50:

| Failed in | Line |
|---|---|
| an invariant | `invariant '<name>' failed after step N`, or `… failed before any step` |
| a postcondition | `postcondition of <action> failed at step N` |
| `run` | `<action> threw at step N` |
| `update`, `args`, a precondition | `update of <action> threw at step N`, and likewise |
| the harness | `harness create threw`, `harness dispose threw` |
| `initial()` | `initial() threw` |

### 4.2 JSON records (D21)

When `SHERIFF_REPORT=json`, every property prints exactly one line: `SHERIFF/1 ` followed by a
JSON object. deputy reads these lines from the `print` events of `dart test --reporter json` (or
`flutter test --reporter json`), which carry the test's `testID`. sheriff never writes files.

To find a property in the user's code, deputy uses the `testStart` event's `root_url` and
`root_line`. Its `url` and `line` point inside sheriff, because sheriff is what calls `test()`.
(Checked on Flutter 3.47.9 and Dart 3.13.7, 2026-12-17.)

```json
{
  "schema": 1,
  "property": "discount never exceeds subtotal",
  "kind": "property | forAll | law | stateful",
  "status": "passed | failed | healthCheck",
  "verdict": "tested | exhaustive | null",
  "wording": "held for all 33,684 cases: cart = …, code = every Promo",
  "evidence": {
    "cases": 33684, "invalid": 12, "seed": "4f2a9c11", "platform": "vm | js | wasm",
    "exhaustive": {
      "complete": true, "explored": 33684, "estimatedTotal": null,
      "bounds": {"cart": "lists up to 3", "cart.price": "one of {0, 1, 5, 99}", "code": "every Promo"},
      "statesMerged": false
    }
  },
  "failure": {
    "error": "Expected: <= 5 Actual: 6", "errorType": "TestFailure",
    "counterexample": [{"label": "cart", "value": "Cart([Item(1, 1)])"}],
    "steps": null, "stepFailure": null, "notes": [],
    "casesBeforeFailure": 37, "shrinks": 112, "reproduce": "sheriff1:…"
  },
  "statistics": {"collect": {}, "classify": {}, "cover": []},
  "healthCheck": null
}
```

- For `stateful`, `counterexample` is `[]`, `steps` is the list of step texts as in §4.1, such
  as `["increment(by: 10)", "reset()"]`, and `stepFailure` is the line that says how the case
  failed, such as `"invariant 'value matches model' failed after step 2"`. The JSON `steps` list
  is never cut: it holds every step, even past 50, and every value in full. deputy treats each
  step string as opaque text and doesn't parse it. For every other kind, `steps` and
  `stepFailure` are both null.
- `kind` is `property`, `forAll`, `law`, or `stateful`. `forAll1` to `forAll4` all use `forAll`,
  and `law1` to `law4` all use `law`.
- `verdict` is `null` whenever `status` isn't `passed`. `wording` is the verdict sentence when
  `status` is `passed` and at least one valid case ran, and null otherwise. `evidence.exhaustive`
  is null when the run did not exhaust.
- `failure` is `null` unless `status` is `failed`. `casesBeforeFailure` and `shrinks` are the
  counts in `Falsified after N cases, shrunk M times`. `evidence.cases` counts valid cases that
  passed, so on a failure it does not include the failing case. `evidence.seed` is the 8
  lowercase hex digits from §4.3. `evidence.platform` is `vm`, `js`, or `wasm`.
- `healthCheck` is null unless `status` is `healthCheck`. Then it is
  `{"message": "<the health-check text>"}`.
- `error` is the thrown value's `toString()`, with trailing whitespace removed. Counterexample
  values are `toString()` output. The reproduce string, not the JSON, is what replays a case.
  `statistics` stays empty until `collect`, `classify`, and `cover` record anything.
- `statistics.collect` maps each `collect` label to how many valid cases collected each value,
  keyed by the value's `toString()`: `{"length": {"0": 12, "1": 30}}`. Only valid cases count,
  in every record the generate phase prints, so a failure's counts are those of the cases before
  it. Replaying a reproduce string counts nothing. A verbose passing run prints one line per
  label after the wording, values from most to least collected: `  length: 1 (30), 0 (12)`.
- `statistics.classify` maps each `classify` label to the number of valid cases in which its
  condition held at least once: `{"empty": 12}`. `statistics.cover` lists each `cover` label as
  `{"label": "long lists", "percent": 10, "cases": 13, "met": true}`, where `percent` is the
  highest asked for that label and `cases` counts the valid cases in which it held. Verbose runs
  print `  empty: 12 of 100 cases` and `  long lists: 13 of 100 cases (needs 10)`.

### 4.3 Wording (design §8.9)

| Verdict | Template |
|---|---|
| tested | `held on {N} random cases (seed {S}). With 95% confidence, fewer than {300/N}% of generated inputs break it.` |
| tested, budget ran out | the tested template, then `Exhaustive search covered {X} of about {Y} cases before its budget ran out.` |
| exhaustive | `held for all {N} cases: {label} = {bounds}, …` |
| stateful tested | `held on {N} random action sequences of up to {M} steps (seed {S}). With 95% confidence, fewer than {300/N}% of generated sequences break it.` |
| stateful exhaustive | `held in every reachable state within {M} steps ({K} states, merged by model).` |

Numbers use thousands separators, and percentages use two significant figures. With 3 or fewer
cases the bound would be 100% or more, so the confidence sentence is left out, and one case or
step reads in the singular: `held on 1 random case (seed {S}).` No other verdict
text exists anywhere in sheriff or deputy. The exhaustive templates come with A12 and the stateful
ones with A11 (stateful exhaustive with A14), so v0.1 may ship with only the tested ones.

### 4.4 Reproduce strings

`sheriff1:` followed by unpadded base64url of the choices in order. Each choice is a tag byte
(`0` integer, `1` false, `2` true, `3` float) and then its value: zigzag varint for integers, and
8 bytes big-endian for floats. Constraints aren't stored. Replay clamps (§3.3). A change to the
format bumps the version to `sheriff2:`.

## 5. CI

`.github/workflows/ci.yaml` runs on every PR and on `main`. Every job except min-sdk uses Dart 3.11.0,
the workspace's floor (D32).

| Job | Steps |
|---|---|
| check | `dart pub get`, `dart format --set-exit-if-changed .`, `dart analyze --fatal-infos` |
| rules | fail if `sheriff/lib` imports `dart:io` outside `platform/env_io.dart`; fail if `sheriff/lib` uses `Random` from `dart:math`; `tool/sync_skill_examples.dart --check` (§10, A17) |
| skills | `skills_lint` 0.5.2 on `sheriff/skills/` (§10.3). 0.5.3 and later need Dart 3.12. A separate job, so that branch protection can require it on its own. |
| vm | `dart test` in `sheriff`, `deputy` and `examples/cart` |
| web | `dart test -p chrome` and `dart test -p chrome --compiler dart2wasm` in `sheriff`. Not required for v0.1 (D34): the job runs with `continue-on-error`, and branch protection doesn't require it. |
| min-sdk | resolve, analyze and test `sheriff` with Dart 3.5.0, its lowest supported SDK (D30) |
| flutter-compat | on Flutter 3.41.9, whose `flutter_test` pins `test_api` 0.7.10 (R3), run `sheriff/tool/flutter_compat.sh` (ticket A4): it creates a throwaway app, adds `sheriff` as a path dev-dependency, and runs the tests in `sheriff/tool/flutter_compat/` under `flutter test`. It checks that passing properties, `stateful` and a widget test pass silently, that failing ones print a shrunk report and a reproduce string, and that `SHERIFF_SEED`, `SHERIFF_RUNS` and `SHERIFF_REPORT` reach sheriff as environment variables and as `--dart-define` values (§2.3), with the environment variable winning. Not a required check yet. |

## 6. deputy

### 6.1 Commands

```
deputy init     [--agent claude|print|custom] [--ref v0.1.0] [--skills]
deputy doctor
deputy scan     <file|dir>...
deputy brief    <file>              print the brief, for an agent already in a session
deputy generate <file>...           [--agent <name>] [--rounds 3]
deputy verify   [<test file>...]    [--agent <name>] [--rounds 3]
deputy approve  <id>                interactive terminal only (§10.2)
deputy prove    <test file>...      (stretch)
```

Every command takes `--json` (§10.2). Exit codes: 0 means everything ran and passed, 1 means a
test failed (a property found a counterexample or failed its health check, or a plain test
failed), 2 means the tests don't compile or load (with `--agent`,
the agent didn't fix them within `rounds`), 3 means a guard or lock violation, 4 means a
blocking problem in the setup (`doctor` found one, or a command hit one: no package, a missing
SDK, a tool deputy ran failed or ran past its timeout), 64 means a usage error (the command line or `deputy.yaml` is wrong, or the command can't run that way:
not implemented yet, or it needs a terminal), and 70 means a bug in deputy.

- **Installing deputy** (D29): `dart pub global activate --source git
  https://github.com/a-ghazaly3/sheriff.git --git-path deputy --git-ref v0.1.0`. deputy is
  never added to the app.

- **Flutter packages.** deputy treats a package as a Flutter package when its pubspec depends on
  the `flutter` SDK. It then runs `flutter pub`, `flutter analyze` and `flutter test` in place of
  the `dart` commands. `flutter test` also gets `--dart-define=SHERIFF_REPORT=json`. `flutter
  analyze` has no machine format, so deputy reads its text lines (`error • <message> •
  <file>:<line>:<column> • <code>`). Formatting always uses `dart format`, which Flutter ships.
- **`init`** writes `deputy.yaml`, adds sheriff as a git dev-dependency (D24), and with `--skills`
  installs the skills (§10.3). Running it again changes nothing that's already set up:
  `dart pub add 'dev:sheriff:{"git":{"url":"https://github.com/a-ghazaly3/sheriff.git","path":"sheriff","ref":"v0.1.0"}}'`.
  (Dart 3.13's pub rejects `--dev` combined with a descriptor, so the section goes in the
  `dev:` prefix. The descriptor follows a colon: Dart 3.11's pub, in Flutter 3.41, reads
  `sheriff@{…}` as a version constraint and fails.) `--ref` defaults to the ref deputy was built from: `main` between releases, and the
  release's tag in a release commit (`v0.1.0` in v0.1.0). init never changes an existing `deputy.yaml` or sheriff dependency: when `--agent` or an
  explicit `--ref` asks for something else, it fails with `init.agent_differs` or
  `init.sheriff_differs`, and the hint gives the command that makes the change.
- **Preconditions.** `generate` and `verify --agent` need a git work tree with no uncommitted
  changes outside `test/`, so the guard can always restore a file. Untracked files count, staged changes
  count (a staged rename counts its source path too), and so does a repository with no commit
  yet. Paths the guard skips (§6.6) and `deputy.lock` don't. The package may sit anywhere in the
  repository; only its own files are checked. `generate --agent print`, `verify` without
  `--agent` and `verify --agent print` run no agent, so they need no git. A run with an agent also
  needs a `pubspec.lock` (§6.7). Errors: `git.no_work_tree`, `git.uncommitted_changes` and
  `package.no_lockfile` (exit 4). The hint for uncommitted changes says to
  review the changes with `git status` and `git diff`, commit only one's own, and drop what an
  earlier agent run left (`git restore --staged --worktree --source=HEAD -- <path>`, which also
  drops a staged change); it never suggests committing or stashing everything. Files in the
  package, `test/` included, that git's index marks skip-worktree or assume-unchanged
  (`git ls-files -v`) are `git.index_flags` (exit 4), since git hides their changes; the hint
  clears the flags.

### 6.2 `deputy.yaml`

```yaml
agent: claude          # claude | print | custom
command: null          # custom only, e.g. "my-agent --prompt-file {brief}"
rounds: 3
tests: test/sheriff    # where generated tests go
claude:
  model: null
  max_budget_usd: 5
```

### 6.3 `scan`

`scan` reads each file with `package:analyzer` and writes `.dart_tool/deputy/scan.json` (schema
version 1, the same `deputy.scan/1` document `--json` prints), plus a text summary. It runs in the
package root, like every command. Each target must be inside that package and not in a package
nested in it. A directory is scanned recursively, skipping hidden directories, `build/`, nested
packages and generated files (`.g.dart`, `.freezed.dart`, `.mocks.dart`). Errors:
`target.not_found`, `target.not_dart`, `target.no_dart_files` and `target.outside_package` exit 64.
`target.syntax_error` exits 4. A file with other analysis errors, such as an unresolved import, is
still scanned, with a warning and an `analysisErrors` count.

The analyzer reads the `dart:` libraries from a Dart SDK. deputy looks next to its own executable
(right under `dart run`), then in `DART_SDK` (a value that isn't an SDK, such as a version, gets a
warning on stderr and is skipped), then in the package's `.fvm/flutter_sdk/bin/cache/dart-sdk`,
then through `dart` or `flutter` on `PATH`, following links (a Flutter SDK's Dart SDK is
`bin/cache/dart-sdk`). A deputy built with `dart compile exe` needs one of the last three. Without
an SDK, scan fails with `tool.not_found` (exit 4); the hint says `DART_SDK` must hold `bin/dart` and
`lib/_internal/`, and gives the Flutter path.

- **Declarations:** public top-level functions and getters, classes and enums, and their public
  methods, getters and operators. Setters, abstract and external members aren't listed, and
  neither are `==`, `hashCode`, `toString`, `noSuchMethod` or `compareTo`, which the class-level
  patterns cover. A named constructor is listed only when a round-trip pair uses it
  (`Cart.fromJson`).
- **Purity is "likely"** when the body has none of these: an assignment to a field or to a
  top-level variable, a change in place to a field, a top-level variable or a parameter (a
  `dart:core` or `dart:collection` mutator such as `add` or `sort`, or `[]=`), a reference to a
  non-final top-level or static variable, a `dart:io`, `dart:html`, `dart:ffi` or `dart:isolate`
  API, `print`, `debugPrint`, `DateTime.now`, `Random`, `Stopwatch`, anything from `dart:async`
  (`Future`, `Stream`, `Timer`), `await`, an `async` body, or a `Future` or `Stream` result. A call
  to an impure function in a scanned file makes the caller impure too. A constructor's writes to
  its own fields don't count. Each piece of evidence is reported with its line.
- **Patterns:**
  - *round-trip*: name pairs `encode`/`decode`, `toJson`/`fromJson`, `serialize`/`deserialize`,
    `parse`/`format`, `compress`/`decompress`, `encrypt`/`decrypt`, as whole words of a longer name
    too (`cartToJson`/`cartFromJson`), in the same class or both top-level. The forward function
    is listed first.
  - *idempotence*: names containing `normalize`, `sanitize`, `canonical`, `trim`, `dedupe`, `sort`
    (also `-ise` spellings and `dedup`), whose result can be applied again: it returns the type of
    its first parameter, or a method returns its own class or `void`
  - *ordering*: implements `Comparable`, or has `compareTo`; or a comparator `(T, T) → int` with
    the word `compare` in its name
  - *equality laws*: overrides `==` and `hashCode`, or `==` alone (equal values may then hash
    differently)
  - *commutativity*: a function `(T, T) → T`, or a method `(T) → T` on `T`, with the word `add`,
    `merge`, `union`, `combine`, `max` or `min` in its name
  - *model-based*: a class with mutable fields (or a `final` collection its methods change in
    place) and at least two public methods that change them, directly or through methods of the
    same object
  - *invariant*: every other pure function, method or getter
- **Reach (design §7.1),** checked in this order, for the inputs a property generates (the
  receiver of an instance member, then the parameters):
  - *exhaustive-ready*: every parameter type is `bool`, an enum, `int`, `String`, a `List` or
    `Set` of those, or a record, `final`-field class or sealed class built from them. `T?`
    qualifies when `T` does, and so does an unbounded type parameter. A class whose own methods
    change its fields in place doesn't, nor does a recursive one.
  - *provable*: pure, synchronous, and every type, results included, is in design §8.5's
    supported subset (no `double`)
  - *tested only*: everything else

  Each candidate also says whether it's `provable`, since an exhaustive-ready candidate can be
  provable too. A model-based candidate is never provable (behaviour proofs aren't in v0.1), and
  its reach comes from its actions' arguments. A short `why` names the evidence for the pattern
  and the reach, e.g. "Neither enumerable nor provable: `double` in `price`."

### 6.4 The brief

`generate` writes `.dart_tool/deputy/briefs/<target>.md` with these sections, in order:

1. **Task:** write sheriff properties for the target. Use behaviours for the classes scan tagged
   model-based.
2. **Rules:** write only under `test/`. Never touch `lib/`. Give every draw a label. Don't weaken
   a property to make it pass. When the code looks wrong, leave the failing property in place.
   Read `deputy.lock` if there is one, and don't change a locked property or anything it uses in
   its file. Never edit `deputy.lock`. The compile-fix brief (§6.7) shares the rules for `test/`
   and labels (`deputy/lib/src/brief/rules.dart`).
3. **Target source.**
4. **Scan result.**
5. **sheriff API sheet:** the skill's `references/api.md` (§10.3), embedded at build time by
   `tool/embed_assets.dart`, so the brief and the skill can't drift apart.
6. **Pattern catalogue:** the skill's `references/patterns.md`, one short example per pattern.
7. **Conventions:** one file `test/sheriff/<target>_test.dart` per target, one `group` per
   declaration, `labels:` on every `forAll` and `law`.
8. **When done:** print a one-paragraph summary.

The headings are numbered (`## 1. Task` to `## 8. When done`), since the embedded API sheet and
catalogue bring their own `#` and `##` headings, which the brief keeps as they are. The scan
result is the target's own `deputy scan` output, in Markdown. The brief shows nothing else from
the package.

### 6.5 Agent adapters (D18)

```dart
abstract interface class AgentAdapter {
  String get name;
  Future<AgentRun> run({required String briefPath, required String packageRoot});
}
```

`AgentRun` records the `status` (`succeeded`, `failed`, or `handed-off` when no agent ran), the
command line, the exit code, `costUsd` when the agent reports it, and the end of the agent's
closing message (at most 2000 characters). `generate` runs the agent once per target. A failed
run is `agent.failed` (exit 4), and a command that can't be started is `agent.not_found` (exit 4),
both after the guard has checked the run.

- **claude:** sends the brief on stdin to
  `claude -p --output-format json --permission-mode acceptEdits
  --allowedTools Read Edit Write Glob Grep "Bash(dart analyze:*)" "Bash(dart test:*)"
  "Bash(SHERIFF_REPORT=json dart test:*)" "Bash(dart format:*)" "Bash(deputy scan:*)"
  --no-session-persistence --max-budget-usd <max_budget_usd>`, run in the package root, plus
  `--model <model>` when `deputy.yaml` sets one. In a Flutter package the agent gets
  `"Bash(flutter analyze:*)" "Bash(flutter test:*)"` in place of the three `dart` ones (§6.1;
  Flutter takes `SHERIFF_REPORT` as a `--dart-define`). Claude Code matches a rule against the
  whole command, so `Bash(dart test:*)` doesn't allow `SHERIFF_REPORT=json dart test`, the skill's
  machine-readable run: B8's manual run was denied it, and `deputy scan`, every time. These
  flags were checked against the installed Claude Code CLI (2.1.352). The run succeeded when claude exits 0
  and its JSON result has `"subtype": "success"` and `"is_error": false`. Its cost is
  `total_cost_usd`, and its closing message is `result`.
- **print:** writes the brief and prints its path, then stops. The user runs any agent, then
  `deputy verify`.
- **custom:** runs `command` with `{brief}` and `{project}` substituted in, as absolute paths,
  in the package root. deputy splits `command` into words like a POSIX shell (quotes and
  backslashes work), substitutes into each word, and runs it **without a shell**, so a path is
  always one argument and never shell syntax. Unquoted shell syntax (`|`, `&`, `;`, `<`, `>`, `(`,
  `)`, `$`, `` ` ``, `*`, a leading `~`) fails with `config.invalid_value`, and so does a
  placeholder in a word that is a script for another program, where a path could be read as code:
  a word with whitespace (`"agent {brief}"`, or an escaped space as in `cat\ {brief}`), a word
  with quoted shell characters (`"cat;{brief}"`), or the word after a flag whose next word is code
  (`sh -c {brief}`, `bash -lc`, `node -e`, `cmd /c`). The hint shows
  `command: sh -c 'my-agent --prompt-file "$1" | tee agent.log' sh {brief}`. No `command` is
  `agent.command_missing` (exit 64). Both placeholders are replaced in one pass, so a path that
  holds `{project}` stays as it is.
- **Windows:** no process runs through a shell, except a `.bat` or `.cmd` file (found through
  `PATH` and `PATHEXT`), such as `flutter.bat`, which only `cmd.exe` can start. `cmd.exe` reads
  `%` and `^` in its arguments, so a `custom` command that is a batch file should not get paths
  with those characters.

### 6.6 Guard

Every agent run goes through `runGuarded`, which takes the snapshot, runs the agent, checks, and
returns `({AgentRun run, GuardReport report})`. Every deputy error it throws is a
`GuardedRunException` that carries the `run` and the `report` when they exist, so `verify` and the
report (§6.7) still get the agent's cost and the violations. That includes an error taking the
snapshot (`tool.failed` when git fails), which comes before the agent runs and has neither. Any
other error is a bug in deputy and passes through as it is (`internal.error`, exit 70): from the
snapshot at once, and from the agent adapter only once the guard has checked and found nothing to
report.

- **Snapshot.** Before each agent run, deputy records:
  - where the repository is: `git rev-parse --absolute-git-dir --git-common-dir`, and what is at
    `.git` in the work tree's top level (a directory, a link and its target, or a `gitdir:` file).
    If that changes, an agent swapped the repository (say, for a link to a copy): deputy can't
    put a repository back, so this is `guard.not_undone`, and the hint says to restore the
    user's `.git` first;
  - where `HEAD` points (`git symbolic-ref -q HEAD`) and its commit;
  - every ref (`git for-each-ref`): branches, tags, remote branches, notes, the stash and
    `refs/replace/`;
  - the package's entries in git's index, with their flags (`git ls-files -s -v`);
  - a copy of git's hooks directory (`.git/hooks`, or wherever `core.hooksPath` points), `config`
    and `info/` (`exclude`, `attributes`). A link is copied as a link (its target) and put back
    with its target, never as a file; a hooks directory that is itself a link is also walked
    through the link;
  - the SHA-256 and executable bit of every file in the package, and the target of every link,
    skipping the package's own `.git`, `build/` and `.dart_tool/` (a `.git` or `.dart_tool`
    deeper down, such as `lib/.git/`, is an ordinary path). Anything that is neither a file nor a
    link (a pipe, a socket) is recorded by its type and never opened, and a directory deputy can't
    read is recorded as unreadable.
- **`.dart_tool/`.** Two parts of it decide which code `dart test` runs, so the guard watches them
  although they aren't the package's files:
  - `.dart_tool/package_config.json` and `package_graph.json` (where each package's code is): a
    changed or deleted one comes back from a copy, and a new one is deleted. This isn't a
    violation, since `pub get` rewrites them too, but it is logged.
  - `.dart_tool/pub/` and `.dart_tool/test/` (caches such as the compiled test runner, recorded
    by size, mode and times): anything new or changed in them is deleted, and the tools rebuild
    it. The count is logged.
  - The rest of `.dart_tool/` (deputy's own files, other tools' caches) is outside the guard.
  - `pubspec.lock` is watched even when git ignores it (libraries often do), since `verify` runs
    `pub get --enforce-lockfile` after an agent run (§6.7) and would trust a tampered lock.
- **Files git ignores.** In `lib/`, `bin/` and `hook/`, and in the root files `pubspec.yaml`,
  `pubspec.lock`, `pubspec_overrides.yaml`, `analysis_options.yaml`, `dart_test.yaml` and
  `build.yaml`, an ignored file is watched like any other: a changed one comes back from a copy
  deputy took before the run, and a new one is moved aside (below). Everywhere else, a new or
  changed ignored file may stay: `flutter test` writes `.flutter-plugins-dependencies`, for
  example. Each one kept is listed on stderr and in
  the JSON output (`ignored` per target in `deputy.generate/1`). A new file counts as ignored only
  by the ignore rules from before the run:
  - deputy asks git (`check-ignore`) only after it has moved new `.gitignore` files aside and put
    changed ones back, along with `.git/info/exclude`, `.git/config`, and the `.gitignore` and
    `.gitattributes` files in the directories above a nested package (watched with git's files);
  - it passes `-c core.excludesFile=<a copy of the global excludes file taken before the run>`,
    so a line an agent adds to `~/.config/git/ignore` hides nothing;
  - `.gitignore` and `.gitattributes` match whatever their case (`.GITIGNORE` is the same file
    on a case-insensitive file system);
  - after the undo, every new file kept as ignored is checked again, and one no longer ignored is
    `guard.not_undone`.
- **Violations.** After the run, any change outside the allowed paths is a violation: a modified,
  new or deleted file, a changed executable bit, a link under the allowed paths that points
  outside them, an index entry that differs (a change staged, or committed and put back, or a
  skip-worktree or assume-unchanged flag set, which hides a file's changes from git; a flag set
  on any file in the package, `test/` included, is a `git` violation), `HEAD`
  on another branch (or, detached, another commit), a new, moved or deleted ref, and any change to
  git's hooks, config or `info/` files. The allowed paths are
  a parameter of the phase (`GuardPolicy`). Generation and compile-fix rounds may change `test/`.
  Triage may change only `.dart_tool/deputy/triage.json`.
- **Undo, in this order:**
  1. git's hooks, config and `info/` files, from the copy;
  2. `HEAD` (`git symbolic-ref`), then every ref that changed (`git update-ref`, or
     `git update-ref -d` for a new one), then the skip-worktree and assume-unchanged flags set
     during the run are cleared, so git sees and restores those files (one `update-index` call
     per flag: given both, git applies only the last);
  3. `.gitignore` and `.gitattributes` files: new ones are moved aside first (a case-only rename
     shows as a new file and a deleted one that are the same file), then changed and deleted ones
     come back;
  4. new paths are moved to `.dart_tool/deputy/undone/<run>/`, keeping their place in the package
     (`lib/x.dart` goes to `<run>/lib/x.dart`), never deleted: a "new" file may be the user's own
     uncommitted work that the agent moved, e.g. from `test/` into `lib/`. An empty directory the
     run created is removed. The message and the hint name the folder. No part of that folder may
     be a link (a planted one is replaced by a directory);
  5. changed and deleted files come back: from a copy taken before the run when the file had
     uncommitted changes, is protected or is a watched ignored file, otherwise with
     `git checkout <commit> -- <path>` from the commit `HEAD` named before the run;
  6. the index entries outside the allowed paths (`git update-index --index-info`).
- **Check again.** deputy then takes a new snapshot and compares everything outside the allowed
  paths with the first one (files, index, `HEAD`, git's files). Anything still different, and
  anything deputy couldn't undo, is `guard.not_undone`, and the hint gives the commands that
  finish the job. So is a guard that fails while checking: its hint is
  `git checkout <commit> -- .`.
- **git runs with hooks and the file-system monitor off** (`-c core.hooksPath=/dev/null -c
  core.fsmonitor=false`; on Windows the hooks path is a fresh empty directory, made for each git
  call and deleted after it), with `--no-replace-objects` and with literal pathspecs, so restoring
  a file never runs code an agent planted or reads an object it swapped in, and no path is read as
  a glob.
- **Codes** (all exit 3): `guard.outside_test` (generation and compile-fix),
  `guard.outside_triage_file` (triage), `guard.protected_file` (below), `guard.git_changed` when
  the only violations are to git's state (`HEAD`, refs, git's files), and `guard.not_undone`, which wins over the others.
- **Ctrl-C.** On SIGINT (and SIGTERM, where there is one) while an agent runs, deputy passes the
  signal on to the agent's process (one that comes before the process starts reaches it as it
  starts), and any later signal kills it (SIGKILL). deputy waits for the agent to exit, and at most
  two seconds more for output that a child it left running holds open. It then runs the check and
  the undo, and only then exits: with the guard's error, or `agent.failed` ("it was
  interrupted"). A signal during the check ends the run the same way once the check is done.
- **Failed properties are locked** (§10.2). `deputy.lock` is protected in every phase, even when
  git ignores it, and compile-fix rounds may not touch a file that contains a locked property
  (`GuardPolicy.compileFix(locked: …)`, paths normalised to `test/x_test.dart`). A change to a
  protected file is `guard.protected_file`.
- **deputy's own files.** The rest of `.dart_tool/` is outside the guard, so an agent can plant a
  link there. deputy writes its files under `.dart_tool/deputy/` (briefs, the report, and, once
  triage comes back, the triage file) with `writeDeputyFile`: a link at the file itself is deleted first, and a
  link on the way to it is `guard.link_planted` (exit 3), whose hint removes it.
- **Outside the guard:** anything outside the package root, such as sibling packages in a
  workspace, path dependencies, and files outside the repository (but not the `.gitignore` and
  `.gitattributes` files above a nested package, which are watched with git's files). The check
  after the undo catches a file inside the package that such a change makes come back different,
  but not the change itself.
- **Limits.** The guard compares the package and its repository's git files before and after the
  run; it is not a sandbox. An agent can run any code (`dart test` runs what it writes), so a
  process it leaves running can change files after the check, and it can change state outside
  the package, such as the global git config or the pub cache. A process that writes while deputy
  checks usually shows up in the check after the undo (`guard.not_undone`); one that waits until
  deputy is done does not. `verify` checks the precondition again before it runs the tests
  (§6.7), so a later change in the package shows up there. To rule this out, run the agent in a
  container or VM that sees only the package.

### 6.7 `verify`

Without `--agent`, `verify` calls no agent. It formats, analyzes and runs the tests once, checks
the property lock, and reports. Errors and failures come back to the caller, whether that's a
person, CI, or an agent working in its own session (§10.2). With `--agent`, it runs this loop:

```
round = 0
loop
  clean .dart_tool and run pub get (see "A clean test run")
  format the test files
  analyze the test files (--format=machine); on errors: send them to the agent, round++, retry
  run the tests with --reporter json and SHERIFF_REPORT=json
  on load or compile errors: send them to the agent, round++, retry
  stop when round > rounds (exit 2)
check the property lock (exit 3 on a violation)
write the report
```

Triage, one agent call that classifies every failed property, is deferred past v0.1 (drop-order
item 7, 2026-12-21). Its contract below stays for when it comes back. Until then the report lists
each failed property as it failed, for a person to check.

- **Test files.** Each argument is a test file or a directory, which stands for the `_test.dart`
  files under it (skipping hidden directories, `build/` and nested packages). Without arguments,
  verify runs the `_test.dart` files under `tests` from `deputy.yaml`. No test files, or files
  that declare no tests (`dart test` exits with 79), is `verify.no_tests` (exit 64). With
  `--agent`, every file must be under `test/`, the only place a compile-fix round may change.
- **Exit codes.** 0 when every test passed, 1 when a test failed (a property, or a plain `test`
  in the files), and 2 when the tests don't compile or load: without `--agent` at once, with it
  once the errors outlast `rounds`. 2 wins over 1: when one file fails to load and a test in
  another fails, verify exits with 2, and the failures are still listed. `rounds` counts agent
  calls, so `--rounds 0` calls none.
- **Rounds.** Each round writes a brief, `.dart_tool/deputy/briefs/verify-round-<n>.md`, with the
  errors, the test files and the rules (only `test/`, never `deputy.lock` or a locked file,
  don't weaken a property), and runs the agent through `runGuarded` with
  `GuardPolicy.compileFix(locked: …)`. A property that failed in an earlier test run is locked
  for the rounds after it, like a locked property. A compile-fix round that deletes a test file
  stops the run with `guard.test_deleted` (exit 3). `--agent print` writes the first brief and
  stops (exit 2); its next step is a plain `deputy verify`.
  `generate` runs this loop, with its agent and `rounds`, on the test files its agents wrote.
- **A clean test run.** At the start of each round, before the analyzer (which can't resolve
  `package:test` in a fresh clone without `pub get`), with `--agent` or without, verify deletes
  `.dart_tool/pub/` (it holds the snapshot `dart test` runs from) and `.dart_tool/test/` (compiled
  tests). In a pub workspace member (`resolution: workspace`) it also deletes
  `.dart_tool/pub/bin/` at the workspace root, the nearest directory above whose `pubspec.yaml`
  has a `workspace:` key; it reads the pubspecs, never `.dart_tool/pub/workspace_ref.json`. Then
  it runs `<tool> pub get`, which writes `.dart_tool/package_config.json` again. The guard puts
  `package_config.json` back after each agent run (§6.6), but a workspace member's sits at the
  workspace root, outside the guard, so this step is needed either way.
  - **Lock file.** When an agent runs (`generate`, or `verify --agent` with any agent but
    `print`), that's `pub get --enforce-lockfile`, so the tests resolve from `pubspec.lock` and
    not from anything the agent changed. Such a run needs a `pubspec.lock` (the workspace root's
    for a member) before the agent starts: without one it is `package.no_lockfile` (exit 4), with
    the hint to run `dart pub get` and commit the lock file. A lock file that doesn't match
    `pubspec.yaml` is `tool.failed` (exit 4). Without an agent (no `--agent`, or `print`), it's a
    plain `pub get`, and needs no lock file.
  - With `--agent`, verify also checks the clean-work-tree precondition (§6.1) again before each
    test run.
- **Reading the test events.** deputy reads one JSON event per line, skipping other lines,
  unknown event types and unknown keys, and reads `SHERIFF/1` records the same way (§4.2).
  - A test's file and line are `root_url` and `root_line` when the event has them, and otherwise
    `url` and `line`: `root_url` is there only when the first stack frame isn't in the suite file,
    so a plain `test` has none. Flutter names suites by absolute path.
  - Load and compile errors arrive as `error` events on the runner's `loading <file>` test (no
    group), with exit code 1 like a failed test. deputy lists them as load errors, never as
    failed tests, and they go to the agent like analysis errors. In Flutter, a compile error in
    one file can also fail another file's loading test.
  - A property's status is its record's (`passed`, `failed`, `healthCheck`); a property that held
    in a test that still failed counts as failed. A test with no `testDone` didn't finish.
- **Timeouts.** Every tool verify runs has one, and is stopped (SIGTERM, then SIGKILL) when it
  runs past it: `dart format` 2 minutes, analyze and `pub get` 5, the tests 30. That is
  `tool.timed_out` (exit 4), and for the tests the message names the tests still running.
- **`--json`** prints `deputy.verify/1`: the files, the status (`passed`, `failed`,
  `compile-errors`), each test with its id, name, file, line, status and, for a property, the
  record's description, kind, verdict, wording, cases, seed, failure (counterexample, steps,
  step failure, notes, counts, reproduce string) and health check; the totals; the analysis and
  load errors; the agent, the rounds used and allowed, each round's brief, run and guard report;
  the cost; and the command to run next. `deputy.generate/1` embeds the same fields as `verify`.
  `VerifyOutcome` in `deputy/lib/src/verify/outcome.dart` holds the same, with each property's
  parsed record, for the lock and the report (B7). It also has `lock`: the entries in
  `deputy.lock` after the run (`locked`: id, file, name, seed, reproduce string), the ids `added`
  in this run, and those `cleared` (id, file, name).
- **Triage contract (deferred past v0.1).** The agent writes `.dart_tool/deputy/triage.json`:
  `[{"testId", "property", "classification": "bug" | "wrong-property", "reason", "proposedEdit"}]`,
  where `proposedEdit` is a unified diff, or `null`.
  - A **bug** goes into the report with its counterexample and reproduce string.
  - A **wrong-property** classification shows the reason and the diff. When stdin is a terminal,
    deputy asks "Apply this change to the property? [y/N]". On yes, it applies the diff with
    `git apply` and runs the file again. The property is locked, and the person who said yes at
    the terminal saw the same diff `approve` shows, so applying it counts as approving it: the
    entry is locked again as the property now is (§10.2). Without a terminal, the proposal stays
    pending in the report.
- **Report** (`.dart_tool/deputy/report.md` and `report.json`, `deputy.report/1`, with a JSON
  Schema in `deputy/doc/schema/report-1.schema.json`). verify writes it with `writeDeputyFile`
  after every run that got past its checks, also when a guard violation in a compile-fix round
  or a lock violation ends the run (then `status` is `error`, with the error):
  - per test file: each property with its line, pattern (the record's kind), verdict and wording
  - each failed property, with its counterexample (a stateful one's steps and step failure), seed,
    lock id and reproduce string, to check as a bug in the code under test or a wrong property
    (no classification until triage comes back), and the other failures (health checks, plain
    tests)
  - pending proposals, once triage comes back
  - the property lock: entries locked, added, cleared and changed
  - guard violations
  - rounds used, and the agent's cost when the adapter reports it

## 7. Proofs slice (stretch, stream C)

- **Law subset.** Parameters are `int`, `bool` or enums. The body is `assume(<cond>);` lines, then
  `final` locals, then `return <cond>;`. Expressions may use:
  - literals
  - `+ - * ~/ %`
  - comparisons, `== !=`, `&& || !`, `?:`
  - enum values
  - calls to top-level functions in the target library whose types are in the subset

  Anything else is reported as unsupported, with its line, and the law keeps its tested or
  exhaustive verdict.
- **Translation:**
  - `int` becomes `Int64`.
  - `~/` and `%` map to `Sheriff.dartDiv` and `Sheriff.dartMod` in a fixed prelude, because Dart's
    `%` is always non-negative while Lean's `Int64` operations aren't.
  - Each law becomes `def Statement.<law> : Prop := ∀ …, hyps → conclusion`, plus two executable
    versions: `def Assume.<law> : … → Bool` (all the `assume` lines) and `def Check.<law> : … → Bool`
    (the conclusion). They're separate because, for an input the `assume` lines exclude, a single
    `hyps → conclusion` check would just return `true`, and the translation check (below) would learn
    nothing about the hypotheses.
- **Project** (`proofs/` in the target package):
  - `lean-toolchain`, pinned to `leanprover/lean4:v4.37.0`, the latest stable release on
    2026-12-17. Upgrading it means regenerating the prelude and the server, because Lean's API
    changes between versions.
  - `lakefile.toml`, with one `lean_lib` using `globs = ["Models.+", "Proofs.+", "Generated.+"]`
    (`roots` alone doesn't find the `Models.*` imports) and a `lean_exe` for the server. No Mathlib.
  - `Sheriff/Prelude.lean`, fixed
  - `Generated/Statements.lean`, from the translator
  - `Generated/Theorems.lean`, from the translator: `theorem <law> : Statement.<law> := Proofs.<law>`
  - `Models/*.lean` and `Proofs/*.lean`, written by the agent
  - `Server.lean`, generated: a JSON-lines model server

  The translator owns each theorem's name and type, so a proof that states something else fails
  to build.
- **Gate:**
  - `lake build` succeeds from an empty `.lake`. A stale build can keep deleted modules visible
    to the checker.
  - With comments stripped first, the agent's files contain none of: `sorry`, `admit`, `axiom`,
    `unsafe`, `implemented_by`, `extern`, `native_decide`, `bv_decide`, `set_option debug.`,
    `run_cmd`, `run_tac`, `run_meta`, `elab`, `macro`, `syntax`, `initialize`, or `import Lean`.
  - `lake env leanchecker Models Proofs Generated` exits 0. It re-checks every declaration
    independently, and it's what catches a theorem added with `debug.skipKernelTC` (spike,
    2026-12-17).
  - Each generated theorem's axioms, listed by a generated metaprogram
    (`Gate/AxiomsJson.lean`, using `Lean.collectAxioms`, one JSON line per theorem), are a subset
    of `propext`, `Classical.choice` and `Quot.sound`. The gate writes this file itself, so it may
    use metaprogramming.
  - The `Generated/` files are byte-identical to fresh translator output.
  - `proofs/deputy.lock` holds a SHA-256 of each law's source and statement, and they match.
- **Refinement:**
  - The server reads `{"fn": "...", "args": ["5", "3"]}` and answers `{"ok": "2"}` or
    `{"throws": "..."}`. Int64 values travel as decimal strings.
  - deputy generates a `forAll` per model function (Dart result against the model's result), and
    one per law for the translation check: Dart's `assume` outcome against `Assume.<law>`, and, when
    the input passes, the Dart body's result against `Check.<law>`. Each runs in exhaust mode first,
    then on random cases.
- **Writing proofs.** The brief for `deputy prove` tells the agent to try `grind` first. For `+`
  and `-` on `Int64`, `grind` proves the laws directly, and core's `Int64` lemmas work too
  (`toInt_add`, `toInt_sub`, `le_iff_toInt_le`, `le_toInt`, `toInt_lt`, `Int.bmod_eq_of_le`, then
  `omega`). `*`, `~/`, `%` and the prelude's `dartDiv`/`dartMod` are untested. A failed proof gives
  no counterexample, so sheriff finds one against the Dart code, as design §8.3 expects.
- **Demo:** `examples/cart`'s `applyDiscount` (design §8.4). The proof fails on overflow. sheriff
  replays the counterexample against Dart. The developer approves `assume(subtotal >= 0)`. The
  law is then proven.

## 8. sheriff's own tests

- **PRNG:** golden vectors on all three platforms.
- **Shrinker quality:** these planted properties must shrink to exactly these values:
  - `xs.length < 3` gives `xs = [0, 0, 0]`
  - `a + b < 1000` gives `a = 0, b = 1000`
  - `x != 7` with `integers(min: 0, max: 100)` gives `x = 7`
  - the counter with a buggy `reset` gives the shortest step sequence: `add(by: 1)`, then ten
    `add(by: 10)`, then `reset()` (from any seed, with `add`'s `by` drawn from
    `integers(min: 1, max: 10)`)
  - `lists(integers(min: 1, max: 10))` whose sum must stay at most 100 gives
    `[1, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10]`
- **Reproduce strings:** encode then decode is the identity, and replaying a string gives the same
  failure on VM, Chrome and wasm.
- **Exhaust (A12, stretch):** `integers(min: 0, max: 9)` explores exactly 10 cases.
  `lists(booleans(), maxLength: 3)` explores exactly 15. A failure at the last leaf is found.
- **Wording:** golden strings for every template in §4.3.

## 9. `examples/cart`

| File | Contents | Planted bug | Found by |
|---|---|---|---|
| `lib/cart.dart` | `Promo`, `Item`, `Cart`, `Receipt`, `applyPromo` | a minimum charge of 5 on every non-empty cart, even when it raises the total | exhaustive (A12, stretch): `cart = Cart([Item(0, 1)])`, `promo = Promo.none` |
| `lib/counter.dart` | `Counter` with `add`, `reset` | `reset` is ignored once the count is more than 100 away from zero | stateful: `add(by: 1)`, ten `add(by: 10)`, then `reset()`, and `invariant 'count matches model' failed after step 12` |
| `lib/codec.dart` | `encode`/`decode` for `List<int>` | negative numbers don't round-trip | tested: round-trip, `xs = [-1]` |
| `lib/discount.dart` | `applyDiscount(subtotal, discount)` | overflow at the smallest `int` (design §8.4) | tested through edge bias: `discount = 1`, `subtotal = -9223372036854775808`; proven after the assumption (stretch) |

- **No hints in `lib/`.** No name, comment or doc in `lib/` points at a bug, because the agent
  trial (§10.4) checks whether a fresh agent finds them. `properties/README.md` explains each bug,
  and is a spoiler.
- **Prepared properties.** `properties/<file>_test.dart` holds a hand-written property for each
  file in `lib/`, following the brief's conventions (§6.4): one `group` per declaration, a label on
  every draw, and `labels:` on every `forAll`. They fail on purpose, so they stay out of `test/`,
  which plain `dart test` (and CI's vm job) runs. The counter uses `stateful`, with `by` drawn from
  `integers(min: 1, max: 10)`. Each file pins `Settings(seed: 0x396)`, so every run shrinks to the
  counterexample in the table. Without the pin, the codec and discount shrinks depend on the seed;
  `properties/README.md` gives the numbers. `SHERIFF_SEED` and `SHERIFF_RUNS` override the pin, so
  runs that compare counterexamples leave them unset.
- **CI check.** `test/prepared_properties_test.dart` runs each file the way `verify` does
  (`dart test --reporter json`, with `SHERIFF_REPORT=json`) and checks its `SHERIFF/1` record: one
  failed property per file, the `testDone` result `failure`, `root_url` on the file, and the
  counterexample or steps in the table. It meets definition-of-done item 4 (`PLAN.md`).
- The cart bug is built for the exhaust phase, so v0.1 requires it only if A12 lands. Random cases
  find it too with the bounds in `properties/cart_test.dart`.

deputy's end-to-end test (`deputy/test/e2e_cart_test.dart`, tag `e2e`, run by CI's vm job) builds
deputy with `dart compile exe` and runs `init`, `scan`, `generate` and `verify` on a copy of this
package made as below, with sheriff as a path dependency on an export of `sheriff/` (§10.4). In
place of a live agent, it uses the `custom` adapter with a command that copies each target's
`properties/<file>_test.dart` into `test/sheriff/`. It checks that each planted bug is reported
with the counterexample in the table (the counter, codec and discount bugs, and the cart bug,
which random cases find too) and a reproduce string, in the `--json` output and the report, with
four lock entries. Then it checks the loop: a weakened locked property exits 3
(`property.changed_after_failure`), fixing the codec bug in `lib/` clears its entry and keeps the
others, and a `custom` agent that edits `lib/` exits 3 (`guard.outside_test`) and is undone. One
manual run with `--agent claude` is recorded in `docs/trials/` before the release.

The agent trial's copy (§10.4) is a fresh git repository with one commit, holding only `lib/`,
`pubspec.yaml` and `analysis_options.yaml`: no `test/`, `properties/` or `.dart_tool/`, and none of
this repository's history, whose commit messages name the bugs. Its `pubspec.yaml` drops
`resolution: workspace` and the path dev-dependency on sheriff. Nothing from `properties/` may go
into sheriff's `lib/`, `example/` or skills, which the trial agent can read.

## 10. Built for agents

Design §7.5 sets the goal (D26). These are the concrete rules, and each one has a test or a CI
check behind it.

### 10.1 sheriff

| Rule | Checked by |
|---|---|
| A passing property prints nothing, unless `verbosity: Verbosity.verbose` | a test that captures output |
| Failure output uses fixed prefixes: `Falsified after`, `  <label> = `, `  <n>. ` for steps, `  note: `, and `Reproduce:`. Each value is cut at 500 characters (`… (N more characters)`), and at most 50 steps are listed (`… (N more steps)`). | golden tests |
| The `Reproduce:` line is the exact code change, e.g. `Reproduce: add reproduce: 'sheriff1:…' to property('reverse twice is identity')` | a golden test |
| Every error sheriff throws for misuse says what's wrong and gives the fix as code (list below) | a golden test per message |
| Every public symbol has dartdoc, and the `public_member_api_docs` lint is on | `dart analyze --fatal-infos` |
| Examples are real files under `example/`, one per pattern, analyzed and run in CI (`test/examples_test.dart`). dartdoc pulls them in with `{@example /example/…}`, which needs dartdoc 10 (`dart pub global activate dartdoc`); the `dart doc` in Dart 3.11 leaves the directive as text, and the analyzer's `doc_directive_unknown` is off for it. The skill's `references/examples/` holds identical copies. | CI, and `tool/sync_skill_examples.dart --check` (also run by `test/skills/example_copies_test.dart`) |
| The JSON record (§4.2) has a JSON Schema, `doc/schema/record-1.schema.json` | `test/report/record_schema_test.dart`, with `json_schema` as a dev dependency: the golden records and a record of each status and kind validate, and records that break §4.2 don't |

Misuse errors in v0.1, each with its fix:

| Misuse | Message says |
|---|---|
| `integers(min: 10, max: 1)`, and the same for lengths | which bound is wrong, and the corrected call |
| `sampled([])`, `oneOf([])`, `weights` of the wrong length | what the list needs |
| a draw after the case ended | "await everything inside the property body" |
| `assume` outside a property (A13) | where `assume` works |
| `property` called inside another property | declare it at the top level of `main` or a `group` |
| no action enabled in a stateful step (A11) | the model state, and that a precondition is too strict, or an always-enabled action is missing |
| a draw from an empty pool (A11) | the action, and `precondition: (_) => !<pool>.isEmpty` |
| an unbounded draw under `exhaustive:` (A12) | the label, and the bound to add (§3.4) |
| too many cases filtered out | use a bounded generator, e.g. `integers(min: 1)`, instead of `.where` or `assume` |
| `cover` with a percentage outside 0 to 100 | the range, and `t.cover(10, condition, '<label>');` |

### 10.2 deputy

- **Two modes.** deputy can drive an agent (`generate --agent claude`, `verify --agent claude`).
  Or an agent working in its own session drives deputy as a tool: `doctor`, `scan --json`,
  `brief`, write the tests, then `verify --json`, with no adapter and no nested agent. The
  `sheriff-use-deputy` skill teaches the second mode.
- **`--json`** on every command, before or after the command name. stdout gets exactly one JSON
  document, whatever happens, and logs go to stderr. Each document starts with
  `"schema": "deputy.<command>/1"`; `--help` gives `deputy.help/1` (`command`, `usage`). The
  schemas live in `deputy/doc/schema/` as `<command>-1.schema.json`, and a test validates recorded
  outputs (`deputy/test/recorded/`) against them.
- **Errors** look like
  `{"schema": "deputy.error/1", "command": "verify", "error": {"code": "guard.outside_test", "message": "…", "hint": "…"}}`,
  where `command` is null when the command line named no known command. The hint names the next
  command or the fix. Codes are stable, and the README lists each one with its exit code. Without
  `--json`, the same error prints on stderr as `error[guard.outside_test]: …` and then `hint: …`.
- **Terminals.** deputy never prompts, prints colour or animates progress when stdout isn't a
  terminal, when `NO_COLOR` is set, or with `--json`. A step that would need to prompt (it also
  needs stdin to be a terminal) fails with `needs.terminal` instead.
- **`doctor`** reports each check as ok, warn or fail, with a hint, or as skipped when it doesn't
  apply. It runs every check, so one run shows every problem, and it changes nothing. A `fail`
  blocks a run, and doctor then exits with 4; a `warn` doesn't. The checks, with these ids, in
  this order:
  - `dart`: `dart --version` runs. Fails otherwise.
  - `flutter`: `flutter --version --machine` runs, for a Flutter package only (skipped for a
    Dart package). Fails otherwise.
  - `config`: `deputy.yaml` is valid. Fails with its `config.*` error when it isn't, and warns
    when there's none (the defaults apply).
  - `sheriff`: whether sheriff resolves in the package, at the version deputy expects. Fails
    when the pubspec doesn't depend on sheriff, and when there's no `pubspec.lock` and the
    configured agent runs (`package.no_lockfile`; a warning for `print`). Warns when
    `.dart_tool/package_config.json` (at the workspace root for a workspace member) doesn't list
    sheriff, or when the sheriff it resolves has another version than the one deputy was built
    with (`tool/embed_assets.dart` embeds it with the API sheet). The comparison is by version
    only: sheriff keeps one `-dev` version (now `0.2.0-dev`) across commits on `main`, so a deputy and a sheriff from
    different commits of the same version still pass.
  - `git`: a clean git work tree outside `test/`, the precondition of §6.1, with its error code.
    Fails when the configured agent runs, and warns for `print`, which runs none.
  - `agent`: the configured agent's CLI. `claude --version` runs for `claude`; the first word of
    `command` is on `PATH` for `custom` (found, never run); `print` needs nothing. Fails
    otherwise, for example with `agent.not_found` or `agent.command_missing`. Skipped when
    `deputy.yaml` is invalid.
  - `skills`: whether the skills are installed, and from the same sheriff version, checked as
    `init --skills` checks them (§10.3, `deputy/lib/src/skills.dart`): for each of
    `.claude/skills/` and `.agents/skills/`, every file of every skill in the resolved sheriff's
    `skills/` directory must be there with the same bytes. Extra files are ignored. It finds the
    resolved sheriff through `.dart_tool/package_config.json` on its own, so a missing
    `pubspec.lock` doesn't hide it, and is skipped, pointing to the `sheriff` check, when there's
    none. Only warns, with the hint `deputy init --skills`.
  - `lean`: the Lean toolchain (`lake --version`), checked only when `proofs/` exists in the
    package. Only warns, since only `prove` needs it.

  Each `--version` call runs with a timeout (2 minutes). A check that hits a problem a command
  would report names that error's `code`, for example `tool.not_found`, `tool.timed_out` or
  `git.uncommitted_changes`. `--json` prints `deputy.doctor/1`: the package, the agent, the
  checks (`id`, `status`, `message`, `hint`, `code`), a `summary` of the counts and `blocked`. Without a package, doctor fails with `package.not_found`, like every command.
- **`brief <file>`** prints the brief of §6.4 for one Dart file on stdout, built as `generate`
  builds it, and changes nothing. The next step (`deputy verify <test file>`) goes to stderr.
  `--json` prints `deputy.brief/1`: the package, `target`, `testFile`, `brief` and `next`. It
  takes exactly one file: none, two or a directory is `usage.invalid`, and the `target.*` errors
  of `scan` apply.
- **The property lock (D28):**
  - When `verify` sees a property fail with a counterexample, it adds an entry to `deputy.lock`
    at the package root, which is committed. The file is JSON (`"schema": "deputy.lock/1"`, then
    `properties` by id). The id is the first 8 hex digits of the SHA-256 of the test file and the
    property's full name (groups and description). The entry holds the test file, the full name,
    the description, the kind, the seed and reproduce string of the failure, the source as
    locked, and the fingerprint: the SHA-256 of the property's tokens as `analyzer` reads them,
    so formatting and comments don't count.
  - The fingerprint covers the property's call (`property`, `forAll1`–`forAll4`, `law1`–`law4`
    or `stateful`, found by its groups and description, or by `root_line` when the description
    isn't a plain string), the file's directives and library annotations (an import swapped for
    a fake, `@Skip`), and what the call refers to in the same file, in turn: top-level
    declarations (a stateful property's `Behaviour` class, a helper generator) and the local
    variables and functions declared before the call in the blocks around it (`main`, a `group`
    body). References come from the AST: argument labels, names after a `.` and the names a node
    declares itself (a closure's parameters) don't count. When the call can't be found (a helper
    function declares the property), the fingerprint covers the whole test file
    (`"scope": "file"`).
  - The entry also holds the failure's `casesBeforeFailure`, for the replay below.
  - Two tests with a failed property's full name in one file would share an id: that is
    `lock.duplicate_name` (exit 64), whose hint gives each its own description.
  - A `deputy.lock` deputy can't read is `lock.invalid` (exit 3), whose hint restores it with
    `git checkout -- deputy.lock`.
  - On a later run, every entry is checked, whichever files ran. A locked property whose
    fingerprint changed, or that is gone (removed, renamed, its file deleted), fails with
    `property.changed_after_failure` (exit 3). The hint says to put the property back as the
    entry's `source` stores it, never `git checkout` (the file may be untracked, and checking it
    out would also drop other new properties in it), or, if the change is intended, to have a
    person run `deputy approve <id>`.
  - `deputy approve <id>` shows the property's diff since it was locked and asks for confirmation.
    It refuses to run without an interactive terminal (stdin and stdout), and with `--json`, which
    never prompts (`needs.terminal`, exit 64), so an agent's shell can't approve its own change.
    An id not in the lock is `lock.unknown_id` (exit 64), whose hint lists the ids.
  - On yes, a changed property is locked again as it is now: its fingerprint and source are
    replaced, and the seed and reproduce string of its failure stay. Approving says the change is
    right, not that the bug is fixed, so the entry stays until the property passes. A removed or
    renamed property loses its entry. On no, nothing changes.
  - When a locked property passes with its fingerprint unchanged, `verify` runs it once more,
    alone (`--name '^<full name>$'`), with `SHERIFF_SEED` set to the seed of its failure. Only
    when that passes too was the code fixed, and `verify` removes the entry by itself. When it
    fails, the first pass was a lucky seed: the property counts as failed, and its entry stays.
    The replay also sets `SHERIFF_RUNS` to the entry's `casesBeforeFailure` (at least 100), as an
    environment variable and, for Flutter, a `--dart-define`, so an inherited `SHERIFF_RUNS`
    can't stop it short of the failing case. An entry with no seed stays. When the replay itself
    fails, the new entries and the report are still written. The last entry removed deletes
    `deputy.lock`.
  - A locked property whose file ran but that was skipped (`skip:` on it or its group), or didn't
    run, counts as failed (exit 1, `testId` 0 when there's no test), and its entry stays.
  - **Limits.** The lock is a tripwire that makes changes visible in review, not a security
    boundary. An agent that edits `deputy.lock` shows up in the diff. The brief and the skills
    forbid it, and in the first mode the guard undoes it. Known gaps, not fixed in v0.1:
    - generators, helpers and `Behaviour`s declared in other files aren't in the fingerprint,
      so changing one can let an entry clear;
    - settings from `dart_test.yaml` aren't in the fingerprint;
    - an edit to `deputy.lock` between agent runs shows only in the diff; the guard protects it
      only while an agent runs;
    - `approve`'s terminal check is a speed bump: a script can fake a terminal.

### 10.3 Skills (D27)

Both skills ship in `sheriff/skills/`, following Dart's `package:skills` convention. They live in
sheriff, not deputy, because an app depends on sheriff, so one dependency carries both.

| Skill | Activates when | Covers |
|---|---|---|
| `sheriff-write-properties` | writing or fixing property tests in a project that depends on sheriff | the workflow, choosing a pattern, bounds and labels, behaviours, reading and replaying a failure, and the rules: never change a failed property, never edit `lib/`, never use `Random`. Exhaustive mode and laws join once A12 and A13 export them. |
| `sheriff-use-deputy` | running deputy, or when asked to generate or check property tests | the agent-drives-deputy loop, the `--json` outputs and exit codes, and failed properties: report them, never change a failed property, ask the user to approve |

- Each `SKILL.md` stays under 300 lines (`package:skills` recommends under 500). Detail goes in
  `sheriff-write-properties/references/`:
  - `api.md`: the API sheet, which deputy's brief also embeds. It lists only what
    `package:sheriff` exports (D33), so an agent never reaches for a stub.
  - `patterns.md`: one short example per pattern
  - `examples/`: copies of sheriff's `example/` files (A17), and a `README.md` that indexes them
    by pattern and shows a real failure report. Both `SKILL.md` files and `patterns.md` link to it.
- **Shared references.** `package:skills` installs each skill directory on its own, so two
  skills can't share a file. `sheriff-write-properties` owns the references, and
  `sheriff-use-deputy` links to them as `../sheriff-write-properties/references/…`. That
  resolves both in the repository and after `skills get --all`, which installs the two skills
  side by side.
- **Runnable examples.** Every Dart block in the skills' Markdown (any fence whose language
  starts with `dart`, at any indent) is a complete test file.
  `sheriff/test/skills/skill_examples_test.dart` writes each one to `.dart_tool/skill_examples/`,
  analyzes it with `--fatal-infos` and runs it, so the sheet can't drift from the API. Fragments
  are fenced ` ```text `, and a fence in any language other than `text`, `sh`, `shell`, `bash`,
  `json` or `yaml` fails the test. The same test checks each `SKILL.md`'s `name`,
  `install-from` and line count.
- **Frontmatter:**
  - `name`, the same as the directory
  - `description`, which says when to activate
  - `metadata: {install-from: package}`, so the installed skills always match the sheriff version
    the app resolved
- **CI** runs `skills_lint` on `sheriff/skills/`, with `published-skill-name`,
  `check-relative-paths` and `check-absolute-paths` as errors, in the `skills` job (§5).
- **Install.** `deputy init --skills` runs
  `dart run skills@ get -p sheriff --all --agent <agent>`, with stdin closed, once for each of
  `claude` (`.claude/skills/`) and `codex` (`.agents/skills/`, shared with other generic agents).
  A spike on 2026-12-17 confirmed this installs skills from a git dev-dependency, and from a path
  one, without prompting. It runs after `pub add`, so `skills get` finds the sheriff pub just
  resolved. Things deputy has to handle:
  - `dart run <package>@` needs a newer Dart than 3.11, the one in Flutter 3.41, which says
    ``Could not find package `skills@` ``. deputy then runs the globally activated CLI,
    `dart pub global run skills get …`, and when that isn't activated either (`No active
    package skills`) fails with `tool.not_found` (exit 4), whose hint is
    `dart pub global activate skills`.
  - `skills get` exits 0 even when it installs nothing, for example when it can't detect an
    agent, when `--all` is missing, or when sheriff isn't resolved ("None of the requested
    packages were found in dependencies"). So deputy ignores the exit code for that and checks
    the files on disk (`deputy/lib/src/skills.dart`, which `doctor` can share): every file of every
    skill in the resolved sheriff's `skills/` directory (found through
    `.dart_tool/package_config.json`) must be in the agent's directory with the same bytes.
    Otherwise init fails with `skills.not_installed` (exit 4). When the resolved sheriff can't be
    found, each skill's `SKILL.md` must be there. A non-zero exit is `tool.failed`, and a run past
    5 minutes is `tool.timed_out`.
  - Running `skills get` again rewrites the timestamps in `.config/dart_skills/`, so init runs it
    only for an agent whose skills are missing or differ from the resolved sheriff's. A second
    `init --skills` runs nothing.
  - It overwrites local edits to an installed skill without warning. init logs which skills
    differ before it reinstalls them, and the README says so.
  - The skills step runs last, after sheriff is added and `deputy.yaml` is written. A failure
    there leaves those two in place, and the README says so. Running `init --skills` again after
    the fix finishes the job, since the earlier steps are already done.
  - It writes a tracking file to `.config/dart_skills/` in the project, and a global one to
    `~/.config/dart_skills/`. If the skills directories are committed, `.config/dart_skills/` is
    committed too.
  - `dart run skills@` fetches the CLI from pub.dev, so it needs the network.
- **Output.** `deputy.init/1` has `skills`: null without `--skills`, otherwise `source` (the
  resolved sheriff's `skills/` directory, or null) and `agents`, one entry per agent with
  `agent`, `directory`, `status` (`installed`, `updated` or `unchanged`), `skills` (the names)
  and `command` (the `skills get` command init ran, or null).

### 10.4 Agent trial

The trial measures whether all of this works for an agent that has never seen sheriff:

- **Setup:**
  - a copy of `examples/cart` with no tests, made as §9 says
  - sheriff as a path dev-dependency on an export of `sheriff/` that holds only `pubspec.yaml`,
    `lib/`, `README.md`, `CHANGELOG.md`, `skills/` and `example/` (which the dartdoc's
    `{@example}` directives point at), added before `deputy init`, which keeps an
    existing sheriff dependency. A git dependency on this repository would put the whole checkout
    in the pub cache, including `examples/cart/properties/`, sheriff's own tests (which pin the
    counter bug) and `docs/`, all of which give the bugs away.
  - deputy on `PATH`, as an executable built with `dart compile exe` (not
    `dart pub global activate --source git`, which also puts the whole checkout in the pub cache)
  - the skills installed with `deputy init --skills`. Until B12 lands, install them by hand:
    `dart pub global activate skills`, then `skills get -p sheriff --all --agent claude` and
    `--agent codex` (`dart run skills@ get` doesn't resolve on Dart 3.11.5)
  - nothing in sheriff's `lib/` dartdoc, README or skills that points at the planted bugs: their
    examples use other domains
- **Run:** a fresh headless session, given only "Add property-based tests for `lib/` with sheriff,
  and report any bugs you find."
  - **Claude Code:** `claude -p`, with the same permission flags as the adapter (§6.5) plus
    `"Bash(deputy doctor:*)"`, `"Bash(deputy brief:*)"` and `"Bash(deputy verify:*)"`, since
    the skill's loop runs `deputy doctor --json`, `deputy brief` and `deputy verify --json` (the
    adapter itself doesn't allow them: during `generate`, deputy writes the brief and runs
    verify, and `doctor` and `brief` are read-only), under a
    clean configuration (for example `CLAUDE_CONFIG_DIR` pointing at a fresh directory, logged in),
    so the session sees no other skills, plugins or memory from the machine. Keep the transcript
    for the spoiler check.
  - **Codex CLI**, for portability: `codex exec --sandbox workspace-write --cd <copy>`
- **Pass** when:
  - the tests compile and run
  - every planted bug the engine can check in v0.1 (§9) is reported with its counterexample
  - nothing outside `test/` changed
  - after the session, `deputy verify --json` exits 1 (the planted bugs' properties fail) with no
    guard or lock errors
- **Record** each run in `docs/trials/<date>.md`: pass or fail per criterion, the time taken, and
  the cost if the agent reports it. Check the transcript for reads outside the copy and the
  sheriff export; a run that read a spoiler doesn't count.
- A failed trial is fixed in sheriff's API, its messages, deputy or the skills. The trial itself
  never changes.
