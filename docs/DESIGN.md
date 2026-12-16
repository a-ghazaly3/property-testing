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

chell's aim is a feature set on par with hegel in pure Dart, running wherever `package:test` runs
(VM, JS, wasm, Flutter). No other package generates tests through an agent. The closest is
temporal_prop's `temporal_hunt`, which uses coverage to steer generators and doesn't write tests.

## 2. Packages

| Package | Contents | Depends on |
|---|---|---|
| `chell` | Engine, generators, `package:test` integration, stateful testing | `test`, `meta` |
| `chell_flutter` | Widget properties, stateful widget behaviours, Flutter generators | `chell`, `flutter_test` |
| `aperture` | CLI: scan, generate through an agent, verify | `chell`, `analyzer`, `args`, `path` |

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
3. **generate**: random cases. Size grows over the run, and the first runs lean toward edge cases
   (min, max, 0, empty).
4. **target**: hill-climb on `t.target(...)` metrics, if the property records any.
5. **shrink**: reduce the failing case.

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

Environment variables override the source: `CHELL_SEED`, `CHELL_RUNS`, `CHELL_DB`, and
`CHELL_REPORT=json`. The last one emits a machine-readable report, which aperture uses.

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
- **Later:** concurrent steps that interleave at `await` points.

## 6. chell_flutter

- `widgetProperty('...', (t, tester) async { ... })` wraps `testWidgets`. The engine loop runs
  inside the `testWidgets` body, so there are no real timers.
- `WidgetBehaviour`:
  - the harness pumps the widget
  - actions are `WidgetTester` interactions
  - properties check the widget tree and the model
- Generators for Flutter types: `Size`, `EdgeInsets`, `BoxConstraints`, `Locale`, `TextScaler`,
  `ThemeMode`, `Color`.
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

## 8. Milestones

| # | Milestone | Scope |
|---|---|---|
| M0 | Setup | Rename packages, CI (`dart test` on VM and Chrome), PRNG |
| M1 | Engine | Choice sequence, generate and shrink, core generators, `property`/`forAll`, failure report |
| M2 | Reproducibility | Seeds, reproduce strings, failure database, environment variables, JSON report |
| M3 | Insight | `collect`/`classify`/`cover`/`target`, health checks |
| M4 | Stateful | Harness, behaviour, actions, properties, pools, swarm testing |
| M5 | aperture MVP | `scan`, `generate` (one agent plus `print`), verify loop |
| M6 | chell_flutter | `widgetProperty`, `WidgetBehaviour`, Flutter generators |
| M7 | More | More agents, skill and MCP, regex strings, concurrent steps, a glados-compatible API |

## 9. Open questions

- **Explicit examples:** the draw-based API has no parameter list. Should examples be given as a map
  from label to value (`examples: [{'xs': [1]}]`), or only through the `forAll` shorthand?
- **Type-driven generators:** is a glados-style `any<T>()` registry worth having, or do aperture
  and codegen cover that need?
- **File writing:** should the agent write files itself, or return their contents for aperture to
  write?
- Which agent to support first.
- Final names.
