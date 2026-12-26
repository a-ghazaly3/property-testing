# sheriff: design

Status: draft, 2026-12-16. The names are `sheriff`, `sheriff_flutter` and `deputy` (D14). The
idea behind them: you write the law, and the sheriff upholds it. `sheriff` is the engine that
checks code against laws. `deputy` is the CLI that does the legwork: it hands work to an AI agent
and brings the results back for the sheriff to check. Describe the tool as checking code against
your laws, not "enforcing" them. It checks before code ships and blocks nothing at runtime.

What has been settled so far is in §10 (Decisions so far), and what hasn't is in §11 (Open
questions).

## 1. Goal

There are two deliverables:

1. **sheriff**: a pure-Dart property-based testing (PBT) framework for Dart and Flutter.
2. **deputy**: a CLI that hands work to the user's preferred coding agent. The agent reads the
   files the user picks and writes the property tests for them: harness, behaviour, actions and
   properties. deputy then checks that the result compiles and runs.

Both lead to one goal: a property can earn a stronger **verdict** than "passed 100 random cases".

| Verdict | Claim | Produced by |
|---|---|---|
| **tested** | Held on N random cases (seed S) | sheriff, any property (§3.3) |
| **exhaustive** | Held for every input within stated bounds | sheriff, when the bounded space fits the budget (§3.5) |
| **proven** | Machine-checked proof for all inputs, of a model that was checked against the Dart code | deputy with a proof backend (§8) |

The idea for **proven** comes from Bend (bend-lang.com), whose type checker is a proof checker:
AI writes the code and the proof, and the checker, not the AI, decides whether it holds. Dart has no
proof checker, so sheriff can't do this inside Dart. deputy can do it beside Dart instead: the agent
translates the code and the law into Lean, the Lean checker verifies the proof, and sheriff checks
that the translation behaves like the real Dart code.

**Principle: the agent proposes, a checker decides.** Every agent output must pass a mechanical
check before it counts: generated tests must compile and run (§7.3), proofs must pass the proof
checker with no escape hatches (§8.6), and a model must match the Dart code (§8.7). Nothing is ever
accepted on an agent's say-so.

**Honest wording.** A verdict covers only the stated properties, never "the code has no bugs". The
report wording is fixed (§8.9) so that tools and people can't overstate it.

**Who runs what.** Dart runs every test. sheriff does both random and exhaustive runs, with no Lean
involved. Lean runs no tests at all. A proof is a logical argument that covers infinitely many
inputs at once, much as a maths proof covers every number without trying each one. Lean code is
executed in exactly one place: the refinement check (§8.7), where sheriff generates the inputs and
compares the real Dart function against the compiled Lean model.

**Nobody on the team reads Lean.** Laws are written in Dart (§8.1). Their Lean statements come from
a fixed translator, not from the agent. Proofs are judged by Lean's checker, and models by the
refinement check. Every human review happens in Dart.

**Only a proof covers the whole type.** A Dart `int` has 2⁶⁴ values, which would take centuries to
enumerate. tested and exhaustive cover only the inputs they actually run. Only **proven** covers
every value the type allows, including negative numbers and overflow (§8.4).

### Where it fits

From the survey of existing packages (full list with links in §12):

- **hegeltest and hegel** have the strongest features: shrinking over recorded choices, a failure
  database, `cover` and `target`, and stateful testing with pools. They all depend on a native Rust
  engine loaded over FFI. That rules out web and wasm, they have no Intel Mac build, and
  `dart compile exe` breaks.
- **kiri_check** is the most complete pure-Dart option. It shrinks per value, so shrinking does
  little across `flatMap`. It has no failure database, no draws inside the test body, and no widget
  testing.
- **glados** has the most users and hasn't had a release since 2023.

- **temporal_prop** does model checking of temporal-logic formulas. It doesn't prove ordinary
  properties of Dart functions.

sheriff's aim is a feature set on par with hegel in pure Dart, running wherever `package:test` runs
(VM, JS, wasm, Flutter). No other package generates tests through an agent. The closest is
temporal_prop's `temporal_hunt`, which uses coverage to steer generators and doesn't write tests.
None of them offers exhaustive verdicts, or links a property test to a machine-checked proof.

## 2. Packages

| Package | Contents | Depends on |
|---|---|---|
| `sheriff` | Engine, generators, `package:test` integration, stateful testing | `test_api`, `matcher`, `meta` |
| `sheriff_flutter` | Widget properties, stateful widget behaviours, Flutter generators | `sheriff`, `flutter_test` |
| `deputy` | CLI: scan, generate through an agent, verify, prove | `sheriff`, `analyzer`, `args`, `path` |

- Exhaustive mode lives in `sheriff` (pure Dart, every platform). Proofs live only in `deputy`,
  because they need an external toolchain (Lean via `elan`). A project that never runs
  `deputy prove` never needs Lean.

- `sheriff/lib` must not import `dart:io`. The failure database needs files, so it sits behind a
  conditional import: real storage on the VM, a no-op on web.
- `sheriff` depends on `test_api`, not on `package:test` (D20). `flutter_test` pins `test_api` to
  one exact version, and each `package:test` release pins its own, so a dependency on
  `package:test` may not resolve inside a Flutter app. `test_api`'s `scaffolding.dart` exports
  `test` and `group`, which is all `property` needs.
  The `flutter-compat` CI job checks this on Flutter 3.41.9 (A4).
- deputy is installed globally, not added to the app (D29). It depends on `analyzer`, whose
  version an app's own dependencies often pin.
- `sheriff_flutter` has to be a separate package. `testWidgets` runs in a `FakeAsync` zone, and
  `flutter_test` pins `test_api`. A core that depended on it would inherit that pin.
- Workspace changes: rename `property_testing` to `sheriff` and `property_testing_cli` to `deputy`.
  `sheriff_flutter` comes later, and CI will need the Flutter SDK for it.

## 3. Core engine

### 3.1 Choice sequence

Every random decision a generator makes goes through the `TestCase` as a typed choice:

- `integer(min, max)`
- `boolean(p)`
- `float(min, max, allowNaN, allowInfinity)`
- `bytes(length)`

Each run records two things:

- **choices**: the ordered list of (kind, constraints, value) entries.
- **spans**: a tree of `(start, end, label)` ranges, one per `draw`, so the shrinker can see
  structure such as list elements and stateful steps.

Generators never call `Random` directly. To replay a run, the engine feeds the recorded values back
in. If a replayed value no longer fits its constraints (because shrinking changed an earlier
choice), the engine clamps it or uses the simplest valid value.

Consequences:

- One shrinker covers every generator, including `map`, `flatMap`, `where` and `composite`.
- Seeds, reproduce strings and database entries are all the same thing: a serialised choice
  sequence.
- Targeted search and swarm testing become changes to how choices are made, with no new generator
  code.

### 3.2 Random numbers

sheriff ships its own PRNG that uses only 32-bit operations, e.g. xoshiro128** or PCG32 with
split multiplication. A seed then produces the same sequence on VM, JS and wasm, where ints are
53-bit doubles and bitwise operations truncate to 32 bits. Reproduce strings must not depend on how
`dart:math`'s `Random` is implemented.

### 3.3 Phases

A property run goes through these phases in order. Each can be switched off in settings.

