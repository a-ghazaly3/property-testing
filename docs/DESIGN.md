# chell: design

Status: draft, 2026-12-16. `chell`, `chell_flutter` and `aperture` are working names, all free on
pub.dev as of 2026-12-15. They come from Portal: Chell is the test subject who breaks every test
chamber, and Aperture is the lab that builds the chambers.

## 1. Goal

There are two deliverables:

1. **chell**: a pure-Dart property-based testing (PBT) framework for Dart and Flutter.
2. **aperture**: a CLI that hands work to the user's preferred coding agent. The agent reads the
   files the user picks and writes the property tests for them: harness, behaviour, actions and
   properties. aperture then checks that the result compiles and runs.

Both lead to one goal: a property can earn a stronger **verdict** than "passed 100 random cases".

| Verdict | Claim | Produced by |
|---|---|---|
| **tested** | Held on N random cases (seed S) | chell, any property (§3.3) |
| **exhaustive** | Held for every input within stated bounds | chell, when the bounded space fits the budget (§3.5) |
| **proven** | Machine-checked proof for all inputs, of a model that was checked against the Dart code | aperture with a proof backend (§8) |

The idea for **proven** comes from Bend (bend-lang.com), whose type checker is a proof checker:
AI writes the code and the proof, and the checker, not the AI, decides whether it holds. Dart has no
proof checker, so chell can't do this inside Dart. aperture can do it beside Dart instead: the agent
translates the code and the law into Lean, the Lean checker verifies the proof, and chell checks
that the translation behaves like the real Dart code.

**Principle: the agent proposes, a checker decides.** Every agent output must pass a mechanical
check before it counts: generated tests must compile and run (§7.3), proofs must pass the proof
checker with no escape hatches (§8.4), and a model must match the Dart code (§8.5). Nothing is ever
accepted on an agent's say-so.

**Honest wording.** A verdict covers only the stated properties, never "the code has no bugs". The
report wording is fixed (§8.7) so that tools and people can't overstate it.

### Where it fits

From the survey of existing packages:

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

chell's aim is a feature set on par with hegel in pure Dart, running wherever `package:test` runs
(VM, JS, wasm, Flutter). No other package generates tests through an agent. The closest is
temporal_prop's `temporal_hunt`, which uses coverage to steer generators and doesn't write tests.
None of them offers exhaustive verdicts, or links a property test to a machine-checked proof.

## 2. Packages

| Package | Contents | Depends on |
|---|---|---|
| `chell` | Engine, generators, `package:test` integration, stateful testing | `test`, `meta` |
| `chell_flutter` | Widget properties, stateful widget behaviours, Flutter generators | `chell`, `flutter_test` |
| `aperture` | CLI: scan, generate through an agent, verify, prove | `chell`, `analyzer`, `args`, `path` |

- Exhaustive mode lives in `chell` (pure Dart, every platform). Proofs live only in `aperture`,
  because they need an external toolchain (Lean via `elan`). A project that never runs
  `aperture prove` never needs Lean.

- `chell/lib` must not import `dart:io`. The failure database needs files, so it sits behind a
  conditional import: real storage on the VM, a no-op on web.
- `chell_flutter` has to be a separate package. `testWidgets` runs in a `FakeAsync` zone, and
  `flutter_test` pins `test_api`. A core that depended on it would inherit that pin.
- Workspace changes: rename `property_testing` to `chell` and `property_testing_cli` to `aperture`.
  `chell_flutter` comes later, and CI will need the Flutter SDK for it.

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

chell ships its own PRNG that uses only 32-bit operations, e.g. xoshiro128** or PCG32 with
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
- **Redistribute**: move value between adjacent integers while keeping their sum.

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
  exhausted a search space. It explores choices in shortlex order, simplest first.
- Each choice's range comes from its constraints. `integers(min: 0, max: 9)` has 10 values.
  Collection sizes come from the bound (`lists(..., maxLength: 4)`).
- An unbounded choice (`integers()` with no limits, `doubles()`, `strings()` without
  `maxLength`) makes the space infinite. The property then fails its health check, naming the draw
  to bound, e.g. "label `xs`: give `maxLength` to enable exhaustive mode".
- A branch pruned by `assume`/`where` still counts as explored.
- The first failure found is already shortlex-minimal, so no shrinking is needed.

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
import 'package:chell/chell.dart';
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
Reproduce: property('reverse twice is identity', ..., reproduce: 'chell1:AXic...')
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
| `law` | `true` marks the property as a candidate for `aperture prove` (§8). It doesn't change how chell runs it. |

