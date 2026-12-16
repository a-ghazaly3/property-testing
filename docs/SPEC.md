# v0.1 spec

Status: draft, 2026-12-16. This is the concrete form of the v0.1 scope in `PLAN.md`: exact names,
files, formats and algorithms. A bare § number refers to this spec, and "design §x" to `DESIGN.md`.
Where this spec settles something the design left open, the decision is recorded in design §10
(D21 to D25). If the code and this spec disagree, fix one of them in the same PR.

## 1. Repository layout

```
pubspec.yaml                  workspace: sheriff, deputy, examples/cart
.github/workflows/ci.yaml
sheriff/
  lib/sheriff.dart            the only public library
  lib/src/
    random/prng.dart          xoshiro128**, splitmix32 seeding, mul32
    core/choice.dart          choice kinds, constraints, simplicity order
    core/test_case.dart       TestCase: draw, choices, spans, status
    core/runner.dart          phases: reproduce, exhaust, generate, shrink
    core/shrinker.dart        the shrinker passes (§3.5)
    core/exhaust.dart         choice-tree walk, budget, size estimate
    core/health.dart          health checks
    gen/                      generators, one file per family
    api/                      property, forAll1–4, law1–4, assume, Settings, Exhaustive
    stateful/                 Behaviour, Harness, Action, action(), Invariant, Pool, runner
    report/                   records, wording, reproduce strings, printer
    platform/                 env.dart, env_io.dart, env_web.dart (conditional import)
  test/                       unit tests; golden/ holds the PRNG vectors
  example/example.dart
deputy/
  bin/deputy.dart
  lib/src/
    commands/                 init, scan, generate, verify (prove: stretch)
    config.dart               deputy.yaml
    scan/                     analyzer visitors, patterns, reach tags
    brief/                    brief builder, embedded API sheet and pattern catalogue
    agents/                   AgentAdapter; claude, print, custom
    guard.dart                diff guard
    verify/                   tool runs, test-event parsing, rounds, triage, report
    prove/                    stretch (stream C)
  tool/embed_assets.dart      turns brief/assets/*.md into Dart string constants
examples/cart/                small package with planted bugs (§9)
```

## 2. sheriff public API

Everything here is exported from `package:sheriff/sheriff.dart`. Stream A lands it first as stubs
(signatures and dartdoc, bodies throwing `UnimplementedError`).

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

- The number in `forAll2` or `law2` is how many generated inputs there are. Dart has no variadic
  generics, so one name per arity is what keeps every input statically typed.
- Dart can't read parameter names at run time. Inputs are labelled `arg1`, `arg2`, and so on,
  unless `labels:` names them. deputy always passes `labels:`.
- A `law` body that returns `false` fails with "law returned false". One that throws fails with the
  thrown error, like any property.
- Top-level `assume` finds the current test case through a zone value. Outside a property it throws
  a `StateError`.

### 2.2 `TestCase`

```dart
abstract interface class TestCase {
  T draw<T>(Generator<T> generator, {String? label});
  void assume(bool condition);
  void note(String message);
  void collect(Object? value, {String label = 'collect'});
  void classify(bool condition, String label);
  void cover(double percent, bool condition, String label);
}
```

Unlabelled draws show up as `draw 1`, `draw 2`, and so on. deputy's conventions require a label on
every draw.

### 2.3 Settings

```dart
final class Settings {
  const Settings({this.runs = 100, this.seed, this.maxShrinks = 500,
      this.maxSteps = 50, this.phases = Phase.values, this.verbosity = Verbosity.normal});
}
enum Phase { reproduce, exhaust, generate, shrink }
enum Verbosity { quiet, normal, verbose }

final class Exhaustive {
  const Exhaustive({this.budget = 100000, this.maxSteps = 5, this.mergeStates = true});
}
```

