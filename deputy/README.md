# deputy

The command-line tool that hands property-test work on a Dart package to an AI
agent. The agent proposes sheriff properties, and deputy checks them: it
formats, analyzes and runs them, undoes anything the agent changed outside
`test/`, locks every property that fails, and writes a report. Nothing an
agent writes counts until those checks accept it.

There are two ways to use it:

- **deputy drives the agent.** `deputy generate lib/foo.dart` writes a brief,
  runs the agent on it (`claude`, or any CLI you configure), and checks what it
  wrote.
- **The agent drives deputy.** An agent already in a session (Claude Code,
  Codex, …) runs `deputy doctor`, `deputy scan --json`, `deputy brief`, writes
  the tests, then runs `deputy verify --json`. No adapter, no nested agent.
  sheriff's `sheriff-use-deputy` skill teaches this loop.

deputy is built for people and for agents: every command takes `--json`, logs
go to stderr, every error has a stable code and a hint with the fix, and
nothing prompts without a terminal.

## Contents

- [Install](#install)
- [Walkthrough](#walkthrough): `init` to the report on a sample package
- [Commands](#commands): [`init`](#deputy-init), [`doctor`](#deputy-doctor),
  [`scan`](#deputy-scan), [`brief`](#deputy-brief),
  [`generate`](#deputy-generate), [`verify`](#deputy-verify),
  [`approve`](#deputy-approve), [`prove`](#deputy-prove)
- [Agents](#agents): `claude`, `print`, `custom`
- [The guard](#the-guard)
- [The property lock](#the-property-lock)
- [`deputy.yaml`](#deputyyaml)
- [Output](#output): `--json`, stderr, terminals
- [Exit codes](#exit-codes)
- [Error codes](#error-codes)

## Install

deputy is installed globally, never added to an app:

```sh
dart pub global activate --source git https://github.com/a-ghazaly3/sheriff.git --git-path deputy --git-ref v0.1.0
```

Change `--git-ref` to pick another version (`main` for the latest development one), and use the same ref for deputy and
for the sheriff your package depends on (`deputy doctor` warns when they
differ). Make sure `~/.pub-cache/bin` is on `PATH`.

deputy needs the Dart SDK (3.11 or later, the one in Flutter 3.41), and
Flutter for a Flutter package. Running an agent also needs git. To install
sheriff's agent skills with `deputy init --skills` on Dart 3.11, activate the
skills CLI once:

```sh
dart pub global activate skills
```

## Walkthrough

This runs deputy from `init` to the report on a small package, `text_tools`,
with two string helpers. One of them has a bug:

```dart
// lib/text_tools.dart
/// Collapses each run of whitespace in [text] to one space, and trims both
/// ends.
String normalizeSpaces(String text) =>
    text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');

/// Shortens [text] to at most [maxLength] characters, ending with `…` when
/// it cuts. [maxLength] must be at least 1.
String truncate(String text, int maxLength) {
  if (text.length <= maxLength) return text;
  return '${text.substring(0, maxLength)}…';
}
```

The package is a git repository with one commit, and `test` in its
`dev_dependencies`. The agent is `print`, so no agent runs: the walkthrough
writes the test file by hand, where an agent would. Everything below is the
real output of each command, run from the package root.

### 1. `init`

```console
$ deputy init --agent print --skills
deputy: adding sheriff: dart pub add 'dev:sheriff:{"git":{"url":"https://github.com/a-ghazaly3/sheriff.git","path":"sheriff","ref":"v0.1.0"}}'
deputy: installing skills: dart run skills@ get -p sheriff --all --agent claude
deputy: this Dart SDK has no `dart run <package>@`, so deputy runs the activated skills CLI.
deputy: installing skills: dart pub global run skills get -p sheriff --all --agent claude
deputy: installing skills: dart pub global run skills get -p sheriff --all --agent codex
deputy.yaml: created (agent: print)
sheriff: added (git ref v0.1.0, in dev_dependencies) with `dart pub add`
skills: installed in .claude/skills/ (sheriff-use-deputy, sheriff-write-properties)
skills: installed in .agents/skills/ (sheriff-use-deputy, sheriff-write-properties)
Next: write sheriff properties under test/sheriff/ and run them with `dart test`.
```

The `deputy:` lines are logs on stderr; the rest is the result on stdout. Commit
what `init` added (`pubspec.yaml`, `pubspec.lock`, `deputy.yaml`, and the
skills with `.config/dart_skills/`), since an agent run needs a clean work tree.

### 2. `doctor`

```console
$ deputy doctor
ok    dart    Dart 3.11.5
skip  flutter Not needed: text_tools doesn't depend on the flutter SDK.
ok    config  deputy.yaml: agent print, tests under test/sheriff.
ok    sheriff sheriff 0.1.0 resolves (git ref v0.1.0, in dev_dependencies).
ok    git     A git work tree with nothing uncommitted outside test/, so deputy can undo what an agent changes.
ok    agent   print: deputy writes the brief and runs no agent. Give the brief to yours.
ok    skills  Installed in .claude/skills/ and .agents/skills/, the same files sheriff 0.1.0 ships.
skip  lean    Not needed: the package has no proofs/ directory. Only `deputy prove` uses Lean.

Ready: nothing to fix.
```

### 3. `scan`

```console
$ deputy scan lib/text_tools.dart
Scanned 1 file in text_tools: 2 declarations, 2 candidates.

lib/text_tools.dart
  normalizeSpaces (function, line 3), likely pure
    idempotence   exhaustive-ready  Its name suggests idempotence, and it returns the type it takes, so applying it twice should equal applying it once. `String` can be enumerated within bounds. Also provable.
  truncate (function, line 8), likely pure
    invariant     exhaustive-ready  Pure, and no other pattern fits: check what always holds of its result. `String` and `int` can be enumerated within bounds. Also provable.

Wrote .dart_tool/deputy/scan.json.
Next: write a sheriff property for each candidate, under test/.
```

`exhaustive-ready` and `provable` say what each candidate *could* reach. In
v0.1 a passing property gets the **tested** verdict: exhaustive mode and proofs
come later.

### 4. `generate`, or `brief` and an agent in its own session

With `agent: print`, `generate` writes the brief and stops:

```console
$ deputy generate lib/text_tools.dart
deputy: wrote the brief for lib/text_tools.dart: .dart_tool/deputy/briefs/text_tools.md
lib/text_tools.dart: wrote the brief .dart_tool/deputy/briefs/text_tools.md
Next: give each brief to your agent. It may write only under test/. Then run `deputy verify`.
```

An agent already in a session gets the same brief on stdout instead:

```console
$ deputy brief lib/text_tools.dart > brief.md
deputy: write the tests in test/sheriff/text_tools_test.dart, then run `deputy verify test/sheriff/text_tools_test.dart`.
```

The agent reads the brief and writes `test/sheriff/text_tools_test.dart`. Here
it is by hand:

```dart
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';
import 'package:text_tools/text_tools.dart';

void main() {
  group('normalizeSpaces', () {
    forAll1('normalizing twice is normalizing once', strings(), (s) {
      expect(normalizeSpaces(normalizeSpaces(s)), normalizeSpaces(s));
    }, labels: ['text']);
  });

  group('truncate', () {
    forAll2('the result is at most maxLength long', strings(),
        integers(min: 1, max: 20), (text, maxLength) {
      expect(truncate(text, maxLength).length, lessThanOrEqualTo(maxLength));
    }, labels: ['text', 'maxLength']);
  });
}
```

With `agent: claude` (or `custom`), `generate` runs the agent itself, under
[the guard](#the-guard), then runs `verify` on what it wrote.

### 5. `verify`

```console
$ deputy verify
deputy: running 1 test file.
deputy: locked 1 failed property in deputy.lock.
deputy: wrote the report: .dart_tool/deputy/report.md and .dart_tool/deputy/report.json.
passed normalizeSpaces normalizing twice is normalizing once (test/sheriff/text_tools_test.dart:7)
  held on 100 random cases (seed 8d6705a4). With 95% confidence, fewer than 3.0% of generated inputs break it.
FAILED truncate the result is at most maxLength long (test/sheriff/text_tools_test.dart:13)
  text = aa
  maxLength = 1
  Expected: a value less than or equal to <1>
    Actual: <2>
     Which: is not a value less than or equal to <1>
  Reproduce: sheriff1:AgAAAgAAAQAC
2 properties: 1 failed.
Each failed property is a bug in the code under test or a wrong property. Don't change a failed property to make it pass. Fix the code, then `deputy verify`.
$ echo $?
1
```

sheriff shrank the failure to the smallest case it found: `truncate('aa', 1)`
returns `a…`, two characters. The failed property is now locked in
`deputy.lock`, under the id `ae2c02fd`.

### 6. The report

`.dart_tool/deputy/report.md` (and `report.json`, for tools):

````markdown
# deputy verify report

Status: **failed**. Test files: test/sheriff/text_tools_test.dart.

## Failed properties

Each property below found a counterexample. Each one is a bug in the code under test or a wrong property: a person checks which. Fix the code, not the property: a failed property is locked.

### truncate the result is at most maxLength long

test/sheriff/text_tools_test.dart:13, seed 8d673a2c.
Locked as `ae2c02fd`.

```
text = aa
maxLength = 1
Expected: a value less than or equal to <1>
  Actual: <2>
   Which: is not a value less than or equal to <1>
```

Reproduce string: `sheriff1:AgAAAgAAAQAC`. The property is locked, so leave it as it is: replay the case in a copy of the property with `reproduce: 'sheriff1:AgAAAgAAAQAC'`, or run its file with `SHERIFF_SEED=8d673a2c`.

## Properties

### test/sheriff/text_tools_test.dart

- normalizeSpaces normalizing twice is normalizing once (line 7, forAll): tested. held on 100 random cases (seed 8d6705a4). With 95% confidence, fewer than 3.0% of generated inputs break it.
- truncate the result is at most maxLength long (line 13, forAll): failed

## Property lock

- `ae2c02fd` truncate the result is at most maxLength long: locked in this run.

## Guard

No agent ran under the guard.

## Rounds and cost

Compile-fix rounds: 0 of 3.
Cost: not reported.
````

A person decides whether each failure is a bug in the code or a wrong
property. Here the doc comment says "at most `maxLength` characters", so the
code is wrong.

### 7. Changing a locked property, and `approve`

Say you also want the property to check that the result starts like the text.
Even a stronger property is a change to a locked one, and `verify` stops:

```console
$ deputy verify
deputy: running 1 test file.
deputy: wrote the report: .dart_tool/deputy/report.md and .dart_tool/deputy/report.json.
error[property.changed_after_failure]: A property locked in deputy.lock after failing has changed since: "truncate the result is at most maxLength long" in test/sheriff/text_tools_test.dart (id ae2c02fd) changed. A failed property is the spec: fix the code under test, not the property.
hint: To drop the change, put the property back as deputy.lock stores it (each entry's `source`, under `properties.<id>`) in test/sheriff/text_tools_test.dart, then run deputy again. If the change is intended, a person must review it and run `deputy approve ae2c02fd` in their own terminal.
$ echo $?
3
```

Only a person at an interactive terminal can approve it:

```console
$ deputy approve ae2c02fd
truncate the result is at most maxLength long (test/sheriff/text_tools_test.dart, id ae2c02fd) failed (reproduce: sheriff1:AgAAAgAAAQAC), and was locked. Since then it changed:
--- as locked
+++ now
 import 'package:sheriff/sheriff.dart';
 import 'package:test/test.dart';
 import 'package:text_tools/text_tools.dart';
 
 forAll2('the result is at most maxLength long', strings(),
         integers(min: 1, max: 20), (text, maxLength) {
-      expect(truncate(text, maxLength).length, lessThanOrEqualTo(maxLength));
+      final result = truncate(text, maxLength);
+      expect(result.length, lessThanOrEqualTo(maxLength));
+      expect(text.startsWith(result.replaceAll('…', '')), isTrue);
     }, labels: ['text', 'maxLength'])
A failed property is the spec. Approve only a change that makes it state the intended behaviour, never one that hides the bug.
Approve this change to the property? [y/N] y
Approved. "truncate the result is at most maxLength long" is locked as it is now, until it passes with the seed of its failure (8d673a2c). Run `deputy verify`, then commit deputy.lock with the change.
```

The property stays locked: approving says the change is right, not that the
bug is fixed. `deputy verify` still fails with the same counterexample (exit 1).

### 8. Fix the code, and verify again

Change `truncate` to keep the `…` inside the limit, with
`text.substring(0, maxLength - 1)`:

```console
$ deputy verify
deputy: running 1 test file.
deputy: "truncate the result is at most maxLength long" passed. Running it again with seed 8d673a2c, the seed of its locked failure.
deputy: removed 1 fixed property from deputy.lock.
deputy: wrote the report: .dart_tool/deputy/report.md and .dart_tool/deputy/report.json.
passed normalizeSpaces normalizing twice is normalizing once (test/sheriff/text_tools_test.dart:7)
  held on 100 random cases (seed 905c2c81). With 95% confidence, fewer than 3.0% of generated inputs break it.
passed truncate the result is at most maxLength long (test/sheriff/text_tools_test.dart:13)
  held on 100 random cases (seed 905c5eb1). With 95% confidence, fewer than 3.0% of generated inputs break it.
2 properties: all passed.
$ echo $?
0
```

The last entry gone, `deputy.lock` is deleted. Each verdict covers only its
property, on the cases sheriff generated.

### 9. What the guard does

Last, an agent that changes `lib/`. This one is a `custom` agent, a script that
appends a line to `lib/text_tools.dart`:

```console
$ deputy generate lib/text_tools.dart
deputy: wrote the brief for lib/text_tools.dart: .dart_tool/deputy/briefs/text_tools.md
deputy: running the custom agent on lib/text_tools.dart. This can take several minutes.
deputy: guard: lib/text_tools.dart was modified (outside test/); undone
error[guard.outside_test]: The agent made 1 change it may not make: lib/text_tools.dart (modified). During generation, an agent may change only test/. deputy undid the change.
hint: Run `deputy generate lib/text_tools.dart` again. To change files outside test/, make the change yourself and commit it first.
$ echo $?
3
```

`lib/text_tools.dart` is back as it was committed.

## Commands

| Command | Status | What it does |
|---|---|---|
| `deputy init [--agent claude\|print\|custom] [--ref <ref>] [--skills]` | works | Writes `deputy.yaml`, adds sheriff as a git dev-dependency, and with `--skills` installs sheriff's agent skills |
| `deputy doctor` | works | Checks the SDKs, sheriff, git, the agent CLI and the skills, and changes nothing |
| `deputy scan <file\|dir>...` | works | Suggests property patterns, and the strongest verdict each could reach, for each declaration |
| `deputy brief <file>` | works | Prints the brief, for an agent already in a session |
| `deputy generate <file>... [--agent <name>] [--rounds <n>]` | works | Briefs an agent to write properties, undoes anything it changes outside `test/`, then checks the tests it wrote with `verify` |
| `deputy verify [<test file>...] [--agent <name>] [--rounds <n>]` | works; triage is deferred past v0.1 | Formats, analyzes and runs the property tests, checks the property lock, and writes the report |
| `deputy approve <id>` | works, in an interactive terminal only | A person approves a change to a locked property |
| `deputy prove <test file>...` | not available in v0.1 (stretch) | Proves the laws in a test file with Lean |

Every command takes `--json`, before or after the command name.
`deputy <command> --help` (or `deputy help <command>`) shows each command's
options and an example. Run every command from the package root.

### `deputy init`

```sh
deputy init                          # deputy.yaml with agent: claude, sheriff at ref v0.1.0
deputy init --agent print --skills   # the print agent, and sheriff's skills
deputy init --agent print --ref main --json
```

- It runs `dart pub add 'dev:sheriff:{"git":{"url":"https://github.com/a-ghazaly3/sheriff.git","path":"sheriff","ref":"v0.1.0"}}'`.
  A Flutter package, one whose pubspec depends on the `flutter` SDK, gets
  `flutter pub add` instead.
- `--ref` defaults to the ref this deputy was installed from: `v0.1.0` for
  the v0.1.0 release, and `main` for a deputy installed from `main`.
- `--skills` also installs sheriff's two agent skills,
  `sheriff-write-properties` and `sheriff-use-deputy`, into `.claude/skills/`
  and `.agents/skills/`, through `skills get`. On Dart 3.11 (Flutter 3.41),
  which has no `dart run skills@`, that needs the skills CLI activated once:
  `dart pub global activate skills`. Without it, init fails with
  `tool.not_found`. `skills get` needs the network.
- deputy checks the installed files, not `skills get`'s exit code (it exits 0
  even when it installs nothing), and fails with `skills.not_installed` when
  they don't match the sheriff the package resolved. It runs `skills get`
  only for an agent whose skills are missing or differ, so a second
  `init --skills` runs nothing. Reinstalling overwrites local edits to an
  installed skill; deputy logs which skills differ first.
- `skills get` also writes `.config/dart_skills/` in the package. If you commit
  the skills directories, commit that too.
- Running init again changes nothing that's already set up, and says so. It
  never changes an existing `deputy.yaml` or an existing sheriff dependency.
  When `--agent` or `--ref` asks for something else, it fails with
  `init.agent_differs` or `init.sheriff_differs` and gives the command that
  makes the change.
- It checks everything before changing anything, and it adds sheriff before
  writing `deputy.yaml`, so a failure leaves the package as it was. The
  `--skills` step runs last: if it fails, sheriff and `deputy.yaml` are already
  in place, and running `deputy init --skills` again after the fix finishes
  the job.
- With `--json`, stdout gets a `deputy.init/1` document: what happened to
  `deputy.yaml`, to the sheriff dependency, and to the skills of each agent.

### `deputy doctor`

```sh
deputy doctor
deputy doctor --json
```

Reports everything that would block a run, in one place. It runs every check,
so one run shows every problem, and it changes nothing. Each check reports
`ok`, `warn` or `fail` with a hint, or `skip` when it doesn't apply. A `fail`
blocks a run, and doctor then exits with 4; a `warn` doesn't.

| Check | What it checks |
|---|---|
| `dart` | `dart --version` runs. Fails otherwise. |
| `flutter` | `flutter --version --machine` runs, for a Flutter package only. Fails otherwise. |
| `config` | `deputy.yaml` is valid. Fails with its `config.*` error when it isn't, and warns when there's none (the defaults apply). |
| `sheriff` | sheriff resolves in the package, at the version deputy was built with. Fails when the pubspec doesn't depend on sheriff, and when there's no `pubspec.lock` and the configured agent runs. Warns when sheriff isn't resolved yet (run `dart pub get`), or resolves at another version than this deputy's, whose briefs then show another API sheet. |
| `git` | A git work tree with nothing uncommitted outside `test/`, which an agent run needs. Fails when the configured agent runs, and warns for `print`. |
| `agent` | The configured agent's CLI: `claude --version` runs for `claude`; the first word of `command` is on `PATH` for `custom` (found, never run); `print` needs nothing. Skipped when `deputy.yaml` is invalid. |
| `skills` | Every file of each skill the resolved sheriff ships is installed in `.claude/skills/` or `.agents/skills/` with the same bytes. Extra files are ignored. Only warns; the fix is `deputy init --skills`. |
| `lean` | `lake --version` runs, only when the package has `proofs/`. Only warns, since only `prove` needs it. |

Each `--version` call has a 2-minute limit. A check that hits a problem a
command would report names that error's code, e.g. `git.uncommitted_changes`
or `agent.not_found`. With `--json`, stdout gets a `deputy.doctor/1` document:
the package, the agent, each check (`id`, `status`, `message`, `hint`,
`code`), a `summary` of the counts, and `blocked`.

### `deputy scan`

Static analysis with `package:analyzer`, no AI:

```sh
deputy scan lib/text_tools.dart
deputy scan lib/ --json
```

- It lists the public top-level functions, classes and enums, and their public
  methods, getters and operators. Directories are scanned recursively, skipping
  hidden directories, `build/`, nested packages and generated files (`.g.dart`,
  `.freezed.dart`, `.mocks.dart`).
- Each function, method, getter and operator gets a **purity**: `likely`, or
  `unlikely` with the evidence and its line, e.g. "calls `print` (line 12)".
  The signs of an effect are assigning or changing a field or top-level
  variable in place, changing a parameter in place, reading a non-final
  top-level or static variable, `dart:io` (and `dart:html`, `dart:ffi`,
  `dart:isolate`), `print`, `DateTime.now`, `Random`, `Stopwatch`, anything
  from `dart:async` (`Future`, `Stream`, `Timer`), `await`, and `async` bodies.
  Calling an impure function in a scanned file makes the caller impure too.
- It proposes **candidates**, each a property pattern for one or two
  declarations:

  | Pattern | When |
  |---|---|
  | `round-trip` | name pairs `encode`/`decode`, `toJson`/`fromJson`, `serialize`/`deserialize`, `format`/`parse`, `compress`/`decompress`, `encrypt`/`decrypt`, also inside longer names (`cartToJson`/`cartFromJson`). The partner may be a named constructor. |
  | `idempotence` | a name containing `normalize`, `sanitize`, `canonical`, `trim`, `dedupe` or `sort`, that returns the type it takes (or, for a method, its own class, or `void`) |
  | `ordering` | implements `Comparable`, declares `compareTo`, or is a comparator `(T, T) → int` named `compare…` |
  | `equality` | overrides `==` (also flagged when `hashCode` isn't overridden with it) |
  | `commutativity` | `(T, T) → T` with a name containing the word `add`, `merge`, `union`, `combine`, `max` or `min` |
  | `model-based` | a class with mutable fields (including a `final` collection its methods change) and at least two public methods that change them: test it with a behaviour |
  | `invariant` | every other likely-pure function, method or getter |

- Each candidate gets a **reach**, the strongest verdict it could reach,
  checked in this order:
  - `exhaustive-ready`: every input is `bool`, an enum, `int`, `String`, a
    `List` or `Set` of those, `T?` of those, or a record, `final`-field class
    or sealed class built from them. An unbounded type parameter counts, since
    a test picks the type.
  - `provable`: pure, synchronous, and every type is in the subset the proof
    translator supports (no `double`, `num`, `dynamic`, `Object`, function
    types or SDK classes beyond `BigInt`, `List`, `Set` and `Map`).
  - `tested-only`: everything else.

  `provable` is also reported on its own, since an exhaustive-ready candidate
  can be provable too. A `why` names the evidence for the pattern and the
  reach, e.g. "Neither enumerable nor provable: `double` in `price`." The
  reach is what a candidate could earn later: v0.1 gives a passing property
  the tested verdict.
- It writes the result to `.dart_tool/deputy/scan.json` and prints a summary.
  With `--json`, stdout gets the same `deputy.scan/1` document.
- A file with analysis errors, such as an import that doesn't resolve before
  `dart pub get`, still gets scanned, with a warning on stderr and its
  `analysisErrors` count in the JSON. A file that doesn't parse fails the scan
  with `target.syntax_error`.
- scan finds the Dart SDK next to deputy's executable, then in `DART_SDK`, then
  in the package's `.fvm/flutter_sdk`, then through `dart` or `flutter` on
  `PATH`. Without one it fails with `tool.not_found`.

### `deputy brief`

```sh
deputy brief lib/text_tools.dart > brief.md
deputy brief lib/text_tools.dart --json
```

Prints the brief for one Dart file on stdout, for an agent already in a
session. It is the brief `generate` writes, built the same way, and it changes
nothing. The next step, `deputy verify <test file>`, goes to stderr.

- The brief has eight sections: the task, the rules, the target's source, its
  scan result, the sheriff API sheet, the pattern catalogue, the conventions
  (which test file to write, one `group` per declaration, labels on every
  draw), and what to do when done.
- It takes exactly one file. None, two, or a directory is `usage.invalid`, and
  the `target.*` errors of `scan` apply.
- With `--json`, stdout gets a `deputy.brief/1` document: the package,
  `target`, `testFile`, `brief` and `next`.

### `deputy generate`

Briefs an agent to write sheriff properties for each target, one agent run per
file:

```sh
deputy generate lib/text_tools.dart                # the agent from deputy.yaml
deputy generate lib/text_tools.dart --agent print  # write the brief and stop
deputy generate lib/ --agent custom --json
```

- It writes the brief to `.dart_tool/deputy/briefs/<target>.md`, then runs the
  agent (see [Agents](#agents)) under [the guard](#the-guard).
- **Before it runs an agent,** the package must be in a git work tree with no
  uncommitted changes outside `test/` (`deputy.lock` may differ), so the
  guard can restore any file, and have a committed `pubspec.lock`. Otherwise
  it fails with `git.no_work_tree`, `git.uncommitted_changes` or
  `package.no_lockfile`. Files git's index marks skip-worktree or
  assume-unchanged, `test/` included, fail with `git.index_flags`, since git
  hides their changes. `--agent print` runs nothing, so it needs neither.
- **Then it checks** the test files the agent wrote, like `deputy verify
  <files> --agent <name>` (below): compile errors go back to the same agent
  for at most `rounds` rounds, and the exit code is verify's. `--agent print`
  runs no agent, so verify doesn't run.
- With `--json`, stdout gets a `deputy.generate/1` document: each target's
  brief, the agent run (command, exit code, cost, the end of its closing
  message), the files it changed under `test/` and the ignored files it left,
  what verify found (`verify`), plus the next command.

The API sheet and the pattern catalogue in the brief are the
`sheriff-write-properties` skill's `references/api.md` and
`references/patterns.md`, embedded in deputy by `tool/embed_assets.dart`.
After changing either file, run `dart run tool/embed_assets.dart` in
`deputy/`; a test fails until you do.

### `deputy verify`

Formats, analyzes and runs the property tests, and reports each property's
result:

```sh
deputy verify                                              # every test under `tests` in deputy.yaml
deputy verify test/sheriff/text_tools_test.dart --json
deputy verify test/sheriff/ --agent claude --rounds 2      # send compile errors to an agent
```

- Each argument is a test file or a directory, which stands for the
  `_test.dart` files under it. Without arguments, verify runs the
  `_test.dart` files under `tests` from `deputy.yaml` (`test/sheriff`), and
  fails with `verify.no_tests` when there are none.
- **The steps:** `dart format` on the test files; `dart analyze
  --format=machine` on them; then a clean `pub get` (below); then `dart test
  --reporter json` with `SHERIFF_REPORT=json`, so each property prints one
  `SHERIFF/1` record. A Flutter package gets `flutter analyze` and `flutter
  test --dart-define=SHERIFF_REPORT=json` instead.
- **Exit codes:** 0 when every test passed, 1 when a test failed, 2 when
  the tests don't compile or load, and 3 when a locked property changed
  since it failed (or an agent broke the guard in a compile-fix round). A
  test file that fails to load (a compile error, or a `main` that throws)
  makes `dart test` exit with 1 like a failed test; deputy tells them apart
  from the test events, and reports it as a load error, never as a failure.
  3 wins over 2, and 2 over 1: when one file fails to load and a test in
  another fails, verify exits with 2 and still lists the failure; when a
  locked property changed as well, it exits with 3, and the report still
  lists both.
- **Each test** is listed with its file and line (where the property is
  declared, not inside sheriff), its status, and for a property its verdict
  and wording, or its counterexample (labels and values, or a stateful
  property's steps) and reproduce string. A plain `test` is listed too, with
  its error when it fails.
- **Without `--agent`**, verify calls no agent and needs no git. Errors and
  failures come back to you, or to the agent that ran deputy.
- **With `--agent`**, analysis errors and load errors go to the agent in a
  brief, `.dart_tool/deputy/briefs/verify-round-<n>.md`, and verify tries
  again, for at most `rounds` rounds (`--rounds`, or `rounds` in
  `deputy.yaml`). It then exits with 2 if they remain. Each round runs under
  the guard, which lets the agent change only `test/`, and needs a clean work
  tree like `generate`. The test files must be under `test/`. A property that
  failed in one round's test run is locked for the next rounds. An agent that
  deletes a test file stops the run (`guard.test_deleted`). `--agent print`
  writes the first brief and stops; check the fix with a plain `deputy
  verify`.
- **A clean run.** Before running the tests, verify deletes `.dart_tool/pub/`
  and `.dart_tool/test/`, and in a pub workspace member also the workspace
  root's `.dart_tool/pub/bin/`, so nothing an agent left there runs. Then it
  runs `pub get`.
- **The lock file.** When an agent runs (`generate`, or `verify --agent`
  with any agent but `print`), it's `pub get --enforce-lockfile`, so the
  tests resolve from `pubspec.lock` and not from anything the agent changed.
  Such a run needs a committed `pubspec.lock` (in a workspace, the root's)
  before the agent starts, or it stops with `package.no_lockfile`: run
  `dart pub get` and commit the lock file. A lock file that doesn't match
  `pubspec.yaml` fails with `tool.failed`. Without an agent, verify runs a
  plain `pub get` and needs no lock file. With `--agent`, verify also checks
  again that nothing outside `test/` is uncommitted.
- **Timeouts.** Each tool gets a time limit (format 2 minutes, analyze and
  `pub get` 5, the tests 30) and is stopped when it runs past it
  (`tool.timed_out`). For the tests, the message names the tests still
  running.
- **The property lock.** A property that finds a counterexample is locked in
  `deputy.lock`; see [The property lock](#the-property-lock).
- **The report.** Every run writes `.dart_tool/deputy/report.md` and
  `report.json` (`deputy.report/1`, with a JSON Schema), also when a guard
  or lock violation ends it: each property per test file with its line,
  pattern, verdict and wording; each failed property with its
  counterexample (or steps and step failure), seed, lock id and reproduce
  string, for a person to check as a bug in the code or a wrong property;
  other failures; the lock; guard violations; rounds and cost.
- With `--json`, stdout gets a `deputy.verify/1` document: the files, the
  status, each test, the totals, the analysis or load errors, the agent's
  rounds (brief, run, cost and what the guard allowed), the lock (`locked`,
  `added`, `cleared`), and the command to run next.
- **Not in v0.1:** triage, where an agent classifies each failed property
  as a bug or a wrong property, is deferred.

### `deputy approve`

```sh
deputy approve ae2c02fd    # the id from a property.changed_after_failure error
```

Shows how a locked property changed since it failed, and asks `Approve this
change to the property? [y/N]`. It runs only with stdin and stdout on an
interactive terminal, without `NO_COLOR`, and never with `--json`
(`needs.terminal`), so an agent's shell can't approve its own change. On yes,
the property is locked again as it is now, keeping the seed and reproduce
string of its failure: `verify` removes the entry once the property passes,
also with that seed. A removed or renamed property loses its entry. On no,
nothing changes. Commit `deputy.lock` with the change.

### `deputy prove`

Not available in v0.1: it fails with `command.not_implemented`. It is planned
to prove the laws in a test file with Lean, and to check the Lean model against
the Dart code.

## Agents

The agent is `agent` in `deputy.yaml`, or `--agent` on `generate` and `verify`.

- **`claude`** sends the brief on stdin to `claude -p --output-format json
  --permission-mode acceptEdits --allowedTools Read Edit Write Glob Grep
  "Bash(dart analyze:*)" "Bash(dart test:*)"
  "Bash(SHERIFF_REPORT=json dart test:*)" "Bash(dart format:*)"
  "Bash(deputy scan:*)" --no-session-persistence --max-budget-usd
  <max_budget_usd>`, plus `--model <model>` when `deputy.yaml` sets one. In a
  Flutter package the agent may run `flutter analyze` and `flutter test`
  instead of the `dart` ones. The result reports what the run cost. Install
  Claude Code with `npm install -g @anthropic-ai/claude-code` and sign in once.
- **`print`** writes the brief, prints its path, and stops. Give it to any
  agent, then run `deputy verify`. It runs nothing, so it needs no git.
- **`custom`** runs `command` from `deputy.yaml`, with `{brief}` and
  `{project}` replaced by the brief's path and the package root. deputy
  splits `command` into words like a shell would (quotes work) but runs it
  **without a shell**, so a path is always one argument and never shell
  syntax. For pipes and redirects, run a shell yourself and pass the paths
  as arguments: `command: sh -c 'my-agent --prompt-file "$1" | tee
  agent.log' sh {brief}`. A placeholder inside a script word is refused
  (`config.invalid_value`).

**Ctrl-C** (or SIGTERM) while an agent runs: deputy passes it on to the agent,
undoes what it changed outside `test/`, and only then exits. A second Ctrl-C
kills the agent.

## The guard

Whenever deputy runs an agent (`generate`, `verify --agent`), the agent may
change only `test/`. deputy undoes everything else and exits with 3.

- **Before each run,** deputy records where `HEAD` points, every ref
  (branches, tags, the stash, `refs/replace/`), git's index, git's hooks,
  config and `info/` files, and the SHA-256 (and executable bit) of every file
  in the package, except `.git/` and `.dart_tool/` (at any depth) and the
  package's `build/`.
- **After the run,** any change outside `test/` is undone: git's files and
  `HEAD` go back first, then `.gitignore` files, then new files are moved to
  `.dart_tool/deputy/undone/<run>/` (never deleted, in case one is your own
  work the agent moved), and changed or deleted files come back. A change the
  agent staged or committed is taken out of the index too, and a ref it
  created or moved is deleted or moved back. deputy then checks again and
  reports each change: `guard.outside_test`, `guard.protected_file` when
  `deputy.lock` or a test file with a locked property changed,
  `guard.git_changed` when only git's state did, and `guard.not_undone` when
  something is still different, with the commands that finish the job. A link
  under `test/` that points outside it counts as a change outside it.
- **`.dart_tool/`:** a changed `package_config.json` or `package_graph.json`
  comes back, and anything new or changed in `.dart_tool/pub/` and
  `.dart_tool/test/` (caches such as the compiled test runner) is deleted,
  so the tests run the package's own code.
- **Files git ignores** are watched like any other in `lib/`, `bin/` and
  `hook/`, and in the root files `pubspec.yaml`, `pubspec.lock`,
  `pubspec_overrides.yaml`, `analysis_options.yaml`, `dart_test.yaml` and
  `build.yaml`. Elsewhere, a new or changed ignored file, like
  `.flutter-plugins-dependencies` after `flutter test`, is tool output and may
  stay. deputy lists each one on stderr and in the JSON output (`ignored`).
- **What it doesn't cover:** sibling packages in a workspace, path
  dependencies, and anything else outside the package root. An agent can
  still change those; review them with `git status`.
- **It is not a sandbox.** It compares files before and after the run. An
  agent can run any code, so a process it leaves running can change files
  after the check, and it can change things outside the package (the global
  git config, the pub cache). To rule that out, run the agent in a container
  or VM that sees only the package.

## The property lock

Properties are the spec. A property that fails is a result, and nobody makes it
pass by weakening it.

- **Locking.** A property that finds a counterexample is locked in
  `deputy.lock` at the package root, which you commit. Each entry has an id
  (8 hex digits), the test file and the property's full name, a fingerprint,
  its source, and the seed, reproduce string and case count of the failure.
  The fingerprint is the SHA-256 of the tokens (formatting and comments don't
  count) of the property's call, the file's imports and library annotations,
  and what the call uses in the same file: top-level declarations, such as a
  stateful property's behaviour, and locals declared before it in `main` or a
  `group`.
- **A changed property.** On a later run, a locked property that changed, or
  was removed or renamed, fails with `property.changed_after_failure` (exit
  3). Either put it back as the entry's `source` stores it, or have a person
  review the change and run `deputy approve <id>`.
- **A fixed bug.** A locked property that passes unchanged runs once more,
  alone, with `SHERIFF_SEED` set to the seed of its failure and
  `SHERIFF_RUNS` set high enough to reach the failing case, whatever the
  environment sets. Only when it passes again is its entry removed. If it
  fails, the first pass was luck, and it counts as failed. The last entry
  removed deletes `deputy.lock`.
- A locked property whose file ran but that was skipped, or didn't run, counts
  as failed (exit 1).
- Agents may never change `deputy.lock` or a test file with a locked property
  while deputy runs them: the guard undoes it (`guard.protected_file`).
- **What the lock doesn't catch.** It is a tripwire that makes changes
  visible in review, not a security boundary:
  - generators, helpers and behaviours declared in **other files** aren't in
    the fingerprint, so changing one can let an entry clear;
  - settings from `dart_test.yaml` aren't in the fingerprint;
  - an edit to `deputy.lock` outside an agent run shows only in the diff (the
    guard protects it during agent runs);
  - `approve`'s terminal check is a speed bump: a script can fake a terminal.

## `deputy.yaml`

Every key is optional. `deputy init` writes the defaults:

```yaml
# deputy settings. Every key is optional; these are the defaults.
agent: claude          # claude | print | custom
command: null          # custom only, e.g. "my-agent --prompt-file {brief}"
rounds: 3              # times compile errors go back to the agent
tests: test/sheriff    # where generated tests go, under test/
claude:
  model: null          # null means Claude Code's default model
  max_budget_usd: 5    # passed to claude --max-budget-usd
```

An unknown key, a wrong type or a value that isn't allowed fails with a coded
error (`config.*`) that names the key, its line, and the fix. `tests` must be
under `test/`.

## Output

Without `--json`, results go to stdout, and logs and errors go to stderr. An
error prints as two lines:

```
error[config.unknown_key]: deputy.yaml line 2: unknown key `round`.
hint: Did you mean `rounds`? Write `rounds: 3`.
```

With `--json`, before or after the command name, stdout gets exactly one JSON
document, whatever happens, and logs still go to stderr. Each document starts
with its schema id:

| Schema id | When | JSON Schema |
|---|---|---|
| `deputy.<command>/1` | the command ran to the end | `doc/schema/<command>-1.schema.json`, for `init`, `doctor`, `scan`, `brief`, `generate` and `verify` |
| `deputy.error/1` | the command failed | [`doc/schema/error-1.schema.json`](doc/schema/error-1.schema.json) |
| `deputy.help/1` | `--help` was given | [`doc/schema/help-1.schema.json`](doc/schema/help-1.schema.json) |

The report's `report.json` follows
[`doc/schema/report-1.schema.json`](doc/schema/report-1.schema.json).

```console
$ deputy approve ae2c02fd --json
{"schema":"deputy.error/1","command":"approve","error":{"code":"needs.terminal","message":"`deputy approve` needs a person at an interactive terminal, and --json was given.","hint":"Ask a person to review the change and run `deputy approve <id>` in their own terminal."}}
```

`command` is null when the command line named no known command.
`test/recorded/` holds a recorded output for each schema.

**Terminals.** deputy never prompts, prints colour or animates progress when
stdout isn't a terminal, when `NO_COLOR` is set, or with `--json`. A step that
would need to ask a person (only `approve` does) fails with `needs.terminal`
instead.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | everything ran and passed |
| 1 | a test failed: a property found a counterexample (or failed its health check), or a plain test failed |
| 2 | the tests don't compile or load: with `--agent`, the agent didn't fix them within `rounds` |
| 3 | a guard or property-lock violation |
| 4 | a blocking problem in the setup: no package, a missing SDK, a tool deputy ran failed or timed out, or a `doctor` check failed |
| 64 | a usage error: fix the command line or `deputy.yaml`, or run the command the way it can run (it isn't built yet, or it needs a terminal) |
| 70 | a bug in deputy |

When several apply, `verify` exits with the highest of 3, 2 and 1.

## Error codes

Codes are stable: agents match on them, and they are never renamed. Each error
also carries a hint with the fix for that case; the Fix column says what it
usually comes down to.

### Command line and terminal

| Code | Exit | When | Fix |
|---|---|---|---|
| `usage.invalid` | 64 | The command line was rejected: an unknown command or option, a value that isn't allowed, or arguments to a command that takes none (or the wrong number). | Run `deputy <command> --help` and fix the command line. |
| `command.not_implemented` | 64 | The command, or one of its flags, isn't built yet: `prove` in v0.1. | Use a newer deputy, or leave the command out. |
| `needs.terminal` | 64 | A step needs to ask a person, and stdin or stdout isn't an interactive terminal, or `NO_COLOR` or `--json` was given. Only `approve` asks. | A person runs the command in their own terminal, without `--json`. |

### `deputy.yaml`

| Code | Exit | When | Fix |
|---|---|---|---|
| `config.invalid_yaml` | 64 | `deputy.yaml` isn't valid YAML. | Fix the YAML at the line the message gives. |
| `config.unknown_key` | 64 | `deputy.yaml` has a key deputy doesn't know. | Use the closest key, which the hint suggests. |
| `config.wrong_type` | 64 | A `deputy.yaml` value has the wrong type, e.g. `rounds: "3"`. | Write the value the hint shows, e.g. `rounds: 3`. |
| `config.invalid_value` | 64 | A `deputy.yaml` value isn't allowed, e.g. `agent: gpt`, `tests` outside `test/`, or a `command` that needs a shell. | Write one of the allowed values; for a shell, use `sh -c '…' sh {brief}`. |

### `init`

| Code | Exit | When | Fix |
|---|---|---|---|
| `init.agent_differs` | 64 | `init --agent` asks for a different agent than `deputy.yaml` sets. | Edit `agent` in `deputy.yaml`, or run `deputy init` without `--agent`. |
| `init.sheriff_differs` | 64 | `init --ref` asks for a different sheriff than the package depends on. | Run the `dart pub add` command in the hint to switch, or `deputy init` without `--ref` to keep it. |
| `skills.not_installed` | 4 | `init --skills` ran `skills get`, which exited 0, but the skills aren't in `.claude/skills/` or `.agents/skills/` afterwards, or don't match the resolved sheriff's. The message shows what it printed. | Run `dart pub get` so sheriff resolves, then `deputy init --skills` again. |

### Package, targets and tools

| Code | Exit | When | Fix |
|---|---|---|---|
| `package.not_found` | 4 | There's no `pubspec.yaml` in the working directory. | `cd` to the package root. |
| `package.invalid_pubspec` | 4 | `pubspec.yaml` can't be read as a package's pubspec. | Fix `pubspec.yaml`; `dart pub get` shows what's wrong. |
| `package.no_lockfile` | 4 | An agent would run, and the package (or its workspace root) has no `pubspec.lock`. | Run `dart pub get` and commit `pubspec.lock`. |
| `target.not_found` | 64 | A path given to `scan`, `brief`, `generate` or `verify` doesn't exist. | Check the path, relative to the package root. |
| `target.not_dart` | 64 | A file given to `scan`, `brief`, `generate` or `verify` isn't a `.dart` file. | Give a `.dart` file, or a directory. |
| `target.no_dart_files` | 64 | A directory given to `scan` or `generate` holds no Dart files to scan. | Give a directory with Dart files, e.g. `lib/`. |
| `target.outside_package` | 64 | A path is outside the package deputy runs in, or in a package nested in it. | Run deputy from that package: the hint gives the `cd`. |
| `target.syntax_error` | 4 | A Dart file given to `scan` doesn't parse. The message gives the first error's line and column. | Fix the syntax error. |
| `tool.not_found` | 4 | A tool deputy runs, `dart`, `flutter` or `git`, isn't on `PATH`; `scan` found no Dart SDK; or `init --skills` on Dart 3.11 found no activated skills CLI. | Install the tool and put it on `PATH`, set `DART_SDK`, or run `dart pub global activate skills`. |
| `tool.failed` | 4 | A tool deputy ran failed, e.g. `pub get --enforce-lockfile` when `pubspec.lock` doesn't match `pubspec.yaml`. The message shows what it printed. | Run the command from the message yourself, and fix what it reports. |
| `tool.timed_out` | 4 | A tool deputy ran didn't finish in time, and deputy stopped it. For `dart test`, the message names the tests still running. | Find the test that hangs or runs long, and fix it. |
| `verify.no_tests` | 64 | `verify` found no tests: no `_test.dart` files under `tests` from `deputy.yaml` or in a directory given, or test files that declare no tests. | Write properties there, or `deputy generate lib/<file>.dart`. |

### Git

| Code | Exit | When | Fix |
|---|---|---|---|
| `git.no_work_tree` | 4 | `generate` or `verify --agent` would run an agent, and the package isn't in a git work tree. | `git init && git add -A && git commit -m "Before deputy"`, or use `--agent print`. |
| `git.uncommitted_changes` | 4 | `generate` or `verify --agent` would run an agent (or run the tests after one), and the package has uncommitted changes outside `test/` (a staged rename counts its source), or no commit yet. The message lists them. | Review them with `git status` and `git diff`; commit your own, and drop what an earlier agent run left with `git restore --staged --worktree --source=HEAD -- <path>`. |
| `git.index_flags` | 4 | `generate` or `verify --agent` would run an agent, and git's index marks files in the package (`test/` included) skip-worktree or assume-unchanged. | Clear the flags with the `git update-index` command in the hint. |

### Agents

| Code | Exit | When | Fix |
|---|---|---|---|
| `agent.command_missing` | 64 | The `custom` agent is chosen, and `deputy.yaml` sets no `command`. | Set `command`, e.g. `command: my-agent --prompt-file {brief}`, or choose another agent. |
| `agent.not_found` | 4 | The agent's command, e.g. `claude`, isn't on `PATH`. | Install it and put it on `PATH`, or use `--agent print`. |
| `agent.failed` | 4 | The agent reported an error or exited with one. The message shows what it said. | Fix what the agent reports, then run the command again. |

### Guard

| Code | Exit | When | Fix |
|---|---|---|---|
| `guard.outside_test` | 3 | While writing tests or fixing their compile errors, the agent changed files outside `test/`. deputy undid the changes, and the message lists them. | Run the command again. Make changes outside `test/` yourself, and commit them first. |
| `guard.outside_triage_file` | 3 | During triage, the agent changed a file other than `.dart_tool/deputy/triage.json`. deputy undid the changes. Not raised in v0.1: triage is deferred. | Run the command again. |
| `guard.protected_file` | 3 | The agent changed `deputy.lock`, or a test file with a locked property. deputy undid the changes. | Run the command again. Only a person changes a locked property, through `deputy approve`. |
| `guard.git_changed` | 3 | The agent moved `HEAD`, created, moved or deleted a ref (a branch, a tag, `refs/replace/`), or changed git's hooks, config or `info/` files, and nothing else. deputy put them back. | Run the command again. |
| `guard.test_deleted` | 3 | In a `verify` compile-fix round, the agent deleted a test file deputy was checking. | Bring it back with the `git checkout` in the hint. |
| `guard.not_undone` | 3 | The agent changed what it may not, and deputy could not undo all of it, or the guard itself failed. | Run the commands in the hint, then check `git status`. |
| `guard.link_planted` | 3 | A directory on the way to one of deputy's own files under `.dart_tool/deputy/` (a brief) is a link, which an earlier agent run may have planted. deputy won't write through it. | Remove the link with the `rm` in the hint. |

### Property lock

| Code | Exit | When | Fix |
|---|---|---|---|
| `property.changed_after_failure` | 3 | A property in `deputy.lock` changed, or was removed or renamed, since it failed. | Put the property back as the entry's `source` in `deputy.lock` stores it, or, if the change is intended, a person runs `deputy approve <id>` in their own terminal. |
| `lock.invalid` | 3 | `deputy.lock` isn't a property lock deputy can read: it was edited by hand. | `git checkout -- deputy.lock`. |
| `lock.duplicate_name` | 64 | A failed property has the same full name as another test in its file, so deputy can't lock it by name. | Give each property its own description. |
| `lock.unknown_id` | 64 | `deputy approve` was given an id that isn't in `deputy.lock`. | Use one of the ids the hint lists. |

### deputy itself

| Code | Exit | When | Fix |
|---|---|---|---|
| `internal.error` | 70 | A bug in deputy. | Report it, with the command and its output. |

## Development

```sh
dart test                    # from deputy/
DEPUTY_RECORD=1 dart test test/schema_test.dart   # rewrite test/recorded/ after an intended change
```