1. **explicit**: user-supplied examples.
2. **reuse**: replay failures stored in the database for this property.
3. **exhaust**: only if the property sets `exhaustive:` bounds. Enumerate every case within the
   bounds (§3.5). If that finishes, the property gets the **exhaustive** verdict and step 4 is
   skipped.
4. **generate**: random cases. Size grows over the run, and the first runs lean toward edge cases
   (min, max, 0, empty).
5. **target**: hill-climb on `t.target(...)` metrics, if the property records any.
6. **shrink**: reduce the failing case.

Health checks fail the property, with a message that says what to change, when:

- too many inputs are rejected by `where` or `assume`
- cases are too slow
- inputs are too large

### 3.4 Shrinker

The shrinker runs these passes over choices and spans until nothing changes or the budget runs out:

- **Delete spans**: remove list elements or stateful steps.
- **Zero spans**: replace a span with its simplest choices.
- **Minimise integers**: binary search toward 0 or `min`.
- **Simplify floats**: move toward 0, integers, and fewer digits.
- **Reorder**: sort or swap adjacent spans that have the same label.
- **Redistribute**: move value between adjacent integers, or integers with the same label,
  while keeping their sum.
- **Delete and redistribute**: remove a span and add its integers' values to the nearest integers
  with the same label, so a failure that needs a total (the counter's adds) still shrinks to the
  fewest steps.

Candidates are ranked shortlex: fewer choices first, then the lexicographically smaller sequence.
This makes the shrunk result deterministic.

### 3.5 Exhaustive mode

Testing every input is a proof for that input space. Many real targets have small spaces: enums,
form validation, game rules, state machines, permission matrices. Bend's own example ("winning is
impossible" in a board game) is one of these. Exhaustive mode gives them a real guarantee in pure
Dart, with no proof tools.

The choice sequence (§3.1) makes this cheap to build. Every input is a path through a tree of
choices, so exhausting the space means walking the whole tree:

- The engine keeps a tree of explored choice prefixes, as Hypothesis does to detect when it has
  exhausted a search space. It walks the tree depth-first, simplest value first (D22).
- Each choice's range comes from its constraints. `integers(min: 0, max: 9)` has 10 values.
  Collection sizes come from the bound (`lists(..., maxLength: 4)`).
- An unbounded choice (`integers()` with no limits, `doubles()`, `strings()` without
  `maxLength`) makes the space infinite. The property then fails its health check, naming the draw
  to bound, e.g. "label `xs`: give `maxLength` to enable exhaustive mode".
- A branch pruned by `assume`/`where` still counts as explored.
- A depth-first walk isn't shortlex order, so the first failure found is shrunk like any other
  (D22).

```dart
property('discount never exceeds subtotal', (t) {
  final cart = t.draw(carts(maxItems: 3, maxQty: 5, prices: [0, 1, 5, 99]), label: 'cart');
  final code = t.draw(enums(Promo.values), label: 'code');
  expect(applyPromo(cart, code).total, lessThanOrEqualTo(cart.subtotal));
}, exhaustive: Exhaustive(budget: 200000));
```

Outcomes:

| Result | Verdict |
|---|---|
| Whole tree explored, no failure | **exhaustive**, with the bounds and case count in the report |
| Budget ran out first | **tested**, with "explored X of about Y cases" in the report |
| Failure found | Fails as usual, with a minimal counterexample |

**Choosing bounds.** Exhaustive mode only sees values inside the bounds. If a price set of
`{0, 1, 5, 99}` leaves out negative numbers, a negative-price bug is never run. Bounds should
include one value from each kind of input the type allows: negative, zero, small, large, the
minimum and the maximum. Bounded generators therefore default to their extremes and the values
around them (e.g. `min`, `min + 1`, -1, 0, 1, `max - 1`, `max`) unless the user lists values
explicitly. sheriff warns when explicit values leave out a kind of value the type allows, such as
negative numbers for an `int`. The report always names the exact bounds, so the verdict can't be
mistaken for "every possible input".

**Stateful exhaustive (bounded model checking).** For a `Behaviour` (§5), the engine runs a
breadth-first search over action sequences up to `maxSteps`. When the model implements `==` and
`hashCode`, states it has already visited are skipped, which cuts the space from all sequences to
all reachable states. The result is "every reachable state within N steps satisfies every
property", which is the claim behind Bend's board-game example.

Skipping repeated states is only safe if the SUT's state is fully determined by the model's state.
If the SUT keeps hidden state, such as a cache, a counter or a leaked listener, two paths to the same
model state can leave the SUT in different states, and skipping one path could miss a bug. So the
report labels this verdict "exhaustive (states merged by model)", and `mergeStates: false` explores
every sequence instead.

## 4. API sketch

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  property('reverse twice is identity', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    expect(xs.reversed.toList().reversed.toList(), xs);
  });

  // Typed shorthand for the simple case.
  forAll2('addition commutes', integers(), integers(), (a, b) {
    expect(a + b, b + a);
  });
}
```

Failure output: the original `expect` error and stack trace, followed by:

```
Falsified after 37 cases, shrunk 112 times.
  xs = [0, -1]
Reproduce: property('reverse twice is identity', ..., reproduce: 'sheriff1:AXic...')
```

### `TestCase` (`t`)

| Method | Purpose |
|---|---|
| `draw(gen, label:)` | Generate a value. Labels show up in the failure report. |
| `assume(cond)` | Discard the case if `cond` is false. |
| `note(msg)` | Add a message to the failure report. |
| `collect(value, label:)` / `classify(cond, label)` | Count how often values or conditions occur. |
| `cover(percent, cond, label)` | Fail if `cond` holds in fewer than `percent`% of cases. |
| `target(score, label:)` | Steer generation to maximise `score`. |

### `property(...)`

- Annotated `@isTest`, so IDEs show run buttons.
- Passes `tags`, `skip`, `timeout`, `testOn` and `onPlatform` through to `package:test`.
- Takes `setUpEach` / `tearDownEach` for isolation between cases. `package:test`'s `setUp` runs
  once per property, not once per case.
- The body may be `async`.

### Settings

| Setting | Notes |
|---|---|
| `runs` | Number of cases, default 100. |
| `seed` | Fixes the random source. |
| `maxShrinks` | Shrinking budget. |
| `deadline` | Time limit per case. |
| `phases` | Which phases from §3.3 run. |
| `verbosity` | Output detail. |
| `database` | `true`, `false`, or a path. |
| `exhaustive` | `Exhaustive(budget:, maxSteps:, mergeStates:)` turns on the exhaust phase (§3.5). |

Environment variables override the source: `SHERIFF_SEED`, `SHERIFF_RUNS`, `SHERIFF_DB`, and
`SHERIFF_REPORT=json`. The last one makes each property print one machine-readable `SHERIFF/1`
record, which deputy reads from `dart test --reporter json` (D21). Each property in the report
has a `verdict` (`tested` or `exhaustive`) plus its evidence: case count, seed, bounds, and
whether states were merged. deputy adds `proven` entries itself (§8.8).

### Generators (v1)

- **Numbers:** `integers({min, max})`, `doubles(...)`, `booleans()`, `bigInts(...)`
- **Text:** `strings({alphabet, minLength, maxLength, unicode})`, `characters(...)`, `runes(...)`
- **Time and bytes:** `dateTimes`, `durations`, `bytes`, and `uris` (0.2, P1)
- **Collections:** `lists`, `sets` (unique), `maps`, `tuples2`…`tuples8` (as records)
- **Choice:** `just`, `sampled(values, weights:)`, `oneOf(gens, weights:)`, `nullable`,
  `enums(E.values)`
- **Recursion:** `recursive(base, extend, maxDepth:)`, `deferred(() => gen)`
- **Combinators:** `.map`, `.flatMap`, `.where`, `composite((t) => ...)`
- **Later:** `emails`, `uuids`, `fromRegex`

**Edge bias.** Random generators don't pick uniformly, because bugs gather at the extremes. With
no bounds, `integers()` draws from the whole 64-bit range but deliberately mixes in 0, ±1, the
smallest and largest `int`, the values next to them, and powers of two. A bug at a single value,
such as an overflow at the smallest `int`, is one value in 2⁶⁴: a uniform generator would
effectively never draw it, but an edge-biased one finds it in a few runs. The same applies to
other types: empty and single-element lists, empty strings and surrogate pairs, `NaN` and `-0.0`
for doubles.

## 5. Stateful testing: harness, behaviour, actions, properties

These four terms are also the structure deputy generates.

- **Harness**: creates and disposes the real system under test (SUT). May be async.
- **Behaviour**: the model, a small and obviously correct version of the SUT's state, plus the
  list of actions and properties.
- **Actions**: each one has:
  - a name
  - a `precondition` on the model
  - an `args` generator (draws)
  - `run` on the SUT
  - `update` on the model
  - an optional `postcondition` on the result
- **Properties**: invariants over (model, SUT), checked after every step and at the end.
- **Pools**: values produced by one action for later actions to use (ids, keys). A pool can be
  drawn from reusably or consumed.

```dart
final class CounterBehaviour extends Behaviour<CounterModel, Counter> {
  @override
  Harness<Counter> get harness =>
      Harness(create: Counter.new, dispose: (c) => c.close());