- `runs` counts valid cases. Cases rejected by `assume` or `where` don't count.
- Not in v0.1: `deadline`, `database`, and the `explicit`, `reuse` and `target` phases.
- Environment overrides are read on the VM only: `SHERIFF_SEED` (hex), `SHERIFF_RUNS` and
  `SHERIFF_REPORT=json`. Under `flutter test`, the same names also work as `--dart-define` values.
  On the web, settings come only from code.

### 2.4 Generators

| Generator | Shrinks toward | Exhaustible |
|---|---|---|
| `integers({int? min, int? max})` | 0, or the bound nearest 0 | when both bounds are given (D23) |
| `booleans()` | `false` | yes |
| `doubles({double? min, double? max, bool? allowNaN, bool? allowInfinity})` | 0.0, then whole numbers | no |
| `strings({String? alphabet, int minLength = 0, int? maxLength})` | shorter, then the alphabet's first character | with `maxLength` |
| `characters({String? alphabet})` | the alphabet's first character | yes |
| `lists(Generator<T> of, {int minLength = 0, int? maxLength})` | shorter, then simpler elements | with `maxLength` and exhaustible elements |
| `sets(...)`, `maps(Generator<K>, Generator<V>, {...})` | as `lists` | as `lists` |
| `tuples2(a, b)` … `tuples8(...)` | each part | when every part is |
| `just(value)` | n/a | yes |
| `sampled(List<T> values, {List<double>? weights})` | the first value | yes |
| `enums(List<E> values)` | the first value | yes |
| `oneOf(List<Generator<T>> generators, {List<double>? weights})` | the first generator | when every option is |
| `nullable(Generator<T> g)` | `null` | when `g` is |
| `recursive(base, extend, {int maxDepth = 5})`, `deferred(() => g)` | the base case | no |

- Combinators: `.map`, `.flatMap`, `.where` (tries 3 times, then rejects the case), and
  `composite((t) => ...)`. To write a custom generator, use `composite`.
- `allowNaN` and `allowInfinity` default to `true` when the matching bound is missing, and to
  `false` otherwise.
- The default alphabet is printable ASCII, starting with `a`, plus a few awkward characters:
  `\u0000`, `\t`, `é`, and an emoji made of a surrogate pair.
- Every generator has a `String get bounds` for exhaustive wording, e.g. `integers 1–5`,
  `lists up to 3`, `one of {0, 1, 5, 99}` or `every Promo`.
- Not in v0.1: `bigInts`, the v1.x generators, and `any<T>()` (design §11).

### 2.5 Stateful testing

