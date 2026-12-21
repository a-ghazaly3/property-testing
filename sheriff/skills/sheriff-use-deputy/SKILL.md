---
name: sheriff-use-deputy
description: >-
  Drive the deputy CLI to add and check sheriff property tests in a Dart or
  Flutter package. Use when asked to generate, add, run or check property-based
  tests with deputy or sheriff, when running any `deputy` command
  (scan, verify, approve), when reading deputy's `--json`
  output or exit codes, or when deputy reports a locked property
  (`property.changed_after_failure`, `deputy.lock`).
metadata:
  install-from: package
---

# Using deputy

deputy is a CLI that scans a package, runs sheriff property tests and checks the result. You, the
agent, drive it as a tool from your own session: you write the tests, deputy checks them. deputy
never edits `lib/`, and neither do you.

This skill covers the loop. How to write the properties themselves is in the
`sheriff-write-properties` skill, installed next to this one. Its API sheet,
[api.md](../sheriff-write-properties/references/api.md), and its pattern catalogue,
[patterns.md](../sheriff-write-properties/references/patterns.md), are the only sheriff API to
use.

## Rules

1. **Write only under `test/`.** Never edit `lib/`, `pubspec.yaml`, `deputy.yaml` or
   `deputy.lock`. When something outside `test/` must change, ask the user.
2. **Never change a property that failed.** A failed property is the spec, and deputy locks it
   (`deputy.lock`). Leave it failing and report it. Changing it makes `deputy verify` exit 3.
