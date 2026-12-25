# sheriff

Property-based testing for Dart and Flutter, built to be driven by AI agents.

Instead of writing one test per example, you write a **property**: a claim that should hold for
every input, such as "decoding what you encoded gives back the original" or "a discount never
raises the price". The engine draws hundreds of inputs, and when one breaks the claim it shrinks
it to the simplest input that still fails and prints a string that replays it.

The repository has two packages:

| Package | What it is |
|---|---|
| [**sheriff**](sheriff/) | The engine. You write the law, and sheriff checks the code against it: generators, properties, stateful testing, shrinking, reproduce strings and JSON records. Pure Dart, so it runs on the VM and in Flutter tests. |
| [**deputy**](deputy/) | A command-line tool that hands property-test work on a Dart package to an AI agent, then checks what the agent wrote: it formats, analyzes and runs the tests, undoes anything the agent changed outside `test/`, and locks every property that fails so it can't be weakened to pass. |

Two agent skills ship with sheriff: one teaches an agent to write sheriff properties, the other to
drive deputy.

## Why

Agents can write tests quickly, but a test an agent wrote proves only what the agent thought to
check. A property states what must hold for every input, and the engine searches for the input
that breaks it. The rule throughout this project: **the agent proposes, a checker decides.**
Nothing an agent writes counts until the compiler, the tests and deputy's guard accept it, and a
failing property is the spec, not something to edit until it passes.

Each property earns a **verdict** that says exactly what was checked:

- **tested**: held on N random cases, with the seed and a 95% confidence bound on how often an
  input breaks it. This is what v0.1 gives.
- **exhaustive**: held on every input within stated bounds. Planned.
- **proven**: a law proved in Lean, linked back to the Dart code. Planned.

## Quick start: sheriff

sheriff isn't on pub.dev. Add it as a git dev-dependency:

```sh
dart pub add 'dev:sheriff:{"git":{"url":"https://github.com/a-ghazaly3/sheriff.git","path":"sheriff","ref":"v0.1.0"}}'
dart pub add dev:test
```

In a Flutter app, use `flutter pub add` for the first line; the app already has `flutter_test`.

Write a property in `test/`, next to your other tests:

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

Run it with `dart test` (or `flutter test`). `dedupe` sorts its result, so the property fails, and
sheriff reports the smallest input it found:

```text
  Falsified after 1 case, shrunk 9 times.
    xs = [0, -1]
  Reproduce: add reproduce: 'sheriff1:AgAAAgABAQ' to property('dedupe keeps the first-seen order')
```

Each run starts from a fresh seed, so yours may find another counterexample, such as
`xs = [1, 0]`, with its own reproduce string. Add the `reproduce:` argument to the property to
replay exactly that case while you debug. A passing property prints nothing.

The [sheriff README](sheriff/README.md) covers generators, `forAll1`–`forAll4`, stateful testing
against a model, `assume`/`note`/`collect`/`classify`/`cover`, settings, Flutter, and the
`SHERIFF_REPORT=json` records. [`sheriff/example/`](sheriff/example/) has one runnable test file per
pattern: round trip, invariant, monotonicity, error contract, the whole type and its documented
range, a stateful model, and the insight tools.

## Quick start: deputy

Install deputy globally (it needs Dart 3.11 or later, the Dart in Flutter 3.41):

```sh
dart pub global activate --source git https://github.com/a-ghazaly3/sheriff.git --git-path deputy --git-ref v0.1.0
dart pub global activate skills   # once, for `deputy init --skills` on Dart 3.11
```

Then, in a package that is a git repository with a clean work tree:

```sh
deputy init --skills          # write deputy.yaml, add sheriff, install the agent skills
deputy doctor                 # check the setup
deputy scan lib/              # list public functions and the property patterns that fit them
deputy generate lib/cart.dart # brief an agent, check what it changed, run its tests
deputy verify                 # format, analyze and run the properties; write the report
```

There are two ways to work:

- **deputy drives the agent.** `deputy generate` writes a brief and runs the agent you configure
  (`claude` for Claude Code, or any CLI), then checks the result.
- **The agent drives deputy.** An agent already in a session runs `deputy scan --json`,
  `deputy brief`, writes the tests, then `deputy verify --json`. The `sheriff-use-deputy` skill
  teaches this loop.

Every command takes `--json`, logs to stderr, gives each error a stable code and a hint with the
fix, and never prompts without a terminal. The [deputy README](deputy/README.md) has a full
walkthrough, every command, the guard, the property lock, `deputy.yaml`, and the exit and error
codes.

## What's in v0.1

- **sheriff:** `property` and `forAll1`–`forAll4`; generators for numbers, text, collections,
  records, enums and recursive values, with `map`, `flatMap`, `where` and `composite`; stateful
  testing with `stateful`; shrinking; reproduce strings; `SHERIFF/1` JSON records; health checks;
  misuse errors that give the fix as code. Dart 3.5 or later, on the VM and under `flutter test`.
- **deputy:** `init`, `doctor`, `scan`, `brief`, `generate`, `verify` and `approve`, with the
  guard and the property lock.
- **Skills:** `sheriff-write-properties` (with the API sheet and a pattern catalogue) and
  `sheriff-use-deputy`.

Not yet: exhaustive mode, laws (`law1`–`law4`), Lean proofs (`deputy prove`), and
`sheriff_flutter` for widget properties. Nothing is published on pub.dev yet; both packages
install from git.

Android and iOS, through Flutter, are the main target. The engine also runs on the web (JS and
wasm), but v0.1 doesn't require it.

## Repository layout

| Path | Contents |
|---|---|
| [`sheriff/`](sheriff/) | The engine, its examples, the record's JSON Schema, and the agent skills in `skills/` |
| [`deputy/`](deputy/) | The CLI |
| [`examples/cart/`](examples/cart/) | A small package with planted bugs, used to test deputy and to trial agents. `properties/` is a spoiler: it says where the bugs are. |
| [`docs/`](docs/) | [`DESIGN.md`](docs/DESIGN.md) (the design and its decisions), [`SPEC.md`](docs/SPEC.md) (the v0.1 spec), [`PLAN.md`](docs/PLAN.md) (the v0.1 plan) and agent-trial records in `trials/` |

## Development

The repository is a pub workspace. From the root:

```sh
dart pub get                                    # resolve every package
dart format .
dart analyze --fatal-infos
(cd sheriff && dart test)
(cd deputy && dart test)                        # includes an end-to-end run on examples/cart
(cd examples/cart && dart test)
(cd sheriff && dart run tool/check_rules.dart)  # sheriff/lib: no dart:io, no direct Random
```

CI (`.github/workflows/ci.yaml`) runs these, plus sheriff on Dart 3.5.0, inside a Flutter 3.41
app, and on Chrome. [`CLAUDE.md`](CLAUDE.md) lists every command and the rules the code follows.

## License

BSD 3-Clause. See [`LICENSE`](LICENSE).