```dart
abstract class Behaviour<M, S> {
  Harness<S> get harness;
  M initial();
  List<Action<M, S>> get actions;
  List<Invariant<M, S>> get properties;
  List<Pool<Object?>> get pools => const [];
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
  void Function(M model, A args)? update,
  void Function(M model, A args, Object? result)? postcondition,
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

- **Why `action(...)` and not an `Action(...)` constructor (D25):** inside a
  `List<Action<M, S, Object?>>`, Dart infers an action's argument type from the list, not from
  `args`, so `run: (sut, by) => sut.add(by)` fails to compile. A generic function returning a
  non-generic `Action<M, S>` lets Dart infer `A` from `args`. This was checked with the Dart 3.13
  analyzer.
- Values that later actions use (ids, keys) go into a pool from `run`. A pool is empty at the start
  of every case. An action that draws from a pool needs `precondition: (_) => !ids.isEmpty`.
- One case runs like this. Create the SUT and `initial()`. Then repeat up to `maxSteps` times:
  draw "another step?" (a boolean), pick one of the enabled actions (an integer choice), draw its
  args, run, update, check the postcondition, then check every invariant. Dispose of the SUT in a
  `finally`. Each step is a span labelled `step`, so the shrinker removes steps by deleting spans.

## 3. Engine internals

### 3.1 PRNG (design §3.2)

- xoshiro128**, seeded through splitmix32. State is four 32-bit words.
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
  of 2 during the first 10% of cases, then grow linearly to a mean of 20.
- **Ints on JS (design §11, proposed):** unbounded integer draws stay within ±2^53 on JS. The report
  records the platform.

### 3.3 Running a property

1. **reproduce:** if `reproduce:` is given, replay only that choice sequence, then pass or fail
   with it. Nothing else runs.
2. **exhaust:** only with `exhaustive:` (§3.6).
3. **generate:** draw cases until `runs` valid ones pass, or one fails.
4. **shrink:** see §3.5.

- **Replay rules.** A replayed value that no longer fits its constraints is clamped into range.
  Once the prefix is used up, every further draw takes its simplest value. A case that makes more
  than 8,192 choices stops as an *overrun* and counts as invalid.
- **Failure.** A body that throws, or a law that returns false, makes the case *interesting*.
  During shrinking, a candidate counts only if it fails with the same exception type as the
  original. This stops the shrinker from sliding onto a different bug.
- **Reporting a failure.** sheriff runs the shrunk case once more to get a fresh error and stack
  trace. It then throws a `PropertyFailure` whose message is the original error followed by the
  §4.1 report, using `Error.throwWithStackTrace` with the original stack.
- **Async.** The runner is async from end to end, and every body is awaited.

### 3.4 Health checks (M3)

| Check | Fails when | Message names |
|---|---|---|
| filter | invalid cases exceed `max(50, 10 × valid)` | the `where` or `assume` that rejected the most cases |
| too large | more than 10% of cases overrun | the label of the largest span |
| unbounded (exhaust only) | a draw with no bounds is reached | the label, and the bound to add, e.g. "label `xs`: give `maxLength` to enable exhaustive mode" |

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
   sum the same.

A candidate is accepted only if it's interesting (§3.3) and smaller in shortlex order: fewer
choices first, then lexicographically smaller by the simplicity order.

### 3.6 Exhaust phase (design §3.5)

- **Order (D22).** Walk the choice tree depth-first, simplest value first. After each run, mark its
  leaf done and backtrack to the deepest choice that still has an untried value. This order isn't
  shortlex, so the first failure found is shrunk like any other failure.
- **Representative sets (D23).** A bounded integer draw with more than 64 possible values is
  enumerated as its representative set: `min`, `min + 1`, -1, 0, 1, `max - 1` and `max`, keeping
  only the values inside the range. The report names the exact set used for each label.
- **Budget** counts test-case runs. When the budget runs out first, the verdict stays `tested`,
  and the wording gives the number explored and an estimate of the total, from Knuth's tree-size
  estimator over 100 random probes.
- **Pruned branches.** A branch pruned by `assume` or `where` counts as explored.
- **Stateful exhaustive (stretch).** Search breadth-first over step sequences up to
  `Exhaustive.maxSteps`, replaying each prefix on a fresh SUT. With `mergeStates`, a model state
  seen before at the same or a smaller depth is not expanded again. The report says "states merged
  by model".

## 4. Report

### 4.1 Human output

```
Falsified after 37 cases, shrunk 112 times.
  xs = [0, -1]
Reproduce: property('reverse twice is identity', ..., reproduce: 'sheriff1:AAEC…')
```

Stateful failures list the steps instead of labelled values:

```
Falsified after 12 cases, shrunk 40 times.
  1. increment(by: 10)
  2. reset()
  invariant 'value matches model' failed
```

### 4.2 JSON records (D21)

When `SHERIFF_REPORT=json`, every property prints exactly one line: `SHERIFF/1 ` followed by a
JSON object. deputy reads these lines from the `print` events of `dart test --reporter json`, which
also links each one to its test's name, file and line. sheriff never writes files.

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
    "steps": null, "notes": [],
    "casesBeforeFailure": 37, "shrinks": 112, "reproduce": "sheriff1:…"
  },
  "statistics": {"collect": {}, "classify": {}, "cover": []},
  "healthCheck": null
}
```