Environment variables override the source: `CHELL_SEED`, `CHELL_RUNS`, `CHELL_DB`, and
`CHELL_REPORT=json`. The last one emits a machine-readable report, which aperture uses. Each
property in the report has a `verdict` (`tested` or `exhaustive`) plus its evidence: case count,
seed, bounds, and whether states were merged. aperture adds `proven` entries itself (§8.6).

### Generators (v1)

- **Numbers:** `integers({min, max})`, `doubles(...)`, `booleans()`, `bigInts(...)`
- **Text:** `strings({alphabet, minLength, maxLength})`, `characters(...)`
- **Collections:** `lists`, `sets` (unique), `maps`, `tuples2`…`tuples8` (as records)
- **Choice:** `just`, `sampled(values, weights:)`, `oneOf(gens, weights:)`, `nullable`,
  `enums(E.values)`
- **Recursion:** `recursive(base, extend, maxDepth:)`, `deferred(() => gen)`
- **Combinators:** `.map`, `.flatMap`, `.where`, `composite((t) => ...)`
- **v1.x:** `dateTimes`, `durations`, `uris`, `emails`, `uuids`, `fromRegex`

## 5. Stateful testing: harness, behaviour, actions, properties

These four terms are also the structure aperture generates.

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
        Action('increment',
            args: (t) => t.draw(integers(min: 1, max: 10), label: 'by'),
            run: (sut, by) => sut.add(by),
            update: (model, by) => model.value += by),
        Action('reset',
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

- **Shrinking:** steps are spans, so deleting spans removes steps and the normal passes simplify
  arguments.
- **Swarm testing:** each run disables a random subset of actions.
- **Exhaustive:** with `exhaustive:` bounds, every action sequence up to `maxSteps` is checked
  (§3.5).
- **Later:** concurrent steps that interleave at `await` points.

The model connects testing to proofs. It is meant to be small and obviously correct, which also
makes it the easiest thing to prove. The stateful test checks that the SUT matches the model. A
proof (§8.1) can then show the model keeps every property in every reachable state, with no step
limit. The overall method is **prove the model, test the refinement**.

## 6. chell_flutter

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

## 7. aperture: agent-driven test generation

The user points aperture at files. aperture collects context, gives the user's agent a precise
brief, then checks the agent's output until it compiles and runs.

```
aperture init                                  # choose an agent, write aperture.yaml
aperture scan lib/cart.dart                    # static analysis, no AI
aperture generate lib/cart.dart [--agent ...]  # brief the agent, then verify
aperture verify test/chell/cart_test.dart      # format, analyze, run, triage
aperture prove test/chell/cart_test.dart       # prove `law: true` properties (§8)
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
  (§8.3).
- **tested only**: anything else, e.g. IO, `double` arithmetic, `dynamic`.

### 7.2 generate

aperture builds a brief containing:

- the target source
- the scan result
- the chell API reference for the installed version, shipped inside aperture
- a catalogue of property patterns
- the output conventions: file locations, naming, and the harness / behaviour / actions /
  properties layout

It then runs the agent through an adapter (§7.4). The agent may write only under `test/`, and
aperture checks the diff afterwards.

### 7.3 verify loop

1. `dart format`, `dart analyze`, then `dart test` with `CHELL_REPORT=json`.
2. Compile or analysis errors go back to the agent, for at most N rounds.
3. Failing properties are triaged, not "fixed". Using the shrunk counterexample, the agent
   classifies each failure as:
   - **a bug in the code under test**: reported to the user with the counterexample and the
     reproduce string.
   - **a wrong property**: the agent may change it, but must explain why, and the user approves
     the change.
4. The agent never edits `lib/` and never quietly weakens a property to make it pass. The
   properties act as the spec.
5. The final report lists what was generated, which targets are covered, and the bugs found.
6. If the project has proofs, `aperture verify --proofs` also reruns the checker gate (§8.4) and
   the refinement check (§8.5). Neither step needs an agent, so it can run in CI.

### 7.4 Agent adapters

An adapter defines how to run one agent non-interactively on a brief, in the project directory, and
how to tell when it has finished.

- **Built-in (planned):** Claude Code, Codex CLI, Gemini CLI. The exact headless flags will be
  confirmed when each adapter is implemented.
- **`custom`:** a command template in `aperture.yaml`, e.g. `my-agent --prompt-file {brief}`.
- **`print`:** writes the brief to a file or stdout, for any agent or chat UI.

The same knowledge also ships for use from inside an agent session, not only through aperture:

- as an agent skill (`SKILL.md`, following Dart's `package:skills` convention)
- possibly as an MCP server (`aperture mcp`) exposing `scan`, `verify` and `run` tools

### 7.5 What aperture needs from chell

Agents generate correct code more reliably when the API cooperates:

- One obvious way to do each thing, with few overloads.
- Names that match the vocabulary used in the brief.
- Error messages that say what to do, e.g. "95% of inputs were filtered out; use
  `integers(min: 1)` instead of `.where((n) => n > 0)`".
- A stable JSON report format.
- An API reference generated from dartdoc and pinned to the chell version.

## 8. Laws and proofs

This section covers the **proven** verdict. A law is a chell property marked `law: true`. The
property stays an ordinary test and keeps running in `dart test`. `aperture prove` tries to
upgrade it.

### 8.1 What gets proven

| Target | Theorem | Why it's practical |
|---|---|---|
| A pure function | The property, for all inputs, of a Lean model of the function | Round-trip, idempotence, ordering and arithmetic laws are classic proof material |
| A `Behaviour` model (§5) | Every property is an **inductive invariant**: it holds in the initial state, and every action whose precondition holds preserves it | Models are small by design. The theorem covers every reachable state with no step limit, which exhaustive mode can't do |

In both cases the proof is about a **model**: a translation of the Dart code into Lean. §8.5 is
what links the model back to the real code.

### 8.2 Pipeline (`aperture prove`)

1. **Select** the `law: true` properties and behaviours in the given files.
2. **Translate.** The agent writes a Lean project under `proofs/`: model definitions plus one
   theorem per law.
3. **Review the statement.** aperture shows each theorem next to its Dart property, with a
   plain-language reading written by the agent. The user approves it. aperture stores a hash of
   each approved statement in `proofs/aperture.lock`. This is the only human step, and it is the
   important one: a proof is only as good as its statement.
4. **Prove.** The agent writes the proofs, and `lake build` errors go back to it for at most N
   rounds. The agent may add definitions and lemmas, and may change the model. It may not change
   an approved statement without approval again.
5. **Check** with the gate (§8.4).
6. **Refine:** compare the model with the Dart code (§8.5).
7. **Record** the verdict (§8.6).

If step 4 fails, the property keeps its tested or exhaustive verdict. A failed proof attempt
proves nothing either way. When the agent thinks a law is false, it should produce a
counterexample, and chell must reproduce it against the Dart code before anyone believes it.

### 8.3 Supported subset (v1)

| Dart | Lean model | Notes |
|---|---|---|
| `bool`, enums, sealed classes | `Bool`, inductive types | Direct |
| `int` | `Int64` | Matches the VM. Web ints are JS doubles, so a proof applies to the VM only unless the agent also proves values stay within ±2^53. The verdict records the platform. |
| `BigInt` | `Int` | Direct |
| `String` | `List UInt16` when the code depends on length or indexing, otherwise `String` | Dart strings are UTF-16 code units. Lean's `String` is Unicode scalar values, so `length` differs. |
| `List`, records, classes with `final` fields | `List`, structures | Direct |
| `Map`, `Set` | Association list or sorted structure | Pick for provability, not speed |
| `T?` | `Option T` | Direct |
| Thrown exceptions | `Except E T` | The law states which inputs throw |
| `double` | Not supported | Lean's `Float` is opaque to proofs. Float laws stay tested or exhaustive. |
| IO, `async`, mutation outside a `Behaviour`, globals, `dynamic` | Not supported | Use stateful testing |

### 8.4 Checker gate

A proof counts only if all of these hold. The gate is plain code, with no agent involved.

- `lake build` succeeds with the toolchain pinned in `proofs/lean-toolchain`.
- No `sorry`, `admit` or new `axiom` anywhere in the project.
- `#print axioms` for each theorem lists only `propext`, `Classical.choice` and `Quot.sound`. This
  also rejects `native_decide`, which adds an axiom trusting compiled code.
- The model code has no `unsafe`, `@[implemented_by]` or `@[extern]`. These would let the code that
  runs in §8.5 differ from the code that was proven.
- Every theorem statement matches its approved hash in `aperture.lock`.

### 8.5 Refinement: linking the model to the Dart code

The proof says the model obeys the law. The refinement check is evidence that the Dart code behaves
like the model.

- aperture compiles the Lean model to an executable that reads inputs as JSON and writes outputs.
  It runs as one long-lived process, so inputs can be sent in batches.
- aperture generates a chell property: draw inputs with the law's own generators, run the Dart
  function and the model on each, and compare the results, including which inputs throw.
- The comparison runs in exhaustive mode where bounds allow, then on random cases.
- For behaviours, the same action sequences run on the Dart model and the Lean model, comparing
  them after every step. The existing stateful test already links the Dart model to the SUT.
- On a mismatch, chell shrinks it as usual. The agent fixes the **Lean model**, never the Dart
  code, and the proof and the gate run again. Changing the model doesn't need re-approval, because
  a wrong model fails refinement, and the approved statements haven't changed.

### 8.6 Verdict and staleness

A `proven` entry in the report records:

- the theorem name and statement hash
- the Lean toolchain version
- the platform (§8.3)
- the refinement evidence: case counts, bounds, seed
- a hash of the Dart source the model was checked against

When that Dart source changes, the verdict drops to `tested` until refinement runs again. If the
new code still matches the model, the proof is still valid and the verdict is restored with no
agent involved. Only when refinement fails does `aperture prove` need the agent again.

### 8.7 Wording

Reports use fixed wording for each verdict:

- **tested:** "held on 100 random cases (seed 4F2A…)"
- **exhaustive:** "held for all 33,684 cases: up to 3 items, quantity 1–5, price in {0, 1, 5, 99}, every promo"
- **proven:** "proven for all inputs, for a Lean model of `applyPromo`. The model matched the Dart
  code on all 33,684 bounded cases and 10,000 random cases (VM)."

Reports never say "bug-free" or "verified" without saying what was verified. A proven verdict
still depends on:

- the approved statement saying what the user meant
- refinement having covered the inputs that matter
- the Lean kernel and compiler
- the Dart compiler and runtime

### 8.8 Proof backends

A `ProofBackend` interface covers: set up the project, build and check, list axioms, and run the
model. This keeps the pipeline independent of the prover.

- **Lean 4 first.** It is mature, `elan` installs a pinned toolchain, and agents write Lean proofs
  far more reliably than proofs in younger systems, because there is far more Lean for them to have
  learned from. v1 avoids Mathlib, a multi-gigabyte download, unless a law needs it.
- **Bend later.** Bend (bend-lang.com, v2) has the same shape: its type checker is a proof checker,
  and its own site claims checks take about a second where Lean can take minutes. Its runtime could
  also run the model directly for §8.5. Its site also says "Bend is still evolving. Expect bugs", so
  it will be added as a second backend once the Lean pipeline works. The interface makes it a
  drop-in.

## 9. Milestones

| # | Milestone | Scope |
|---|---|---|
| M0 | Setup | Rename packages, CI (`dart test` on VM and Chrome), PRNG |
| M1 | Engine | Choice sequence, generate and shrink, core generators, `property`/`forAll`, failure report |
| M2 | Reproducibility | Seeds, reproduce strings, failure database, environment variables, JSON report |
| M3 | Insight | `collect`/`classify`/`cover`/`target`, health checks |
| M4 | Stateful | Harness, behaviour, actions, properties, pools, swarm testing |
| M5 | Exhaustive | Exhaust phase, stateful search over action sequences, verdicts in the JSON report |
| M6 | aperture MVP | `scan` (with verdict tags), `generate` (one agent plus `print`), verify loop |
| M7 | chell_flutter | `widgetProperty`, `WidgetBehaviour`, Flutter generators |
| M8 | Proofs: functions | `aperture prove` for pure functions with Lean: statement review, gate, refinement, staleness |
| M9 | Proofs: behaviours | Inductive-invariant theorems for `Behaviour` models |
| M10 | More | More agents, skill and MCP, regex strings, concurrent steps, a glados-compatible API, a Bend backend |

M5 comes before the aperture work on purpose. It needs no new dependencies, and it already gives
small domains a real guarantee.

## 10. Open questions

- **Explicit examples:** the draw-based API has no parameter list. Should examples be given as a map
  from label to value (`examples: [{'xs': [1]}]`), or only through the `forAll` shorthand?
- **Type-driven generators:** is a glados-style `any<T>()` registry worth having, or do aperture
  and codegen cover that need?
- **File writing:** should the agent write files itself, or return their contents for aperture to
  write?
- Which agent to support first.
- Final names.
- **Automatic exhaust:** when every draw is bounded and the space is smaller than, say, 10 × `runs`,
  should chell exhaust it without being asked? It costs little and upgrades the verdict.
- **Marking laws:** a `law: true` flag on `property`, or a separate `laws.yaml` listing which
  properties to prove?
- **Where proofs live:** `proofs/` at the repository root, or one per package?
- **Web ints:** prove VM semantics only in v1, or also model JS number semantics for web?
- **Statement review UX:** is the plain-language reading enough for non-Lean users, or should
  aperture also show the cases where the theorem's two sides were evaluated (a "statement smoke
  test")?