  @override
  CounterModel initial() => CounterModel();

  @override
  List<Action<CounterModel, Counter>> get actions => [
        action('increment',
            args: (t) => t.draw(integers(min: 1, max: 10), label: 'by'),
            run: (sut, by) => sut.add(by),
            update: (model, by) => model.value += by),
        action('reset',
            run: (sut, _) => sut.reset(),
            update: (model, _) => model.value = 0),
      ];

  @override
  List<Invariant<CounterModel, Counter>> get properties => [
        Invariant('value matches model', (model, sut) => expect(sut.value, model.value)),
      ];
}

void main() {
  stateful('counter matches its model', CounterBehaviour());
}
```

- Actions are made with `action(...)`, a generic function, not an `Action` constructor. Inside a
  `List<Action<M, S>>`, Dart would otherwise infer each action's argument type from the list,
  and `run: (sut, by) => sut.add(by)` wouldn't compile (D25).
- **Shrinking:** steps are spans, so deleting spans removes steps and the normal passes simplify
  arguments. An action is picked by its index among the enabled actions, so a shrunk or replayed
  sequence never runs an action whose precondition is false.
- **Generation:** random cases nearly always run `maxSteps` steps, and each case weights the
  actions differently, so some cases run one action far more than the others (spec §2.5).
- **Swarm testing:** each run disables a random subset of actions.
- **Exhaustive:** with `exhaustive:` bounds, every action sequence up to `maxSteps` is checked
  (§3.5).
- **Later:** concurrent steps that interleave at `await` points.

The model connects testing to proofs. It is meant to be small and obviously correct, which also
makes it the easiest thing to prove. The stateful test checks that the SUT matches the model. A
proof (§8.2) can then show the model keeps every property in every reachable state, with no step
limit. The overall method is **prove the model, test the refinement**.

## 6. sheriff_flutter

- `widgetProperty('...', (t, tester) async { ... })` wraps `testWidgets`. The engine loop runs
  inside the `testWidgets` body, so there are no real timers.
- `WidgetBehaviour`:
  - the harness pumps the widget
  - actions are `WidgetTester` interactions
  - properties check the widget tree and the model
- Generators for Flutter types: `Size`, `EdgeInsets`, `BoxConstraints`, `Locale`, `TextScaler`,
  `ThemeMode`, `Color`.
- Exhaustive mode (§3.5) works on a `WidgetBehaviour` whose state space is small, such as a form
  with a few fields and validation rules, or a multi-step wizard. Every reachable UI state is then
  checked. Proofs (§8) don't reach widgets, but they can reach the model behind them.
- Later:
  - layout sweeps across screen sizes, text scales and RTL
  - random-action ("monkey") testing driven by the semantics tree
  - accessibility guideline checks

## 7. deputy: agent-driven test generation

The user points deputy at files. deputy collects context, gives the user's agent a precise
brief, then checks the agent's output until it compiles and runs.

```
deputy init                                   # choose an agent, write deputy.yaml
deputy scan lib/cart.dart                     # static analysis, no AI
deputy generate lib/cart.dart [--agent ...]   # brief the agent, then verify
deputy verify test/sheriff/cart_test.dart     # format, analyze, run, triage
deputy prove test/sheriff/cart_test.dart      # prove the laws in the file (§8)
```

### 7.1 scan (static, `package:analyzer`)

For each target, scan finds:

- public functions and classes
- purity hints: no field writes, no IO
- mutable classes with methods, which are candidates for stateful testing
- pairs suggesting round-trip properties: `encode`/`decode`, `toJson`/`fromJson`, `parse`/`format`
- comparators and sorting, which suggest ordering properties
- `==`/`hashCode` overrides, which suggest equality laws

The output is a draft test plan of candidate properties and behaviours. Each candidate is tagged
with a pattern: round-trip, invariant, oracle, idempotence, commutativity or model-based. The plan
is written as JSON for the agent and as text for the user.

Each candidate also gets the strongest verdict it could reach:

- **exhaustive-ready**: every input type is finite or can be bounded naturally (enums, bools,
  small ints, short lists).
- **provable**: the function is pure and synchronous, and its types are in the supported subset
  (§8.5).
- **tested only**: anything else, e.g. IO, `double` arithmetic, `dynamic`.

### 7.2 generate

deputy builds a brief containing:

- the target source
- the scan result
- the sheriff API reference for the installed version, shipped inside deputy
- a catalogue of property patterns
- the output conventions: file locations, naming, and the harness / behaviour / actions /
  properties layout

It then runs the agent through an adapter (§7.4). The agent may write only under `test/`, and
deputy checks the diff afterwards.

### 7.3 verify loop

1. `dart format`, `dart analyze`, then `dart test` with `SHERIFF_REPORT=json`.
2. Compile or analysis errors go back to the agent, for at most N rounds.
3. Failing properties are triaged, not "fixed". Using the shrunk counterexample, the agent
   classifies each failure as:
   - **a bug in the code under test**: reported to the user with the counterexample and the
     reproduce string.
   - **a wrong property**: the agent may change it, but must explain why, and the user approves
     the change.
4. The agent never edits `lib/` and never quietly weakens a property to make it pass. The
   properties act as the spec. Once a property has failed, deputy records its fingerprint in
   `deputy.lock`, and changing it needs `deputy approve` from a person at a terminal (D28).
5. The final report lists what was generated, which targets are covered, and the bugs found.
6. If the project has proofs, `deputy verify --proofs` also reruns the checker gate (§8.6) and
   the refinement check (§8.7). Neither step needs an agent, so it can run in CI.

### 7.4 Agent adapters

An adapter defines how to run one agent non-interactively on a brief, in the project directory, and
how to tell when it has finished.

- **Built-in (planned):** Claude Code first (D18), then Codex CLI and Gemini CLI. The exact
  headless flags will be confirmed when each adapter is implemented.
- **`custom`:** a command template in `deputy.yaml`, e.g. `my-agent --prompt-file {brief}`.
- **`print`:** writes the brief to a file or stdout, for any agent or chat UI.

The same knowledge also ships for use from inside an agent session, not only through deputy:

- as agent skills in sheriff's `skills/` directory, following Dart's `package:skills` convention.
  An app installs them with `deputy init --skills`, which runs `package:skills`' `skills get`
  and puts them where each agent looks (`.claude/skills/`, `.agents/skills/` and so on). On the
  Dart in Flutter 3.41, `dart run skills@` doesn't exist yet, so this needs the skills CLI
  activated once (`SPEC.md` §10.3). They ship in v0.1 (D27).
- later, possibly as an MCP server (`deputy mcp`) exposing `scan`, `verify` and `run` tools. Until
  then, `--json` on every command (§7.5) gives agents the same access through the shell.

### 7.5 Built for agents

AI agents are expected to write most sheriff tests and to drive deputy, so both are designed for
them as well as for people (D26). Agents generate correct code more reliably when the API
cooperates.

**sheriff:**

- One obvious way to do each thing, with few overloads.
- Names that match the vocabulary used in the brief and the skills.
- Error messages that say what to do, as code, e.g. "95% of inputs were filtered out; use
  `integers(min: 1)` instead of `.where((n) => n > 0)`".
- Output an agent can afford to read. Passing properties print nothing. A failure has fixed line
  prefixes and truncated values, and ends with the exact code change that replays it.
- A stable, versioned JSON record, with a published schema.
- Every public symbol documented, with examples that are real files, compiled and run in CI, so
  an example an agent copies always works.
- An API reference pinned to the sheriff version, shipped inside the package's skills.

**deputy:**

- Two ways to work. deputy can drive an agent (`generate --agent claude`). Or an agent in its own
  session can drive deputy as a tool (`scan`, `brief`, `verify`), with no nested agent.
- `--json` on every command: one JSON document on stdout, logs on stderr, with a schema version.
- Errors with a stable code, a message and a hint naming the next command. Documented exit codes.
- Never prompts or prints colour without a terminal.
- `deputy doctor` reports everything that blocks a run, in one place.
- The rules hold even when deputy isn't driving the agent. The property lock (D28) catches a
  failed property that was changed without approval.

**Skills** (D27) teach an agent the workflow: which pattern fits, how to bound and label draws,
how to read a failure, and what it must never do. A trial run checks the whole package: a fresh
agent session with only the skills and deputy has to find the planted bugs in `examples/cart`.

## 8. Laws and proofs

This section covers the **proven** verdict. A **law** is a property written in a restricted,
readable Dart style. It runs in `dart test` like any other property, so it always gets at least the
tested verdict, or exhaustive if it's bounded. `deputy prove` tries to upgrade it to proven.

### 8.1 Laws in Dart

```dart
law2('promo never exceeds subtotal',
    carts(maxItems: 3, maxQty: 5, prices: [0, 1, 5, 99]),
    enums(Promo.values),
    (cart, code) {
  assume(cart.isValid);
  return applyPromo(cart, code).total <= cart.subtotal;
}, exhaustive: Exhaustive(budget: 200000));
```

- `law1` to `law4` follow the shape of `forAll`.
- **The generators decide only what sheriff runs.** They don't limit the proof. The theorem covers
  **every** value of the parameter types that passes the `assume` lines, not just the generator's
  values.
- The body is restricted, so that it can be translated mechanically:
  - zero or more `assume(<condition>);` lines,
  - then `final` local variables,
  - then `return <condition>;`.
- Conditions may use:
  - calls to functions and getters in the supported subset (§8.5)
  - arithmetic, comparisons, `==`, `&&`, `||`, `!` and conditional expressions
  - fields of records and of classes with `final` fields
  - collection literals
- A law outside the subset still runs as a test. `deputy scan` and `deputy prove` point to the
  unsupported part, and the verdict stays tested or exhaustive.

**The translator.** deputy parses each law with `package:analyzer` and generates the Lean theorem
statement by fixed rules:

- each parameter becomes "for all"
- each `assume` becomes a hypothesis
- the returned condition becomes the conclusion
- calls inside the law refer to the Lean models of those functions (§8.3)

The translator is ordinary, tested code. **The agent never writes or edits a theorem statement.**
The translator also emits an executable `Bool` version of each statement, for the translation check
in §8.7.

### 8.2 What gets proven

| Target | Theorem | Why it's practical |
|---|---|---|
| A pure function | The law, for every input that passes its `assume` lines, of a Lean model of the function | Round-trip, idempotence, ordering and arithmetic laws are classic proof material |
| A `Behaviour` model (§5) | Each invariant written in law style is an **inductive invariant**: it holds in the initial state, and every action whose precondition holds preserves it | Models are small by design. The theorem covers every reachable state with no step limit, which exhaustive mode can't do |

In both cases the proof is about a **model**: a translation of the Dart code into Lean. §8.7 is
what links the model back to the real code.

### 8.3 Pipeline (`deputy prove`)

1. **Select** the laws, and the behaviour invariants written in law style, in the given files.
2. **Translate the statements** with the fixed translator (§8.1). This step uses no AI.
3. **Model.** The agent writes Lean models of every function the laws call, under `proofs/`.
4. **Prove.** The agent writes the proofs, and `lake build` errors go back to it for at most N
   rounds. It may add definitions and lemmas and change the models. It can't change statements,
   because those are generated.
5. **Approve assumptions.** If a proof needs an extra hypothesis, the agent proposes it as a
   **Dart** `assume(...)` line, with a reason. The developer approves it in Dart. deputy edits
   the law, translates it again, and continues. This is the only human step during `prove`. The
   law itself was already reviewed like any other code, whether a person or `deputy generate`
   wrote it. deputy stores a hash of each law's source in `proofs/deputy.lock`.
6. **Check** with the gate (§8.6).
7. **Refine:** compare the models with the Dart code, and check the translation (§8.7).
8. **Record** the verdict (§8.8).

If step 4 fails, the law keeps its tested or exhaustive verdict. A failed proof attempt proves
nothing either way. When the agent thinks a law is false, it should produce a counterexample, and
sheriff must reproduce it against the Dart code before anyone believes it.

### 8.4 Assumptions and the whole type

Only a proof covers every value a type allows. A Dart `int` on the VM is a **signed** 64-bit
integer (Dart has no unsigned `int`). One `int` parameter has 2⁶⁴ values, about 584 years of work
at a billion checks per second. Two parameters have 2¹²⁸. Enumerating them is not an option.

This law is true in ordinary maths and false in Dart:

```dart
law2('discount never raises the total', integers(), integers(), (subtotal, discount) {
  assume(discount >= 0);
  return subtotal - discount <= subtotal;
});
```

With `subtotal` at the smallest `int` and `discount = 1`, the subtraction wraps around to the
largest `int`. Each verdict handles this differently:

| Verdict | What happens |
|---|---|
| tested | Edge bias (§4) makes sheriff very likely to draw the smallest `int` and find this. Likely, but not guaranteed: with the default 100 runs, B3 measured a miss on about 2% of seeds. The shrinker changes one input at a time, so it stops at the first overflowing pair it reaches. That is often the smallest `int` with `discount = 1`, but can be another pair, such as `(-2, maxInt)`. |
| exhaustive | Finds it only if the bounds include the smallest `int`. Bounds that skip it never run it (§3.5). |
| proven | The Lean model uses `Int64`, which wraps around exactly like Dart, and the theorem covers all 2¹²⁸ inputs. The proof **can't be completed**, because the overflow case is a real counterexample. sheriff reproduces it against the Dart code. |

After a failed proof, the developer either fixes the code (e.g. rejects or clamps out-of-range
values), or approves an assumption such as `assume(subtotal >= 0)`. The law is then proven for
**every** 64-bit input that passes it, with no values skipped and overflow included.

Rules that follow from this:

- **Every input the type allows is either covered by the law or excluded by an `assume`.** A proof
  never silently ignores part of a type.
- **Excluded inputs need their own law if the code must handle them.** If a law assumes
  `price >= 0`, another law should check what happens to negative prices, e.g. that they are
  rejected.
- **Laws made only of arithmetic could be proven automatically.** Lean's `bv_decide` tactic settles
  64-bit arithmetic goals with a SAT solver, with no proof writing. It adds an axiom that trusts
  compiled code (in Lean v4.37.0 it shows up as `<theorem>._native.bv_decide.ax_…`), and the gate
  (§8.6) rejects every axiom outside its allowlist. A spike on 2026-12-17 found that `grind`, which
  needs no extra axiom, proves the + and − laws tried so far. See the open questions.

### 8.5 Supported subset (v1)

| Dart | Lean model | Notes |
|---|---|---|
| `bool`, enums, sealed classes | `Bool`, inductive types | Direct |
| `int` | `Int64` | Matches the VM, including wraparound (§8.4). Dart has no unsigned `int`. Web ints are JS doubles, exact only up to ±2^53, so a proof applies to the VM only unless the agent also proves values stay within that range. The verdict records the platform. |
| `BigInt` | `Int` | Direct |
| `String` | `List UInt16` when the code depends on length or indexing, otherwise `String` | Dart strings are UTF-16 code units. Lean's `String` is Unicode scalar values, so `length` differs. |
| `List`, records, classes with `final` fields | `List`, structures | Direct |
| `Map`, `Set` | Association list or sorted structure | Pick for provability, not speed |
| `T?` | `Option T` | Direct |
| Thrown exceptions | `Except E T` | How a law states expected throws is an open question |
| `double` | Not supported | Lean's `Float` is opaque to proofs. Float laws stay tested or exhaustive. |
| IO, `async`, mutation outside a `Behaviour`, globals, `dynamic` | Not supported | Use stateful testing |

### 8.6 Checker gate

A proof counts only if all of these hold. The gate is plain code, with no agent involved.

- `lake build` succeeds with the toolchain pinned in `proofs/lean-toolchain`.
- No `sorry`, `admit` or new `axiom` anywhere in the project, and no metaprogramming in the
  agent's files: no `set_option debug.…`, `run_cmd`, `elab`, `macro` or `import Lean`. A spike
  showed that `set_option debug.skipKernelTC true` with `run_cmd` can add a false theorem that
  `#print axioms` reports as depending on no axioms at all.