- `verdict` is `null` whenever `status` isn't `passed`. `failure` is `null` unless `status` is
  `failed`.
- Values are `toString()` output. The reproduce string, not the JSON, is what replays a case.

### 4.3 Wording (design §8.9)

| Verdict | Template |
|---|---|
| tested | `held on {N} random cases (seed {S}). With 95% confidence, fewer than {300/N}% of generated inputs break it.` |
| tested, budget ran out | the tested template, then `Exhaustive search covered {X} of about {Y} cases before its budget ran out.` |
| exhaustive | `held for all {N} cases: {label} = {bounds}, …` |
| stateful tested | `held on {N} random action sequences of up to {M} steps (seed {S}). With 95% confidence, fewer than {300/N}% of generated sequences break it.` |
| stateful exhaustive | `held in every reachable state within {M} steps ({K} states, merged by model).` |

Numbers use thousands separators, and percentages use two significant figures. No other verdict
text exists anywhere in sheriff or deputy.

### 4.4 Reproduce strings

`sheriff1:` followed by unpadded base64url of the choices in order. Each choice is a tag byte
(`0` integer, `1` false, `2` true, `3` float) and then its value: zigzag varint for integers, and
8 bytes big-endian for floats. Constraints aren't stored. Replay clamps (§3.3). A change to the
format bumps the version to `sheriff2:`.

## 5. CI

`.github/workflows/ci.yaml` runs on every PR and on `main`:

| Job | Steps |
|---|---|
| check | `dart pub get`, `dart format --set-exit-if-changed .`, `dart analyze --fatal-infos` |
| rules | fail if `sheriff/lib` imports `dart:io` outside `platform/env_io.dart`; fail if `sheriff/lib` uses `Random` from `dart:math` |
| vm | `dart test` in `sheriff`, `deputy` and `examples/cart` |
| web | `dart test -p chrome` and `dart test -p chrome --compiler dart2wasm` in `sheriff` |

## 6. deputy

### 6.1 Commands

```
deputy init     [--agent claude|print|custom] [--ref v0.1.0]
deputy scan     <file|dir>... [--json]
deputy generate <file>...     [--agent <name>] [--rounds 3]
deputy verify   [<test file>...] [--agent <name>] [--rounds 3] [--no-triage]
deputy prove    <test file>...      (stretch)
```

Exit codes: 0 means everything ran and passed, 1 means a property failed (a bug was reported), 2
means the agent didn't produce compiling tests within `rounds`, 3 means a guard violation, 64
means a usage error.

- **Flutter packages.** deputy treats a package as a Flutter package when its pubspec depends on
  the `flutter` SDK. It then runs `flutter pub`, `flutter analyze` and `flutter test` in place of
  the `dart` commands. `flutter test` also gets `--dart-define=SHERIFF_REPORT=json`.
- **`init`** writes `deputy.yaml` and adds sheriff as a git dev-dependency (D24):
  `dart pub add --dev 'sheriff:{"git":{"url":"https://github.com/a-ghazaly3/property-testing.git","path":"sheriff","ref":"v0.1.0"}}'`.
- **Preconditions.** `generate` and `verify` need a git work tree with no uncommitted changes
  outside `test/`, so the guard can always restore a file.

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
version 1), plus a text summary.

- **Declarations:** public top-level functions, classes, and their public methods and getters.
- **Purity is "likely"** when the body has none of these: an assignment to a field or to a
  top-level variable, a reference to a non-final top-level or static variable, a `dart:io` API,
  `print`, `DateTime.now`, `Random`, `Future`, `Stream` or `await`.
