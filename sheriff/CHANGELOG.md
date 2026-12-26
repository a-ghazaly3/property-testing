## 0.2.0-dev (unreleased)

- **More generators (P1):** `bigInts`, `durations`, `dateTimes`, `bytes`,
  `runes` and `uris`, and `unicode: true` on `strings` and `characters` for
  text from all of Unicode. `dateTimes` draws field by field, so random cases
  hit month ends, February 29 and midnight, and a failure shrinks toward
  2000-01-01T00:00:00Z. `bigInts` shrinks to the smallest failing value below
  2^53, and to the smallest failing bit length past that. Each is in the API
  sheet and spec §2.4.
- **Ready-made variants (P2):** `lists` takes `unique: true` and
  `uniqueBy: (e) => key`, and `Alphabet` names common alphabets
  (`Alphabet.digits`, `Alphabet.letters`, `Alphabet.ascii`, …). The sheriff
  README maps every kiri_check and glados generator to one sheriff call.
- **Properties inside any test, and `example()` (P3):** `checkProperty`
  runs a property inside the test that calls it, so a property inside
  Flutter's `testWidgets` can use `tester` and still shrinks.
  `Generator.example()` draws one value outside a property. The migration
  table says where each kiri_check hook went.
- **Exhaustive mode (P4):** `exhaustive: const Exhaustive()` on `property`,
  `forAll1`–`forAll4` and `checkProperty` walks every input within the
  generators' bounds before any random case. When it completes, the verdict
  is exhaustive and names the bounds; when the budget runs out, the tested
  verdict says how much was covered. `Exhaustive` and `Phase.exhaust` are
  exported.
- **Generators by type (P5):** `generatorFor<T>()` and
  `registerGenerator<T>(g)`, glados's `any<T>()` and `Any.setDefault`, with
  defaults for the core types. They aren't called `any`, so they don't clash
  with mocktail's `any()`.
- **hegel's extras (P6):** explicit `examples:` on every property declarer
  (D43), `Settings.deadline`, `t.target` with a hill-climbing target phase,
  and the failure database, which saves failures under
  `.dart_tool/sheriff/database/` and replays them first (on by default on
  the VM; `SHERIFF_DB=off` or `Settings(database: false)` turns it off).
  `Phase` gains `explicit`, `reuse` and `target`. The record's `statistics`
  has a `target` object when a case called `t.target`, and a failed explicit
  example's `reproduce` is null.
- **Laws, stateful exhaustive and swarm testing (P7):** `law1`–`law4` and
  the top-level `assume` are exported; a false law fails with "law returned
  false". `stateful` takes `exhaustive:`, checking every action sequence up
  to `Exhaustive.maxSteps`, with states merged by the model's `toString()`.
  Random stateful cases turn about half their actions off (swarm testing),
  which changes which cases a given seed generates.
- **Fixed stateful steps:** `Behaviour.initialActions` and `finalActions` run
  first and last in every case, as kiri_check's `Initialize` and `Finalize`
  do. A class that `implements Behaviour` (rather than extending it) must add
  both getters.

## 0.1.0 (2026-12-25)

The first release, as a git dependency. Nothing is on pub.dev yet.

- **Properties:** `property`, and `forAll1`–`forAll4` for typed inputs with
  `labels:`. A property that passes on random cases gets the **tested**
  verdict, with fixed wording that gives the cases, the seed and a 95%
  confidence bound. A passing property prints nothing.
- **Generators:** `integers`, `doubles`, `booleans`, `strings`, `characters`,
  `lists`, `sets`, `maps`, `tuples2`–`tuples8`, `just`, `sampled`, `enums`,
  `oneOf`, `nullable`, `recursive` and `deferred`, with `map`, `flatMap`,
  `where` and `composite`. Random cases favour edge values, and collections
  grow over a run.
- **`TestCase`:** `draw`, `assume`, `note`, `collect`, `classify` and `cover`.
- **Shrinking:** a failing case shrinks to a simpler one that fails the same
  way, with the same exception type and, in a stateful property, the same
  check. The shrinker deletes and simplifies spans, minimises numbers, and moves
  value between integers with the same label, so failures that need a total
  shrink to the fewest steps or elements.
- **Reproduce strings:** every failure ends with
  `Reproduce: add reproduce: 'sheriff1:…' to property('…')`, which replays the
  case.
- **Stateful testing:** `stateful`, `Behaviour`, `Harness`, `action`, `Action`,
  `Invariant`, `Pool` and `Settings.maxSteps`, on the same runner, reproduce
  strings, records and shrinker as `property`.
- **Settings:** `Settings` (`runs`, `seed`, `maxShrinks`, `maxSteps`, `phases`,
  `verbosity`), `Phase` and `Verbosity`. `SHERIFF_SEED` and `SHERIFF_RUNS`
  override them from the environment, and under `flutter test` as
  `--dart-define` values too.
- **Records:** with `SHERIFF_REPORT=json`, every property prints one
  `SHERIFF/1` JSON line, which deputy reads. Its JSON Schema is
  `doc/schema/record-1.schema.json`.
- **Examples** in `example/`: one runnable test file per pattern, pulled into
  the dartdoc with `{@example}`.
- **Health checks:** too many rejected cases, too many oversized cases, and an
  unmet `cover`, each as a `HealthCheckFailure` that gives the fix. Misuse
  errors, such as `integers(min: 10, max: 1)`, give the fix as code.
- **Platforms:** the Dart VM, and Flutter under `flutter test` (Flutter 3.41).
  Dart 3.5 or later. The engine is pure Dart and runs on the web too, but web
  isn't required for v0.1.
- **Agent skills** in `skills/`: `sheriff-write-properties`, with the API sheet
  and the pattern catalogue in its `references/`, and `sheriff-use-deputy`.
  Every Dart block in the references runs as a test. `references/examples/`
  holds copies of `example/`, with an index.

Not in v0.1: exhaustive mode and its verdict, laws (`law1`–`law4`), proofs,
and `sheriff_flutter`.