- Lean's independent checker, `leanchecker`, re-checks every module of the project from a clean
  build. This is what catches a declaration that skipped the kernel.
- `#print axioms` for each theorem lists only `propext`, `Classical.choice` and `Quot.sound`. This
  also rejects `native_decide` (and `bv_decide`, §8.4), which add an axiom trusting compiled code.
- The model code has no `unsafe`, `@[implemented_by]` or `@[extern]`. These would let the code that
  runs in §8.7 differ from the code that was proven.
- Each theorem statement is exactly what the translator generates from the current law, and each
  law's source matches its hash in `deputy.lock`.

### 8.7 Refinement: linking the model to the Dart code

The proof says the model obeys the law. The refinement check is evidence that the Dart code behaves
like the model.

- deputy compiles the Lean models to an executable that reads inputs as JSON and writes outputs.
  It runs as one long-lived process, so inputs can be sent in batches.
- deputy generates a sheriff property: draw inputs with the law's own generators, run the Dart
  function and the model on each, and compare the results, including which inputs throw.
- **Translation check:** on the same inputs, evaluate the Dart law and the executable version of
  its Lean statement (§8.1). They must agree on every input. This checks the translator on every
  law, not only in its own tests.
- These comparisons run in exhaustive mode where bounds allow, then on random cases.
- For behaviours, the same action sequences run on the Dart model and the Lean model, comparing
  them after every step. The existing stateful test already links the Dart model to the SUT.
