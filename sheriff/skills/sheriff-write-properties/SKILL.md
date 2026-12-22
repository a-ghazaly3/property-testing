---
name: sheriff-write-properties
description: >-
  Write, run and fix property-based tests with sheriff (package:sheriff) in a
  Dart or Flutter package. Use when adding property tests, writing a
  `property`, `forAll1`–`forAll4` or `stateful` test, choosing generators,
  modelling a class with a Behaviour, or reading and replaying a sheriff
  failure ("Falsified after …", a `sheriff1:` reproduce string, a
  HealthCheckFailure).
metadata:
  install-from: package
---

# Writing sheriff properties

A property states a law about the code: something that holds for every input. sheriff draws
inputs from generators, checks the law on many random cases, and when one fails, shrinks it to a
simple counterexample and prints a string that replays it. You write the law; sheriff checks the
code against it.

- [references/api.md](references/api.md): every exported name, with signatures and examples.
  Use only names from it.
- [references/patterns.md](references/patterns.md): one runnable example per pattern.
- [references/examples/](references/examples/README.md): a whole test file per pattern, to copy.

## Rules

These hold in every task. Each comes with what to do instead.

1. **Never edit `lib/`** or anything outside `test/`. The code under test is what you check,
   not what you change. When it looks wrong, report it (see [Reporting](#reporting-a-failure)).
2. **Never change a property after it fails.** A failed property is the spec. Don't loosen the
   `expect`, narrow a generator, add an `assume` or `where`, lower `runs`, add `skip:`, or delete
   it. Leave it failing and report the counterexample. Only a person can approve changing it.
   If the package has a `deputy.lock`, also leave alone everything a locked property uses in
   its file (generators, behaviours, helpers, imports); see the `sheriff-use-deputy` skill.
3. **Never use `Random`**, `DateTime.now()` or anything else nondeterministic in a test. Every
   value comes from a generator through `t.draw`, so it shrinks and replays:

   ```text
   final n = Random().nextInt(10);                     // wrong
   final n = t.draw(integers(min: 0, max: 9), label: 'n');  // right
   ```

4. **Label every draw**, and pass `labels:` to every `forAll`: the label names the value in the
   report.
5. **Await everything** inside a property body. A draw after the case ended throws.
6. **Declare properties at the top level of `main` or in a `group`**, never inside another
   property or a `test`.
7. **Use only exported names.** If it isn't in [references/api.md](references/api.md), it
   doesn't exist. Don't call `generator.generate(t)`; call `t.draw(generator, label: …)`.

## Workflow

1. **Read the code under test** and its doc comments. Note what each function promises, and
   which inputs it documents as valid or invalid.
2. **Pick a pattern** for each public function or class (table below). `deputy scan <file>
   --json` suggests one per declaration, if deputy is installed.
3. **Write the tests** in `test/sheriff/<file>_test.dart`, one file per file in `lib/`, one
   `group` per declaration:

   ```text
   import 'package:my_package/shapes.dart';
   import 'package:sheriff/sheriff.dart';
   import 'package:test/test.dart';   // Flutter: package:flutter_test/flutter_test.dart

   void main() {
     group('Rect.area', () {
       property('...', (t) { ... });
     });
   }
   ```

4. **Run them**: `dart test test/sheriff/` (Flutter: `flutter test test/sheriff/`) while you
   write. A passing property prints nothing.
5. **Fix what doesn't compile or load**, and any `HealthCheckFailure`: those are mistakes in
   the test.
6. **A property that fails** with `Falsified after …` found a counterexample. Check that the
   property states what the code documents. If it does, leave it failing and report it. If the
   property itself is wrong (it tests something the code never promised), don't change it:
   leave it failing, add the law you meant as a new property under a new name, and report the
   old one as a suspected mistake in the test, with the reason and the change you propose. A
   person decides whether it changes.
7. **If `deputy` is on `PATH`, finish with `deputy verify --json`** and report from its output:
   that is the check your tests are judged by. The `sheriff-use-deputy` skill covers it.

The package needs sheriff as a dev dependency. If `pubspec.yaml` doesn't list `sheriff` under
`dev_dependencies`, stop and ask the user to run `deputy init --skills`, which adds sheriff and
installs these skills. Don't edit `pubspec.yaml` yourself.

## Choosing a pattern

| Code | Pattern | Law |
|---|---|---|
| `encode`/`decode`, `toJson`/`fromJson`, `format`/`parse` | round trip | `decode(encode(x)) == x` |
| an optimised version of something simple | oracle | `fast(x) == obvious(x)` |
| `normalize`, `sanitize`, `trim`, `dedupe`, `sort` | idempotence | `f(f(x)) == f(x)` |
| `Comparable`, `compareTo`, comparators | ordering | antisymmetric, sorted pairs in order |
| `==` and `hashCode` | equality | `a == b` implies equal hash codes |
| `add`, `merge`, `union`, `combine`, `max`, `min` | commutativity | `f(a, b) == f(b, a)` |
| a known effect of changing the input | metamorphic | `f(change(x))` relates to `f(x)` |
| documented `throws` | expected errors | invalid input throws exactly that |
| any other pure function | invariant | something always true of the result |
| a class whose methods change its state | model-based | a `stateful` behaviour |

Write more than one property per function when it has more than one promise. Prefer the law the
doc comment states over one you infer.

## Generators: bounds and labels

- **Bound by what the code documents, not by what passes.** If a doc says "channels are 0–255",
  draw `integers(min: 0, max: 255)`. If it says nothing, draw the whole type: `integers()`
  reaches the extremes on purpose, and they are where bugs live.
- **Don't narrow a draw to keep arithmetic from overflowing.** Dart `int`s wrap on the VM and on
  mobile, and overflow is a bug the property should report unless the docs rule those inputs
  out. If you think overflow is out of scope, still keep one property over the whole type, and
  report what it finds.
- **Bound to get structure, not to avoid failures**: small key spaces (`sampled(['a', 'b'])`)
  make collisions and equal values common, which is what many laws need.
- **Prefer a bounded generator to `where` or `assume`.** `integers(min: 1)`, not
  `integers().where((n) => n > 0)`. Too many rejected cases fail the health check.
- **Build domain objects with `composite`**, and give them a readable `toString`: only the
  outer label appears in the report.

  ```text
  final rects = composite((t) => Rect(
        t.draw(integers(min: 0), label: 'width'),
        t.draw(integers(min: 0), label: 'height'),
      ));
  final rect = t.draw(rects, label: 'rect');
  ```

- **In `oneOf`, list the simplest generator first.** A failure shrinks within the branch that
  found it, and doesn't move to an earlier branch, so a counterexample from a later branch can
  stay more complex than one an earlier branch would give. For one range of integers, use one
  `integers(min: …, max: …)`, not a `oneOf` of sub-ranges.
- Enums: `enums(Color.values)`. A fixed set of values: `sampled(['GET', 'POST'])`. Optional
  values: `nullable(g)`. Two draws where one depends on the other: `flatMap`.
- `sets` and `maps` need distinct elements or keys; from a small space, keep `maxLength` at most
  the number of distinct values.

## Behaviours: stateful testing

Use `stateful` for a class whose methods change its state. Write:

- a **model**: a plain, obviously correct version of the state (a `List`, a `Map`, an `int`),
  never a call into the code under test;
- a **`Harness`** that creates (and disposes of) a fresh instance per case;
- one **`action`** per public method that changes state, or that reads it;
- **`Invariant`s** that compare the SUT with the model after every step.

In a Flutter test file, import Flutter with `hide Action`
(`import 'package:flutter/material.dart' hide Action;`): it exports its own `Action`.

```text
final class TodoBehaviour extends Behaviour<TodoModel, TodoList> {
  final ids = Pool<int>('ids');

  @override
  Harness<TodoList> get harness =>
      Harness(create: TodoList.new, dispose: (sut) => sut.close());
  @override
  TodoModel initial() => TodoModel();
  @override
  List<Pool<Object?>> get pools => [ids];

  @override
  List<Action<TodoModel, TodoList>> get actions => [
        action('add',
            args: (t) => t.draw(strings(maxLength: 8), label: 'title'),
            run: (sut, title) {
              final id = sut.add(title);
              ids.add(id);                       // later actions draw it
              return id;
            },
            update: (model, title) => model.open++),
        action('complete',
            precondition: (_) => !ids.isEmpty,  // required before drawing from a pool
            args: (t) => t.draw(ids.consume(), label: 'id'),
            run: (sut, id) => sut.complete(id),
            update: (model, id) => model.open--),
      ];

  @override
  List<Invariant<TodoModel, TodoList>> get properties => [
        Invariant('open count matches', (model, sut) => expect(sut.openCount, model.open)),
      ];
}

void main() => stateful('TodoList matches its model', TodoBehaviour());
```

- Make actions with `action(...)`, never an `Action(...)` constructor: `action` lets Dart infer
  each argument type from `args`.
- An action without `args` gets `null`: write `(sut, _)`.
- `postcondition` runs after `update`, so compare `run`'s result with the updated model; to
  compare with a value the model drops, keep it in the model during `update`.
- `precondition` guards actions that need a non-empty model or pool. Without one, a draw from an
  empty pool throws with the precondition to add.
- `Settings(maxSteps: 20)` shortens sequences (default 50). Random cases run near `maxSteps`
  steps, and a failure shrinks to a few.

## Reading a failure

A failing property throws a `PropertyFailure`. `dart test` shows the original error first, then
sheriff's report:

```text
Expected: be in range from 0 (inclusive) to 0 (inclusive)
  Actual: <-1>

Falsified after 6 cases, shrunk 6 times.
  n = 1
  a = 0
  b = 0
Reproduce: add reproduce: 'sheriff1:AAIAAAAA' to forAll3('clamp stays in range')
```

- The first lines are the error from the failing `expect`, for the **shrunk** case.
- `  <label> = <value>` lines are the counterexample: the simplest input sheriff found that
  still fails the same way. Values are `toString()` output, cut at 500 characters.
- `  note: <message>` lines, if any, come from `t.note(...)` in the failing case.
- `Reproduce:` is the exact code change that replays this case.

A stateful failure lists the steps and the check that failed:

```text
Falsified after 3 cases, shrunk 8 times.
  1. push(value: 1)
  2. push(value: 0)
  3. push(value: 0)
  4. pop()
  postcondition of pop failed at step 4
Reproduce: add reproduce: 'sheriff1:AgAAAAICAAAAAAIAAAAAAgAC' to stateful('a stack matches a list')
```

The last step line says where it failed: `invariant '<name>' failed after step N`,
`postcondition of <action> failed at step N`, `<action> threw at step N`, and so on.

A `HealthCheckFailure` isn't a counterexample: the test couldn't be checked properly. Its
message gives the fix as code. Apply it; that is a fix to how inputs are drawn, not a change to
the law. There are three ([api.md](references/api.md#failures) has the detail):

- **too many rejected cases**: replace the `where` or `assume` it names with a bounded
  generator, e.g. `integers(min: 1)`;
- **cases too large**: bound the draw it names (`maxLength: 3`), or lower `maxSteps`;
- **coverage not met**: a `t.cover(...)` held in too few cases; draw more of those cases.

To see what a run drew, `t.collect(value, label: …)` and `t.classify(condition, label)` count
the cases, and `t.cover(percent, condition, label)` fails the health check when a kind of case
the law needs is too rare. A passing run shows the counts with `Verbosity.verbose`.

## Replaying a failure

- **One case:** add the `reproduce:` argument from the report. Only that case runs.

  ```text
  forAll3('clamp stays in range', integers(), integers(min: 0, max: 50),
      integers(min: 0, max: 50), (n, a, b) { ... },
      labels: ['n', 'a', 'b'], reproduce: 'sheriff1:AAIAAAAA');
  ```

  Use it to debug, then remove it again: a property with `reproduce:` checks only that case.
- **The whole run:** `SHERIFF_SEED=<hex> dart test <file>` repeats a run's random sequence.
  The seed is in the JSON record (below). `SHERIFF_RUNS=1000` runs more cases.
- **Machine-readable:** `SHERIFF_REPORT=json dart test --reporter json <file>` prints one
  `SHERIFF/1 {…}` line per property, with `status`, `verdict`, `wording`, `evidence.seed`, and
  `failure` (`counterexample`, `steps`, `stepFailure`, `reproduce`). Under `flutter test`, pass
  `--dart-define=SHERIFF_REPORT=json`.

## Reporting a failure

Report each failed property to the user, raw, without fixing the code:

```text
Bug: <property description> (test/sheriff/<file>_test.dart:<line>)
Counterexample: <label> = <value>, … (or the numbered steps)
Error: <first lines of the error>
Reproduce: reproduce: 'sheriff1:…'
Likely cause: <one sentence, pointing at lib/<file>.dart:<line>>
```

For a passing property, quote sheriff's verdict wording as it is, e.g. "held on 100 random cases
(seed 4f2a9c11)". Don't call code "bug-free" or "verified", and don't turn the run into a
percentage of correctness: a property covers only its own law, on the inputs it drew.
