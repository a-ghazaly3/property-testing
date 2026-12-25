---
name: sheriff-use-deputy
description: >-
  Drive the deputy CLI to add and check sheriff property tests in a Dart or
  Flutter package. Use when asked to generate, add, run or check property-based
  tests with deputy or sheriff, when running any `deputy` command (doctor,
  scan, brief, verify, approve, init), when reading deputy's `--json` output
  or exit codes, or when deputy reports a locked property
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
use. Its [examples](../sheriff-write-properties/references/examples/README.md) are whole test
files to copy from.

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
5. **Pass `--json`** and read stdout as one JSON document. Logs go to stderr.
6. **Read `deputy.lock` before editing a test file** (it may not exist yet). Don't touch a
   locked property, or anything it uses in that file: the generators, behaviours, helpers,
   locals and imports. deputy's fingerprint covers all of them. To test more, add new
   properties and helpers under new names. A new property that needs a new import goes in a
   new test file.
7. **Run `deputy verify --json` yourself before you report**, and report from its output. Your
   own `dart test` runs are for while you write.

## The loop

Run every command from the package root (where `pubspec.yaml` is).

```sh
deputy doctor --json                  # 1. is the setup ready?
deputy scan lib/ --json               # 2. what to test, and which pattern fits
deputy brief lib/<file>.dart --json   # 3. the brief for one file, then write its tests
deputy verify --json                  # 4. format, analyze, run, check the lock
# 5. act on the exit code (table below), then run verify again
# 6. report to the user
```

1. **`deputy doctor --json`** (`deputy.doctor/1`) runs every setup check and changes nothing.
   Each entry in `checks` has an `id`, a `status` (`ok`, `warn`, `fail` or `skipped`), a
   `message`, a `hint` with the fix, and a `code`. A `fail` makes doctor exit 4; a `warn` never
   blocks. In this loop:
   - a `fail` on `dart`, `flutter` or `config`, or on `sheriff` because the pubspec doesn't
     depend on it, blocks you: show the user the check's `message` and `hint`, and stop;
   - `git`, `agent`, and `sheriff` with code `package.no_lockfile`, are about runs where deputy
     starts an agent of its own (`generate`, `verify --agent`). You run neither, so carry on.
     Don't commit, install an agent, or run `pub get` to clear them;
   - `skills` warns when the skills are missing or differ from the sheriff the package
     resolves. Tell the user; the fix is `deputy init --skills`.
2. **`deputy scan <file|dir> --json`** (`deputy.scan/1`) reads `lib/` without running anything.
   Each entry in `files` has its `path`, its `declarations`, and `candidates`, each naming a
   `pattern`, the `declarations` it covers, and a `why`:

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
3. **`deputy brief <file> --json`** (`deputy.brief/1`), once per file in `lib/`: `brief` is
   Markdown with the task, the rules, the file's source, its scan result, the API sheet and the
   pattern catalogue; `testFile` is where its tests go; `next` is the verify command for that
   file. It changes nothing. Then **write the tests** in `testFile` (by default
   `test/sheriff/<file>_test.dart`): one `group` per declaration, a `label:` on every draw and
   `labels:` on every `forAll`.
4. **`deputy verify [<test file|dir>...] --json`** (`deputy.verify/1`) runs every `_test.dart`
   under the `tests` directory of `deputy.yaml` (default `test/sheriff/`), or the files and
   directories you pass. It runs `pub get`, formats the test files, analyzes them, runs them
   with sheriff's JSON records on, checks the property lock, and writes
   `.dart_tool/deputy/report.md` and `report.json`. Check one file with the brief's `next`
   plus `--json` while you work; finish with a plain `deputy verify --json`.
5. **Act on the exit code** and repeat until verify exits 0, or 1 with only real
   counterexamples left. `next` in the output is the command to run next (null when every test
   passed).

If your environment won't let you run a deputy command, say which in your report. `doctor` and
`brief` only help: without them, use `scan` and this skill's references. `verify` is the check
your work is judged by; if it can't run, run `dart test test/sheriff/` (`flutter test` in a
Flutter package) and say that verify didn't run.

## Exit codes