3. **Never run `deputy approve`**, and never try to get around its terminal check (`script`,
   `expect`, `unbuffer`, piping `yes`). Only a person approves a change to a failed property.
   Ask the user (see [The property lock](#the-property-lock)).
4. **Don't start a nested agent.** Run `deputy verify` without `--agent`, and don't run
   `deputy generate`, unless the user asks for them.
5. **Always pass `--json`** and read stdout as one JSON document. Logs go to stderr.
6. **Read `deputy.lock` before editing a test file** (it may not exist yet). Don't touch a
   locked property, or anything it uses in that file: the generators, behaviours, helpers,
   locals and imports. deputy's fingerprint covers all of them. To test more, add new
   properties and helpers under new names.

## The loop

Run every command from the package root (where `pubspec.yaml` is).

```sh
deputy scan lib/ --json               # 1. what to test, and which pattern fits
# 2. write test/sheriff/<file>_test.dart for each file in lib/
deputy verify --json                  # 3. format, analyze, run, check the lock
# 4. act on the exit code (table below), then run verify again
# 5. report to the user
```

1. **`deputy scan <file|dir> --json`** reads `lib/` without running anything. Each file's
   `candidates` name a `pattern`, the `declarations` it covers, and a `why`:

   ```json
   {"pattern": "model-based", "declarations": ["Stack"],
    "reach": "exhaustive-ready", "provable": false,
    "why": "Mutable field `_items`, changed by `push` and `pop`: test it with a Behaviour against a model. Action arguments `int` can be enumerated within bounds."}
   ```

   `model-based` means a class with state: write a `stateful` behaviour. `reach` and
   `provable` say which verdict a property could reach later; in v0.1 every property gets
   **tested**, so write it the same way whatever they say. Each pattern has an
   example in [patterns.md](../sheriff-write-properties/references/patterns.md). Cover every
   candidate, and add properties for what the doc comments promise.
2. **Write the tests** in the `tests` directory of `deputy.yaml` (default `test/sheriff/`): one
   `test/sheriff/<file>_test.dart` per file in `lib/`, one `group` per declaration, a `label:`
   on every draw and `labels:` on every `forAll`.
3. **`deputy verify --json`** runs every `_test.dart` under that directory (or the files and
   directories you pass). It formats them, analyzes them, runs them with sheriff's JSON
   records on, checks the property lock, and writes `.dart_tool/deputy/report.md` and
   `report.json`.
4. **Act on the exit code** and repeat until verify exits 0, or 1 with only real
   counterexamples left. `next` in the output is the command to run next.

## Exit codes

| Exit | Meaning | What to do |
|---|---|---|
| 0 | every test passed | Report each property's `wording`. Done. |
| 1 | a test failed | Each failed property with a `failure` found a counterexample: report it, don't change it. A `healthCheck` is a test problem: apply its fix and rerun. A plain `test` that failed: read its `error`. |
| 2 | the tests don't compile or load | Fix the test files from `diagnostics` and `loadErrors`, then rerun. 2 wins over 1: failures can be listed too. |
| 3 | a guard or property-lock violation | Read `error.code` below. Usually a locked property changed: put it back as `deputy.lock` holds it. |
| 4 | a blocking problem in the setup | Follow `error.hint` (e.g. run `dart pub get`). Ask the user before changing anything outside `test/`. |
| 64 | a usage error | Fix the command line as `error.hint` says (`verify.no_tests`: write tests first). For `command.not_implemented`, skip that command and don't follow its hint. |
| 70 | a bug in deputy | Stop and give the user the whole output. |

## Reading `deputy verify --json`

Trimmed to what you act on:

```json
{
  "schema": "deputy.verify/1",
  "status": "failed",
  "tests": [
    {
      "name": "Stack a stack matches a list",
      "file": "test/sheriff/stack_test.dart",
      "line": 41,
      "status": "failed",
      "property": {
        "kind": "stateful",
        "verdict": null,
        "wording": null,
        "seed": "03d5eb1b",
        "failure": {
          "error": "Expected: <1>\n  Actual: <0>",
          "counterexample": [],
          "steps": ["push(value: 0)", "push(value: 0)", "push(value: 1)", "pop()"],
          "stepFailure": "postcondition of pop failed at step 4",
          "reproduce": "sheriff1:AgAAAAACAAAAAAIAAAACAgAC"
        },
        "healthCheck": null
      },
      "error": null
    }
  ],
  "totals": {"tests": 6, "properties": 6, "passed": 5, "failed": 1, "healthCheck": 0},
  "diagnostics": [],
  "loadErrors": [],
  "lock": {"locked": [{"id": "9f2c41d0", "file": "test/sheriff/stack_test.dart",
                      "name": "Stack a stack matches a list", "seed": "03d5eb1b",
                      "reproduce": "sheriff1:AgAAAAACAAAAAAIAAAACAgAC"}],
           "added": ["9f2c41d0"], "cleared": [], "changed": []},
  "next": "deputy verify"
}
```

- `tests[].status` is `passed`, `failed`, `healthCheck`, `skipped` or `didNotFinish`.
- For `property`, `kind` is `property`, `forAll` or `stateful`. A failure has either a
  `counterexample` (`[{"label": "xs", "value": "[3, 1]"}]`) or, for `stateful`, `steps` and
  `stepFailure`.
- `wording` is sheriff's verdict sentence for a passing property, such as
  `held on 100 random cases (seed 4f2a9c11). …`. Quote it as it is.
- `diagnostics` are analyzer errors and `loadErrors` are compile or load errors, each with a file
  and line.
- An error, from any command, is always this shape, with the fix in `hint`:

  ```json
  {"schema": "deputy.error/1", "command": "verify",
   "error": {"code": "verify.no_tests", "message": "…", "hint": "…"}}
  ```

## The property lock

When verify sees a property fail with a counterexample, it adds the property to `deputy.lock`
(`lock.added`), with a fingerprint of its source. From then on:

- If the property's source changes, or it's removed or renamed, verify exits 3 with
  `property.changed_after_failure`:

  ```json
  {"schema": "deputy.error/1", "command": "verify",
   "error": {"code": "property.changed_after_failure",
     "message": "A property locked in deputy.lock after failing has changed since: \"Stack a stack matches a list\" in test/sheriff/stack_test.dart (id 9f2c41d0) changed. A failed property is the spec: fix the code under test, not the property.",
     "hint": "A person must review the change and run `deputy approve 9f2c41d0` in their own terminal. To drop the change instead: `git checkout -- test/sheriff/stack_test.dart`."}}
  ```

  Put the property back exactly as it was locked: `deputy.lock` holds its text under
  `properties.<id>.source`, the declarations it uses, then its call. Restore that text in the
  test file (formatting and comments don't count), keep your other properties, and run verify
  again. Use the hint's `git checkout` only when the file is committed and holds nothing else
  of yours: it throws away every change in the file, and fails on a file git doesn't track.
  Or ask the user to review your change and run `deputy approve <id>`.
- If you believe the property itself is wrong (it checks something the code never promised),
  don't change it. Ask the user:

  > The property "Stack a stack matches a list" (test/sheriff/stack_test.dart:41) failed and is
  > locked. I think the property is wrong because <reason>. The change I propose is <diff>. If
  > you agree, apply it and run `deputy approve 9f2c41d0` in your terminal.

- When the user fixes the code in `lib/` and the locked property passes, verify removes its
  entry by itself (`lock.cleared`).
- `lock.invalid` (exit 3) means `deputy.lock` was edited: restore it with
  `git checkout -- deputy.lock`.

## Reporting to the user

When verify ends with exit 0 or 1, report the raw results. Don't fix `lib/` and don't change a
failed property. For each failed property:

```text
Bug: <property name> (<file>:<line>)
Counterexample: <label> = <value>, … (or the numbered steps, then stepFailure)
Error: <first line of failure.error>
Reproduce: reproduce: '<failure.reproduce>'
Locked in deputy.lock as <id>.
Likely cause: <one sentence, pointing at lib/<file>.dart:<line>>
```

Then list the properties that passed with their `wording`, and anything you couldn't test.
Say what was checked and how: "held on 100 random cases" for that law. Never call the code
"bug-free" or "verified", and never give a percentage of correctness.

## When deputy isn't installed

`deputy` must be on `PATH`. If it isn't, ask the user to install it (it's never added to the
package):

```sh
dart pub global activate --source git https://github.com/a-ghazaly3/property-testing.git --git-path deputy
```

Without deputy, follow `sheriff-write-properties` and run the tests with `dart test test/sheriff/`
(`flutter test` in a Flutter package).