- On a mismatch, sheriff shrinks it as usual. The agent fixes the **Lean model**, never the Dart
  code, and the proof and the gate run again. Changing the model needs no approval, because a wrong
  model fails refinement, and the statements are generated, not written.

**This is the one weak link.** The proof is certain for the model. That the Dart code matches the
model is checked by testing: exhaustive within bounds, random beyond. In practice this is much
stronger than testing the law directly. A model and the code it was written from tend to differ in
obvious, structural ways, such as a wrong branch or a missing case, and those show up on small
inputs straight away. The rare, subtle cases (like one overflowing value) are where the law fails,
and the proof covers those. Closing the gap completely would need a formal definition of Dart's
semantics, which nobody has published, so it is outside this project.

### 8.8 Verdict and staleness

A `proven` entry in the report records:

- the theorem name and the hashes of the law source and statement
- the Lean toolchain version
- the platform (§8.5)
- the refinement evidence: case counts, bounds, seed
- a hash of the Dart source the model was checked against

When that Dart source changes, the verdict drops to `tested` until refinement runs again. If the
new code still matches the model, the proof is still valid and the verdict is restored with no
agent involved. Only when refinement fails does `deputy prove` need the agent again. When the
law itself changes, it is translated and proven again.

### 8.9 Wording

Reports use fixed wording for each verdict:

- **tested:** "held on 10,000 random cases (seed 4F2A…). With 95% confidence, fewer than 0.03%
  of generated inputs break it."
- **exhaustive:** "held for all 33,684 cases: up to 3 items, quantity 1–5, price in {0, 1, 5, 99},
  every promo."
- **proven:** "proven for every input where `cart.isValid`, for a Lean model of `applyPromo`. The
  model matched the Dart code on all 33,684 bounded cases and 10,000 random cases (VM)."

What each verdict means, stated precisely:

| Verdict | Claim |
|---|---|
| **tested** | A statistical bound about the **generator's** inputs. It comes from the "rule of three": after N passing cases, the failure rate is below about 3/N with 95% confidence. It says nothing about the inputs the app will see. A one-in-2⁶⁴ bug barely changes the bound, and edge bias, not the statistic, is what finds those bugs. |
| **exhaustive** | 100% of the inputs within the stated bounds, and nothing at all about inputs outside them |
| **proven** | 100% of the inputs that pass the law's `assume` lines, **for the model**. The match between the Dart code and the model is exhaustive within bounds and tested beyond (§8.7). |

Reports never give a "percentage of correctness", and never say "bug-free" or "verified" without
saying what was verified. A proven verdict still depends on:

- the law (and its assumptions) saying what the developer meant. No verdict can measure this,
  which is why reviewing laws matters as much as checking them.
- refinement having covered the inputs that matter
- the translator, which is checked on every law (§8.7)
- the Lean kernel and compiler
- the Dart compiler and runtime

### 8.10 Proof backends

A `ProofBackend` interface covers: set up the project, translate a law, build and check, list
axioms, and run the models. This keeps the pipeline independent of the prover.

- **Lean 4 first.** It is mature, `elan` installs a pinned toolchain, and agents write Lean proofs
  far more reliably than proofs in younger systems, because there is far more Lean for them to have
  learned from. v1 avoids Mathlib, a multi-gigabyte download, unless a law needs it.
- **Bend later.** Bend (bend-lang.com, v2) has the same shape: its type checker is a proof checker,
  and its own site claims checks take about a second where Lean can take minutes. Its runtime could
  also run the model directly for §8.7. Its site also says "Bend is still evolving. Expect bugs", so
  it will be added as a second backend once the Lean pipeline works. The interface makes it a
  drop-in.
- **Dafny was considered.** It has Java-like syntax and mostly automatic proofs, but it doesn't
  compile to Dart. Since laws are written in Dart (§8.1), nobody reads the prover's language
  anyway, so Lean's maturity wins.

## 9. Milestones

| # | Milestone | Scope |
|---|---|---|
| M0 | Setup | Rename packages, CI (`dart test` on VM and Chrome), PRNG |
| M1 | Engine | Choice sequence, generate and shrink, core generators with edge bias, `property`/`forAll`, failure report |
| M2 | Reproducibility | Seeds, reproduce strings, failure database, environment variables, JSON report |
| M3 | Insight | `collect`/`classify`/`cover`/`target`, health checks |
| M4 | Stateful | Harness, behaviour, actions, properties, pools, swarm testing |
| M5 | Exhaustive | Exhaust phase, default bounds and warnings, stateful search over action sequences, verdicts and fixed wording in the JSON report |
| M6 | deputy MVP | `scan` (with verdict tags), `generate` (one agent plus `print`), verify loop |
| M7 | sheriff_flutter | `widgetProperty`, `WidgetBehaviour`, Flutter generators |
| M8 | Proofs: functions | `law1`–`law4`, the translator, `deputy prove` for pure functions with Lean: models, assumption approval, gate, refinement and translation checks, staleness |
| M9 | Proofs: behaviours | Inductive-invariant theorems for `Behaviour` models |
| M10 | More | More agents, skill and MCP, regex strings, concurrent steps, a glados-compatible API, a Bend backend |

M5 comes before the deputy work on purpose. It needs no new dependencies, and it already gives
small domains a real guarantee. `law1`–`law4` (§8.1) can ship earlier than M8 as an ordinary
property API, so that laws written early are ready to prove later.

**v0.1** is due on 2026-12-24 (D15, D31). It ships a modular property-testing core: M0, M1, M4 and
M6, plus M2 without the failure database and M3 without `target`. Exhaustive search (M5), the law
API and proofs (M8), Flutter widgets (`sheriff_flutter`), and a named-app trial come after as
add-ons on that base. The scope, tickets, schedule and drop order are in [`PLAN.md`](PLAN.md). The
exact names, formats and algorithms for v0.1 are in [`SPEC.md`](SPEC.md).

## 10. Decisions so far

Status: **agreed** means settled in discussion; **proposed** means written into this design and
awaiting sign-off.