- **Patterns:**
  - *round-trip*: name pairs `encode`/`decode`, `toJson`/`fromJson`, `serialize`/`deserialize`,
    `parse`/`format`, `compress`/`decompress`, `encrypt`/`decrypt`
  - *idempotence*: names containing `normalize`, `sanitize`, `canonical`, `trim`, `dedupe`, `sort`
  - *ordering*: implements `Comparable`, or has `compareTo`
  - *equality laws*: overrides `==` and `hashCode`
  - *commutativity*: a function `(T, T) → T` named `add`, `merge`, `union`, `combine`, `max` or
    `min`
  - *model-based*: a class with mutable fields and at least two public methods that change them
  - *invariant*: every other pure function
- **Reach (design §7.1):**
  - *exhaustive-ready*: every parameter type is `bool`, an enum, `int`, `String`, a `List` or
    `Set` of those, or a record or `final`-field class built from them
  - *provable*: pure, synchronous, and every type is in design §8.5's supported subset (no `double`)
  - *tested only*: everything else

### 6.4 The brief

`generate` writes `.dart_tool/deputy/briefs/<target>.md` with these sections, in order:

1. **Task:** write sheriff properties for the target. Use behaviours for the classes scan tagged
   model-based.
2. **Rules:** write only under `test/`. Never touch `lib/`. Give every draw a label. Don't weaken
   a property to make it pass. When the code looks wrong, leave the failing property in place.
3. **Target source.**
4. **Scan result.**
5. **sheriff API sheet:** `deputy/lib/src/brief/assets/sheriff_api.md`, written by hand for v0.1
   and embedded at build time by `tool/embed_assets.dart`.
6. **Pattern catalogue:** one short example per pattern.
7. **Conventions:** one file `test/sheriff/<target>_test.dart` per target, one `group` per
   declaration, `labels:` on every `forAll` and `law`.
8. **When done:** print a one-paragraph summary.

### 6.5 Agent adapters (D18)

```dart
abstract interface class AgentAdapter {
  String get name;
  Future<AgentRun> run({required String briefPath, required String packageRoot});
}
```

- **claude:** sends the brief on stdin to
  `claude -p --output-format json --permission-mode acceptEdits
  --allowedTools Read Edit Write Glob Grep "Bash(dart analyze:*)" "Bash(dart test:*)" "Bash(dart format:*)"
  --no-session-persistence --max-budget-usd <max_budget_usd>`, run in the package root. These
  flags were checked against the installed Claude Code CLI.
- **print:** writes the brief and prints its path, then stops. The user runs any agent, then
  `deputy verify`.
- **custom:** runs `command` with `{brief}` and `{project}` substituted in.

### 6.6 Guard

- Before each agent run, deputy records the SHA-256 of every file in the package, skipping
  `.git/`, `.dart_tool/` and `build/`.
- After the run, any change outside the allowed paths is a violation. Generation may change `test/`.
  Triage may change only `.dart_tool/deputy/triage.json`.
- deputy undoes each violation (`git checkout -- <path>` for tracked files, deletes new untracked
  files), reports it, and exits with 3.
- **Frozen properties.** After the first test run, a file containing a failed property can change
  only through an approved triage edit. Compile-fix rounds may not touch it.

### 6.7 `verify`

```
round = 0
loop
  format the test files
  analyze the test files (--format=machine); on errors: send them to the agent, round++, retry
  run the tests with --reporter json and SHERIFF_REPORT=json
  on load or compile errors: send them to the agent, round++, retry
  stop when round > rounds (exit 2)
triage every failed property in one agent call (unless --no-triage)
write the report
```

- **Triage contract.** The agent writes `.dart_tool/deputy/triage.json`:
  `[{"testId", "property", "classification": "bug" | "wrong-property", "reason", "proposedEdit"}]`,
  where `proposedEdit` is a unified diff, or `null`.
  - A **bug** goes into the report with its counterexample and reproduce string.
  - A **wrong-property** classification shows the reason and the diff. When stdin is a terminal,
    deputy asks "Apply this change to the property? [y/N]". On yes, it applies the diff with
    `git apply` and runs the file again. Without a terminal, the proposal stays pending in the
    report.