| Exit | Meaning | What to do |
|---|---|---|
| 0 | everything ran, and every test passed | Report each property's `wording`. Done. |
| 1 | a test failed | Each failed property with a `failure` found a counterexample: report it, don't change it. Status `healthCheck` is a test problem: apply the fix in `property.healthCheck` and rerun. A plain `test` that failed: read its `error`. |
| 2 | the tests don't compile or load | Fix the test files from `diagnostics` and `loadErrors`, then rerun. 2 wins over 1: failures can be listed too. |
| 3 | a guard or property-lock violation | Read `error.code` ([The property lock](#the-property-lock)). Usually a locked property changed: put it back as `deputy.lock` holds it. |
| 4 | a blocking problem in the setup | From `doctor`: read its `checks` (step 1). From another command: follow `error.hint`, e.g. `package.not_found` means run from the package root. Ask the user before changing anything outside `test/`. |
| 64 | a usage error | Fix the command line as `error.hint` says. `verify.no_tests`: write tests first. `lock.duplicate_name`: give each test its own description. `config.*`: ask the user to fix `deputy.yaml`. `needs.terminal`: a step only a person can take; ask them. `command.not_implemented`: skip that command, and don't follow its hint. |
| 70 | a bug in deputy | Stop and give the user the whole output. |

## Reading `deputy verify --json`

Trimmed to what you act on:

```json
{
  "schema": "deputy.verify/1",
  "status": "failed",
  "tests": [
    {
      "testId": 4,
      "name": "Stack a stack matches a list",
      "file": "test/sheriff/stack_test.dart",
      "line": 41,
      "status": "failed",
      "property": {
        "description": "a stack matches a list",
        "kind": "stateful",
        "verdict": null,
        "wording": null,
        "seed": "03d5eb1b",
        "failure": {
          "error": "Expected: <1>\n  Actual: <0>",
          "counterexample": [],
          "steps": ["push(value: 0)", "push(value: 0)", "push(value: 1)", "pop()"],
          "stepFailure": "postcondition of pop failed at step 4",
          "notes": [],
          "reproduce": "sheriff1:AgAAAAACAAAAAAIAAAACAgAC"
        },
        "healthCheck": null
      },
      "error": null
    }
  ],
  "totals": {"tests": 6, "properties": 6, "passed": 5, "failed": 1, "healthCheck": 0,
             "skipped": 0, "didNotFinish": 0},
  "diagnostics": [],
  "loadErrors": [],
  "lock": {"locked": [{"id": "9f2c41d0", "file": "test/sheriff/stack_test.dart",
                      "name": "Stack a stack matches a list", "seed": "03d5eb1b",
                      "reproduce": "sheriff1:AgAAAAACAAAAAAIAAAACAgAC"}],
           "added": ["9f2c41d0"], "cleared": [], "changed": []},
  "next": "deputy verify"
}
```

- `status` is `passed`, `failed` or `compile-errors`. `tests[].status` is `passed`, `failed`,
  `healthCheck`, `skipped` or `didNotFinish`.
- For `property`, `kind` is `property`, `forAll` or `stateful`. A failure has either a
  `counterexample` (`[{"label": "xs", "value": "[3, 1]"}]`) or, for `stateful`, `steps` and
  `stepFailure`. `notes` holds the failing case's `t.note(...)` messages. `healthCheck` is the
  health check's message, with its fix as code.
- `wording` is sheriff's verdict sentence for a passing property, such as
  `held on 100 random cases (seed 4f2a9c11). …`. Quote it as it is.
- `diagnostics` are analyzer errors and `loadErrors` are compile or load errors, each with a file
  and line.
- An error, from any command, is a `deputy.error/1` document instead, with the fix in `hint`:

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
     "hint": "To drop the change, put the property back as deputy.lock stores it (each entry's `source`, under `properties.<id>`) in test/sheriff/stack_test.dart, then run deputy again. If the change is intended, a person must review it and run `deputy approve 9f2c41d0` in their own terminal."}}
  ```

  Put the property back exactly as it was locked: `deputy.lock` holds its text under
  `properties.<id>.source`: the file's imports, the declarations the property uses, then its
  call. Restore those parts in the test file without duplicating what's already there
  (formatting and comments don't count), keep your other properties, and run verify again. An
  entry with `"scope": "file"` means deputy couldn't find the property's call, so it locked the
  whole file: restore that file whole, and put new properties in a new file. Don't `git checkout` the test file: it may be untracked, and it would drop your other
  new properties too.
- If you believe the property itself is wrong (it checks something the code never promised),
  don't change it. `deputy approve <id>` needs a person at an interactive terminal: with
  `--json`, or from your shell, it fails with `needs.terminal` (exit 64). Ask the user:

  > The property "Stack a stack matches a list" (test/sheriff/stack_test.dart:41) failed and is
  > locked. I think the property is wrong because <reason>. The change I propose is <diff>. If
  > you agree, apply it and run `deputy approve 9f2c41d0` in your terminal.

  Meanwhile, or when no one can answer (a headless run), leave it failing and add the law you
  meant as a new property under a new name. Report both: the locked one as a suspected mistake
  in the test, and what the new one found.

- When the user fixes the code in `lib/` and the locked property passes, also replayed with the
  seed that failed, verify removes its entry by itself (`lock.cleared`).
- `lock.invalid` (exit 3) means `deputy.lock` was edited: ask the user to restore it
  (`git checkout -- deputy.lock`, as the hint says).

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

Then list the properties that passed with their `wording`, anything you couldn't test, and the
exit code of your last `deputy verify --json`. Say what was checked and how: "held on 100
random cases" for that law. Never call the code "bug-free" or "verified", and never give a
percentage of correctness.

## Setup: installing deputy and the skills

`deputy` must be on `PATH`. If it isn't, ask the user to install it (it's never added to the
package):

```sh
dart pub global activate --source git https://github.com/a-ghazaly3/sheriff.git --git-path deputy --git-ref v0.1.0
```

Then, in the package, `deputy init --skills` adds sheriff as a dev dependency, writes
`deputy.yaml`, and installs these skills into `.claude/skills/` and `.agents/skills/`. Running
it again changes nothing that's already set up. On Dart 3.11 (Flutter 3.41) it needs the
`skills` CLI activated once first, or it fails with `tool.not_found`:

```sh
dart pub global activate skills
deputy init --skills
```

These change files outside `test/`, so they're for the user to run, not you.

Without deputy, follow `sheriff-write-properties` and run the tests with `dart test test/sheriff/`
(`flutter test` in a Flutter package).