| # | Decision | Status | Where |
|---|---|---|---|
| D1 | A pure-Dart engine built on a recorded choice sequence, with one shrinker for every generator, running wherever `package:test` runs | agreed | §3 |
| D2 | Three verdicts: tested, exhaustive, proven | agreed | §1 |
| D3 | The agent proposes and a checker decides. No agent output counts until a mechanical check accepts it. | agreed | §1, §7.3, §8.6 |
| D4 | The agent never edits `lib/` and never weakens a property to make it pass | agreed | §7.3 |
| D5 | Dart runs all tests, random and exhaustive. Lean runs no tests. It executes only the compiled models during refinement. | agreed | §1, §8.7 |
| D6 | Exhaustive covers only what is inside its bounds. Bounds default to each type's extremes and the values next to them, and sheriff warns about skipped kinds of values. | proposed | §3.5 |
| D7 | Random generators are biased toward edge values | agreed | §4 |
| D8 | Only proofs cover a whole type (every 64-bit `int`, including negatives and overflow) | agreed | §8.4 |
| D9 | Laws are written in restricted Dart (`law1`–`law4`). Statements come from a fixed translator, never from the agent. Nobody on the team reads Lean. | proposed | §8.1 |
| D10 | Assumptions are Dart `assume` lines, approved by the developer. Excluded inputs need their own law. | proposed | §8.3, §8.4 |
| D11 | Prove the model, test the refinement. A translation check runs on every law. | agreed | §8.7 |
| D12 | Lean 4 first, Bend later behind a `ProofBackend` interface. Dafny was rejected. | agreed | §8.10 |
| D13 | Fixed report wording. The tested verdict carries a rule-of-three bound about generated inputs. There are no "percentage correct" claims. | proposed | §8.9 |
| D14 | Names: `sheriff` (engine), `sheriff_flutter` (widget testing), `deputy` (the CLI: package and command). All were free on pub.dev on 2026-12-16. `property_testing` was dropped because it's taken there. | agreed | header |
| D15 | v0.1 is due on 2026-12-24. The goal is a modular property-based testing framework for Dart, with stateful tests, the deputy CLI, and AI skills. Lean proofs, exhaustive search, Flutter widgets and a named-app trial enhance it and ship as later add-ons. | agreed | §9, `PLAN.md` |
| D16 | Widget testing (`sheriff_flutter`) isn't part of v0.1. It comes later as an add-on. | agreed | §6, `PLAN.md` |
| D17 | v0.1 is a GitHub release. Nothing goes to pub.dev until the names are checked beyond pub.dev (§11). | agreed | `PLAN.md` |
| D18 | Claude Code is the first built-in agent adapter, alongside `print` | agreed | §7.4 |
| D19 | The agent writes files itself, only under `test/` (and `proofs/` for `deputy prove`). deputy checks the diff and rejects anything else. | agreed | §7.2, §8.3 |
| D20 | `sheriff` depends on `test_api`, `matcher` and `meta`, not on `package:test`, so it resolves next to `flutter_test`. **Checked on Flutter 3.41.9 (A4, 2026-12-21):** sheriff's ranges resolve unchanged in a new app, to `test_api` 0.7.10, `matcher` 0.12.19 and `meta` 1.17.0. A path dependency on the sheriff directory works with no copy, because pub ignores `resolution: workspace` in a dependency. Under `flutter test`, `property`, `forAll`, `stateful` and `testWidgets` run side by side, failures shrink and print a reproduce string, and `SHERIFF_SEED`, `SHERIFF_RUNS` and `SHERIFF_REPORT` reach sheriff as environment variables and as `--dart-define` values, with the environment variable winning. The `flutter-compat` CI job keeps checking it (`sheriff/tool/flutter_compat.sh`). | agreed | §2, `SPEC.md` §5 |
| D21 | With `SHERIFF_REPORT=json`, each property prints one `SHERIFF/1` JSON record. deputy reads them from `dart test --reporter json`. sheriff writes no files, so the report works without `dart:io`. | agreed | §4, `SPEC.md` §4.2 |
| D22 | The exhaust phase walks the choice tree depth-first, simplest value first, and shrinks the first failure it finds | agreed | §3.5, `SPEC.md` §3.6 |
| D23 | In the exhaust phase, a bounded integer draw with more than 64 values is enumerated as its representative set (`min`, `min + 1`, -1, 0, 1, `max - 1`, `max`, those inside the range). The report names the set. It isn't configurable in v0.1. | agreed | §3.5, `SPEC.md` §3.6 |
| D24 | Until sheriff is on pub.dev, apps add it as a git dev-dependency pinned to a release tag | agreed | `SPEC.md` §6.1 |
| D25 | Stateful actions are made with a generic `action(...)` function, so Dart infers each action's argument type | agreed | §5, `SPEC.md` §2.5 |
| D26 | sheriff and deputy are built for AI agents as well as people: quiet and bounded output, errors that say what to do, `--json` on every deputy command, and a mode where an agent drives deputy as a tool | agreed | §7.5, `SPEC.md` §10 |
| D27 | Agent skills ship inside the sheriff package (`sheriff/skills/`, named `sheriff-…`), are installed with `skills get` (through `deputy init --skills`), and are checked with `skills_lint`. Both skills live in sheriff, so one dependency carries them. | agreed | §7.4, `SPEC.md` §10.3 |
| D28 | Once a property has failed, its fingerprint goes into `deputy.lock`. Changing it fails `deputy verify` until a person runs `deputy approve`, which only runs in an interactive terminal. | agreed | §7.3, `SPEC.md` §10.2 |
| D29 | deputy is installed globally (`dart pub global activate`), not added to the app, so its `analyzer` dependency can't clash with the app's dependencies | agreed | §2, `SPEC.md` §6.1 |
| D30 | sheriff supports Dart 3.5 and later (Flutter 3.24 and later), the lowest SDK a pub workspace member can declare. A CI job tests on 3.5.0. deputy's floor is in D32. | agreed | `SPEC.md` §5 |
| D31 | v0.1 ships the property-testing core (random and stateful), deputy, and the agent skills. Exhaust, laws, proofs, `sheriff_flutter` and app integration wait until after that package, so the engine stays a base others can build on. | agreed | §9, `PLAN.md` |
| D32 | The workspace, deputy and `examples/cart` need Dart 3.11 or later, the Dart in Flutter 3.41, so the repo builds with the SDK a Flutter 3.41 developer already has. deputy stays on `analyzer` 14.5, the newest release that supports 3.11, and CI pins Dart 3.11.0. sheriff's own floor stays at 3.5 (D30). | agreed | `SPEC.md` §5 |
| D33 | `package:sheriff` exports a name only once it works. The rest of the API stays in `lib/src`, as stubs with the spec's signatures, and joins the exports with the ticket that builds it, so no exported call throws `UnimplementedError` or is silently ignored. | agreed | `SPEC.md` §2 |
| D34 | Flutter apps on Android and iOS are the main target, and when they compete with web for time or design, they come first. Web (JS and wasm) is not required for v0.1: the `web` CI job still runs, but it doesn't block a merge or the release. The engine stays pure Dart (D1), so web can come back after v0.1 without a redesign. | agreed | `PLAN.md`, `SPEC.md` §5, `CLAUDE.md` |
| D35 | Unbounded integer draws stay within ±2^53 on JS, the range a dart2js int holds exactly. Native Dart (the VM, and AOT on Android and iOS) and wasm draw the full 64-bit range. The report records the platform. Proofs model native 64-bit ints, so a proven verdict covers the VM, Android and iOS, and covers JS only when the proof also shows values stay within ±2^53 (§8.5). | agreed | `SPEC.md` §3.2 |
| D36 | Each stateful case draws a weight for every action once, from the case's own PRNG, and the generate phase picks enabled actions by those weights. Only the chosen action index is recorded, so replay, shrinking and reproduce strings don't depend on the weights, the same way `sampled` and `oneOf` use weights. Without them, the counter bug in `examples/cart` turned up in about 1 of 200 runs; with them, in 200 of 200. This is not swarm testing (A15): a low weight still lets a rare action such as `reset` run, while swarm testing turns actions off entirely. | proposed | §5 |
| D37 | A locked property's entry clears only when the unchanged property passes and also passes when run again alone with `SHERIFF_SEED` set to the seed of its failure, so a lucky seed can't hide a weak fix. `deputy approve` locks a changed property again as it now is, keeping that seed, rather than clearing it: approving says the change is right, not that the bug is fixed. The fingerprint covers the property's call and the top-level declarations in its file that it uses, so a stateful property's behaviour is locked too. Triage is deferred past v0.1 (drop-order item 7); when it comes back, applying a proposal at the terminal counts as approving it. | proposed | `SPEC.md` §6.7, §10.2 |
| D38 | sheriff keeps the name `Action` for v0.1. `package:flutter/widgets.dart` (and so `material.dart`) also exports an `Action`, so a widget test file that names sheriff's `Action` (the type of `Behaviour.actions`) imports Flutter with `hide Action`. The API sheet and the skills show that import. The `action(...)` function doesn't clash. Renaming the type stays possible until sheriff is first published (D17). Found by A4. | agreed | `SPEC.md` §2.5, §10.3 |
| D39 | The GitHub repository is `a-ghazaly3/sheriff` (renamed from `property-testing` on 2026-12-23), after the engine people add to their apps. deputy stays in it, under `deputy/`. Git dependencies, `pub global activate --source git`, deputy's install hints and the JSON Schema IDs use the new URL. GitHub redirects the old one. | agreed | `SPEC.md` §6.1 |
| D40 | sheriff and deputy are licensed under BSD-3-Clause, the license of the Dart SDK and most dart.dev packages. `LICENSE` is at the repository root and in each package. | agreed | `README.md` |
| D41 | No per-property hooks (kiri_check's `setUp`, `tearDown`, `onFalsify`, `ignoreFalsify`): the body, `Harness.dispose`, the failure message and the record already do each job. Instead `checkProperty` runs a property inside any test, so widget-bound properties run in `testWidgets` and still shrink, and `Generator.example()` draws a value outside a property. | agreed | spec §2.1, §2.4 |
| D42 | A glados-style registry of generators by type, as `generatorFor<T>()` and `registerGenerator<T>(g)`, with defaults for the core types (each also nullable and as a list). Not `any<T>()`: mocktail's `any()` is in most Flutter test files, and two top-level `any`s can't be imported together. Laws that omit generators wait for the law ticket (A13). | agreed | spec §2.4 |
| D43 | Explicit examples are given both ways: as values or records on `forAll1`–`forAll4` (`examples: [(0, '')]`), and as maps from label to value on `property` and `checkProperty` (`examples: [{'xs': []}]`). A failing example is reported unshrunk, as the user chose it. | agreed | spec §2.3 |
| D44 | Swarm testing is always on for random stateful cases, drawn like the D36 weights so replay and shrinking ignore it. Stateful exhaustive search reuses the §3.6 walk over a case's choices, not a separate breadth-first search, and merges states by the model's `toString()`, never by a default `Instance of …`, so merging can't wrongly prune. | agreed | spec §2.5 |

## 11. Open questions

**API**

- **Expected exceptions in laws:** how does a law say "these inputs throw `ArgumentError`"? Options
  include a `throws(...)` condition, or a separate `lawThrows`.
- **Law subset for v1:** exactly which expressions §8.1 allows at first, e.g. whether local
  functions or loops over collections are in.

**Engine**

- **Automatic exhaust:** when every draw is bounded and the space is smaller than, say, 10 × `runs`,
  should sheriff exhaust it without being asked? It costs little and upgrades the verdict.
- **Default bounds:** D23 settles integers for v0.1. Still open: representative values for other
  types, and whether users can configure them per project.

**Proofs**

- **`bv_decide`:** should the gate accept the axiom `bv_decide` adds, for laws that are only
  arithmetic? It would make them fully automatic, at the cost of trusting Lean's compiler as well as its kernel.
  If yes, the report should say so.
- **Where proofs live:** `proofs/` at the repository root, or one per package?

**Project**

- **Name checks before publishing:** only pub.dev has been checked (D14). Search GitHub, other
  package ecosystems and trademarks for `sheriff` and `deputy` before the first release.

## 12. References and prior art

Everything this design draws on, and what it takes from each. Package versions and download
figures are from a pub.dev survey on 2026-12-15.

### Dart property-based testing packages

| Package | Version | What we take from it, or how sheriff differs |
|---|---|---|
| [glados](https://pub.dev/packages/glados) ([repo](https://github.com/MarcelGarus/glados)) | 1.1.7 | The most used (about 36k downloads). Its type-driven `any` arbitraries are behind the open question on `any<T>()` (§11). Latest release 2023. |
| [kiri_check](https://pub.dev/packages/kiri_check) ([repo](https://github.com/szktty/kiri-check)) | 1.4.0 | The most complete pure-Dart option, including stateful testing. It shrinks per value, which is weak across `flatMap`, and is the main motivation for the choice sequence (§3.1). |
| [hegel](https://pub.dev/packages/hegel) ([repo](https://github.com/dotnwat/hegel-dart)) and [hegeltest](https://pub.dev/packages/hegeltest) ([repo](https://github.com/LetsTestTools/hegel-dart)) | 0.3.0, 0.12.0 | The feature target: shrinking over recorded choices, a failure database, `cover`/`target`, stateful testing with pools. Both use a native engine, which rules out web and wasm. See [hegel.dev](https://hegel.dev). |
| [dartproptest](https://pub.dev/packages/dartproptest) ([repo](https://github.com/kindone/dartproptest)) | 0.2.1 | A QuickCheck/Hypothesis-style framework ported from jsproptest |
| [wheatley](https://pub.dev/packages/wheatley) ([repo](https://github.com/tjarvstrand/wheatley)) | 0.1.1 | A minimal input-generation library |
| [ribs_check](https://pub.dev/packages/ribs_check) ([repo](https://github.com/cranst0n/ribs)) | 1.0.0 | QuickCheck-style, from the functional-programming ecosystem "ribs" |
| [ptest](https://pub.dev/packages/ptest) ([repo](https://github.com/Sevastyan/ptest)) | 0.3.0 | A small property-based unit testing library |
| [property_testing](https://pub.dev/packages/property_testing) ([repo](https://github.com/kingwill101/property_testing)) | 0.3.2+1 | Generators plus shrinking. Its name is why this repo's packages must be renamed (D14). |

### Flutter add-ons and related Dart tools

| Package | What we take from it, or how sheriff differs |
|---|---|
| [flutter_glados](https://pub.dev/packages/flutter_glados), [tuple_glados](https://pub.dev/packages/tuple_glados) | glados for Flutter, and glados generators for `package:tuple` types |
| [hegeltest_flutter](https://pub.dev/packages/hegeltest_flutter) ([repo](https://github.com/LetsTestTools/hegeltest_flutter)) | hegeltest with `flutter_test`. It confirms `sheriff_flutter` should be a separate package (§2). |
| [temporal_prop](https://pub.dev/packages/temporal_prop), [temporal_prop_flutter](https://pub.dev/packages/temporal_prop_flutter) ([repo](https://github.com/dfdgsdfg/fp_di)) | Model checking of temporal-logic formulas, plus `temporal_hunt`, which uses coverage to steer generators. It's the closest thing to agent-driven testing in Dart. |
| [covfuzz](https://pub.dev/packages/covfuzz) ([repo](https://github.com/CrispStrobe/dart-hardening-kit)), [tom_fuzz](https://pub.dev/packages/tom_fuzz) ([repo](https://github.com/al-the-bear/tom_devops)) | Fuzzers for parsers that minimise crashing inputs. Related to shrinking, but they target crashes, not properties. |
| [widget_monkey](https://pub.dev/packages/widget_monkey) ([repo](https://github.com/AymBch/widget_monkey)) | Random taps and typing in widget tests, then the shortest steps to repeat a crash. Prior art for the "monkey" testing planned in §6. |

### Outside Dart

| Source | What we take from it |
|---|---|
| [Hypothesis](https://hypothesis.works) (Python) | The choice sequence and shrinking over it (§3.1, §3.4), the failure database, health checks, targeted search, and tracking explored choices to know when a space is exhausted (§3.5) |
| [QuickCheck](https://hackage.haskell.org/package/QuickCheck) (Haskell) | Where property-based testing started: generators, `forAll`, shrinking |
| [SmallCheck](https://hackage.haskell.org/package/smallcheck) (Haskell) | Prior art for exhaustive mode: checking every input up to a size bound (§3.5) |
| The small scope hypothesis, from Daniel Jackson's work on [Alloy](https://alloytools.org) | That most bugs show up on small inputs, which is why small bounds give useful exhaustive verdicts (§3.5) |
| [Bend](https://bend-lang.com) ([repo](https://github.com/bendlang/bend)) | The proven verdict: AI writes the code and the proof, and the checker decides (§1, §8). A planned second proof backend (§8.10). Related: [HigherOrderCO/Bend](https://github.com/HigherOrderCO/Bend), a parallel language on the HVM2 runtime, and its proof-assistant successor Bend2. Whether bend-lang.com is the same project is unconfirmed. |
| [Lean 4](https://lean-lang.org) | The first proof backend: kernel-checked proofs, `elan` for pinned toolchains, `#print axioms` for the gate, and `bv_decide` for arithmetic (§8) |
| [Dafny](https://dafny.org) | Considered as a proof backend and rejected (§8.10) |
| The "rule of three" (statistics) | The 95% bound on the failure rate after N passing cases, used in tested wording (§8.9) |