- **Report** (`.dart_tool/deputy/report.md` and `report.json`):
  - per target: each property with its file and line, pattern, verdict and wording
  - bugs, with counterexamples and reproduce strings
  - pending proposals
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
  - Each law becomes `def Statement.<law> : Prop := ∀ …, hyps → conclusion`, plus
    `def Check.<law> : … → Bool`.
- **Project** (`proofs/` in the target package):
  - `lean-toolchain`, pinned
  - `lakefile.toml`
  - `Sheriff/Prelude.lean`, fixed
  - `Generated/Statements.lean`, from the translator
  - `Generated/Theorems.lean`, from the translator: `theorem <law> : Statement.<law> := Proofs.<law>`
  - `Models/*.lean` and `Proofs/*.lean`, written by the agent
  - `Server.lean`, generated: a JSON-lines model server

  The translator owns each theorem's name and type, so a proof that states something else fails
  to build.
- **Gate:**
  - `lake build` succeeds.
  - The agent's files contain no `sorry`, `admit`, `axiom`, `unsafe`, `implemented_by`, `extern`,
    `native_decide` or `bv_decide`.
  - `#print axioms` on each generated theorem lists only `propext`, `Classical.choice` and
    `Quot.sound`.
  - The `Generated/` files are byte-identical to fresh translator output.
  - `proofs/deputy.lock` holds a SHA-256 of each law's source and statement, and they match.
- **Refinement:**
  - The server reads `{"fn": "...", "args": ["5", "3"]}` and answers `{"ok": "2"}` or
    `{"throws": "..."}`. Int64 values travel as decimal strings.
  - deputy generates a `forAll` per model function (Dart result against the model's result) and
    one per law (Dart body against `Check.<law>`). Each runs in exhaust mode first, then on random
    cases.
- **Demo:** `examples/cart`'s `applyDiscount` (design §8.4). The proof fails on overflow. sheriff
  replays the counterexample against Dart. The developer approves `assume(subtotal >= 0)`. The
  law is then proven.

## 8. sheriff's own tests

- **PRNG:** golden vectors on all three platforms.
- **Shrinker quality:** these planted properties must shrink to exactly these values:
  - `xs.length < 3` gives `xs = [0, 0, 0]`
  - `a + b < 1000` gives `a = 0, b = 1000`
  - `x != 7` with `integers(min: 0, max: 100)` gives `x = 7`
  - the counter with a buggy `reset` gives the shortest step sequence
- **Reproduce strings:** encode then decode is the identity, and replaying a string gives the same
  failure on VM, Chrome and wasm.
- **Exhaust:** `integers(min: 0, max: 9)` explores exactly 10 cases.
  `lists(booleans(), maxLength: 3)` explores exactly 15. A failure at the last leaf is found.
- **Wording:** golden strings for every template in §4.3.

## 9. `examples/cart`

| File | Contents | Planted bug | Found by |
|---|---|---|---|
| `lib/cart.dart` | `Promo`, `Item`, `Cart`, `applyPromo` | a minimum charge of 5 on every non-empty cart, even when it raises the total | exhaustive: `Cart([Item(0, 1)])`, `Promo.none` |
| `lib/counter.dart` | `Counter` with `add`, `reset` | `reset` is ignored above 100 | stateful: 11 adds totalling more than 100, then `reset` |
| `lib/codec.dart` | `encode`/`decode` for `List<int>` | negative numbers don't round-trip | tested: round-trip, `[-1]` |
| `lib/discount.dart` | `applyDiscount(subtotal, discount)` | overflow at the smallest `int` (design §8.4) | tested through edge bias; proven after the assumption (stretch) |

deputy's end-to-end test runs `scan`, `generate` and `verify` on this package. In place of a live
agent, it uses the `custom` adapter with a command that copies prepared test files into `test/`. It
checks that each planted bug is reported with the right counterexample. One manual run with
`--agent claude` is recorded before the release.
