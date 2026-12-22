# deputy

The command-line tool that hands property-test work on a Dart package to an AI
agent. The agent proposes tests, and deputy checks them with sheriff before
anything counts.

deputy is built for people and for agents: every command takes `--json`, every
error has a stable code and a hint, and nothing prompts without a terminal.

## Install

deputy is installed globally, never added to an app (D29):

```sh
dart pub global activate --source git https://github.com/a-ghazaly3/property-testing.git --git-path deputy
```

Add `--git-ref <tag>` to pin a version. Make sure `~/.pub-cache/bin` is on
`PATH`.

## Commands

| Command | Status | What it does |
|---|---|---|
| `deputy init [--agent claude\|print\|custom] [--ref <ref>] [--skills]` | works | Writes `deputy.yaml`, and adds sheriff as a git dev-dependency |
| `deputy doctor` | not implemented yet | Checks the SDKs, sheriff, git, the agent CLI and the skills |
| `deputy scan <file\|dir>...` | works | Suggests property patterns, and the strongest verdict each could reach, for each declaration |
| `deputy brief <file>` | not implemented yet | Prints the brief, for an agent already in a session |
| `deputy generate <file>... [--agent <name>] [--rounds <n>]` | works | Briefs an agent to write properties, undoes anything it changes outside `test/`, then verifies the tests it wrote |
| `deputy verify [<test file>...] [--agent <name>] [--rounds <n>]` | works; triage is deferred past v0.1 | Formats, analyzes and runs the property tests, checks the property lock, and writes the report |
| `deputy approve <id>` | works, in an interactive terminal only | A person approves a change to a locked property |
| `deputy prove <test file>...` | not yet available (stretch) | Proves the laws in a test file with Lean |

`deputy <command> --help` shows each command's options and an example.

### `deputy init`

Run it from the package root:

```sh
deputy init                 # deputy.yaml with agent: claude, sheriff at ref main
deputy init --agent print --ref main --json
```

- It runs `dart pub add 'dev:sheriff:{"git":{"url":"https://github.com/a-ghazaly3/property-testing.git","path":"sheriff","ref":"main"}}'`.
  A Flutter package, one whose pubspec depends on the `flutter` SDK, gets
  `flutter pub add` instead.
- `--ref` defaults to `main` until the v0.1.0 tag exists.
- `--skills` also installs sheriff's two agent skills into `.claude/skills/` and
  `.agents/skills/`, through `skills get`. On Dart 3.11 (Flutter 3.41) that
  needs the skills CLI activated once: `dart pub global activate skills`.
  deputy checks the installed files, not `skills get`'s exit code, and fails
  with `skills.not_installed` when they don't match the sheriff the package
  resolved. Reinstalling overwrites local edits to an installed skill; deputy
  logs which skills differ first.
- Running it again changes nothing that's already set up, and says so. It never
  changes an existing `deputy.yaml` or an existing sheriff dependency. When
  `--agent` or `--ref` asks for something else, it fails with
  `init.agent_differs` or `init.sheriff_differs` and gives the command that
  makes the change.
- It checks everything before changing anything, and it adds sheriff before
  writing `deputy.yaml`, so a failure leaves the package as it was. The
  `--skills` step runs last: if it fails, sheriff and `deputy.yaml` are already
  in place, and running `deputy init --skills` again after the fix finishes
  the job.

### `deputy scan`

Static analysis with `package:analyzer`, no AI. Run it from the package root:

```sh
deputy scan lib/cart.dart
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
  - `provable`: pure, synchronous, and every type is in design §8.5's subset
    (no `double`, `num`, `dynamic`, `Object`, function types or SDK classes
    beyond `BigInt`, `List`, `Set` and `Map`).
  - `tested-only`: everything else.

  `provable` is also reported on its own, since an exhaustive-ready candidate
  can be provable too. A `why` names the evidence for the pattern and the
  reach, e.g. "Neither enumerable nor provable: `double` in `price`."
- It writes the result to `.dart_tool/deputy/scan.json` and prints a summary.
  With `--json`, stdout gets the same `deputy.scan/1` document.
- A file with analysis errors, such as an import that doesn't resolve before
  `dart pub get`, still gets scanned, with a warning on stderr and its
  `analysisErrors` count in the JSON. A file that doesn't parse fails the scan
  with `target.syntax_error`.

### `deputy generate`

Briefs an agent to write sheriff properties for each target, one agent run per
file. Run it from the package root:

```sh
deputy generate lib/cart.dart                # the agent from deputy.yaml
deputy generate lib/cart.dart --agent print  # write the brief and stop
deputy generate lib/ --agent custom --json
```

- It writes the brief to `.dart_tool/deputy/briefs/<target>.md`: the task,
  the rules, the target's source, its scan result, the sheriff API sheet,
  the pattern catalogue, the conventions, and what to do when done. The API
  sheet and the catalogue are the `sheriff-write-properties` skill's
  `references/api.md` and `references/patterns.md`, embedded in deputy by
  `tool/embed_assets.dart`. After changing either file, run
  `dart run tool/embed_assets.dart` in `deputy/`; a test fails until you
  do.
- **Agents** (`agent` in `deputy.yaml`, or `--agent`):
  - `claude` sends the brief on stdin to `claude -p --output-format json
    --permission-mode acceptEdits --allowedTools Read Edit Write Glob Grep
    "Bash(dart analyze:*)" "Bash(dart test:*)"
    "Bash(SHERIFF_REPORT=json dart test:*)" "Bash(dart format:*)"
    "Bash(deputy scan:*)" --no-session-persistence --max-budget-usd
    <max_budget_usd>`, plus `--model <model>` when `deputy.yaml` sets one.
    In a Flutter package the agent may run `flutter analyze` and `flutter
    test` instead of the `dart` ones. The result
    reports what the run cost.
  - `print` writes the brief, prints its path, and stops. Give it to any
    agent, then run `deputy verify`.
  - `custom` runs `command` from `deputy.yaml`, with `{brief}` and
    `{project}` replaced by the brief's path and the package root. deputy
    splits `command` into words like a shell would (quotes work) but runs it
    **without a shell**, so a path is always one argument and never shell
    syntax. For pipes and redirects, run a shell yourself and pass the paths
    as arguments: `command: sh -c 'my-agent --prompt-file "$1" | tee
    agent.log' sh {brief}`.
- **The guard.** Before each run, deputy records where `HEAD` points, every
  ref (branches, tags, the stash, `refs/replace/`), git's index, git's hooks, config and `info/` files, and the SHA-256
  (and executable bit) of every file in the package, except `.git/` and
  `.dart_tool/` (at any depth) and the package's `build/`. After the run,
  any change outside `test/` is undone: git's files and `HEAD` go back
  first, then `.gitignore` files, then new files are moved to
  `.dart_tool/deputy/undone/<run>/` (never deleted, in case one is your own
  work the agent moved), and changed or deleted files come back. A change the agent
  staged or committed is taken out of the index too, and a ref it created or
  moved is deleted or moved back. deputy then checks
  again, reports each change, and exits with 3: `guard.outside_test`,
  `guard.protected_file` when `deputy.lock` changed, `guard.git_changed`
  when only git's state did, and `guard.not_undone` when something is still
  different, with the commands that finish the job. A link under `test/`
  that points outside it counts as a change outside it.
- **`.dart_tool/`:** a changed `package_config.json` or `package_graph.json`
  comes back, and anything new or changed in `.dart_tool/pub/` and
  `.dart_tool/test/` (caches such as the compiled test runner) is deleted,
  so the tests run the package's own code.
- **Files git ignores** are watched like any other in `lib/`, `bin/` and
  `hook/`, and in the root files `pubspec.yaml`, `pubspec.lock`,
  `pubspec_overrides.yaml`, `analysis_options.yaml`, `dart_test.yaml` and
  `build.yaml`. Elsewhere, a
  new or changed ignored file, like `.flutter-plugins-dependencies` after
  `flutter test`, is tool output and may stay. deputy lists each one on
  stderr and in the JSON output (`ignored`).
- **Ctrl-C** (or SIGTERM) while an agent runs: deputy passes it on to the
  agent, undoes what it changed outside `test/`, and only then exits. A
  second Ctrl-C kills the agent.
- **Before it runs an agent,** the package must be in a git work tree with no
  uncommitted changes outside `test/` (`deputy.lock` may differ), so the
  guard can restore any file. Otherwise it fails with `git.no_work_tree` or
  `git.uncommitted_changes`, and the hint says how to review the changes.
  Files git's index marks skip-worktree or assume-unchanged, `test/`
  included, fail with `git.index_flags`, since git hides their changes. `--agent
  print` runs nothing, so it doesn't need git.
- **What the guard doesn't cover:** sibling packages in a workspace, path
  dependencies, and anything else outside the package root. An agent can
  still change those; review them with `git status`.
- **The guard is not a sandbox.** It compares files before and after the
  run. An agent can run any code, so a process it leaves running can change
  files after the check, and it can change things outside the package (the
  global git config, the pub cache). To rule that out, run the agent in a
  container or VM that sees only the package.
- **Then it verifies** the test files the agents wrote, like `deputy verify
  <files> --agent <name>` (below): compile errors go back to the same agent
  for at most `rounds` rounds, and the exit code is verify's. `--agent print`
  runs no agent, so verify doesn't run.
- With `--json`, stdout gets a `deputy.generate/1` document: each target's
  brief, the agent run (command, exit code, cost, the end of its closing
  message), the files it changed under `test/` and the ignored files it left,
  what verifying them found (`verify`), plus the next command.

### `deputy verify`

Formats, analyzes and runs the property tests, and reports each property's
result. Run it from the package root:

```sh
deputy verify                                         # every test under `tests` in deputy.yaml
deputy verify test/sheriff/cart_test.dart --json
deputy verify test/sheriff/ --agent claude --rounds 2  # send compile errors to an agent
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
- With `--json`, stdout gets a `deputy.verify/1` document: the files, the
  status, each test, the totals, the analysis or load errors, the agent's
  rounds (brief, run, cost and what the guard allowed), the lock (`locked`,
  `added`, `cleared`), and the command to run next.
- **The property lock.** A property that finds a counterexample is locked
  in `deputy.lock` at the package root, which you commit. Each entry has an
  id, the test file and the property's full name, a fingerprint, its source,
  and the seed, reproduce string and case count of the failure. The
  fingerprint is the SHA-256 of the tokens (formatting and comments don't
  count) of the property's call, the file's imports and library annotations,
  and what the call uses in the same file: top-level declarations, such as a
  stateful property's behaviour, and locals declared before it in `main` or a
  `group`. On a later run, a locked property that changed, or was removed or
  renamed, fails with `property.changed_after_failure` (exit 3): a person
  reviews the change and runs `deputy approve <id>`. A locked property whose
  file ran but that was skipped, or didn't run, counts as failed (exit 1). A
  locked property that passes unchanged runs once more, alone, with
  `SHERIFF_SEED` set to the seed of its failure and `SHERIFF_RUNS` set high
  enough to reach the failing case, whatever the environment sets; only when
  it passes again is its entry removed. If it fails, the first pass was luck,
  and it counts as failed. Agents may never change `deputy.lock` or a test
  file with a locked property while deputy runs them: the guard undoes it.
- **What the lock doesn't catch.** It is a tripwire that makes changes
  visible in review, not a security boundary:
  - generators, helpers and behaviours declared in **other files** aren't in
    the fingerprint, so changing one can let an entry clear;
  - settings from `dart_test.yaml` aren't in the fingerprint;
  - an edit to `deputy.lock` outside an agent run shows only in the diff (the
    guard protects it during agent runs);
  - `approve`'s terminal check is a speed bump: a script can fake a terminal.
- **The report.** Every run writes `.dart_tool/deputy/report.md` and
  `report.json` (`deputy.report/1`, with a JSON Schema), also when a guard
  or lock violation ends it: each property per test file with its line,
  pattern, verdict and wording; each failed property with its
  counterexample (or steps and step failure), seed, lock id and reproduce
  string, to check as a bug in the code or a wrong property; other failures;
  the lock; guard violations; rounds and cost.
- **Not in v0.1:** triage, where an agent classifies each failed property
  as a bug or a wrong property, is deferred.

### `deputy approve`

```sh
deputy approve 4232f132    # the id from a property.changed_after_failure error
```

Shows how a locked property changed since it failed, and asks "Approve this
change to the property? [y/N]". It runs only with stdin and stdout on an
interactive terminal, and never with `--json` (`needs.terminal`), so an
agent's shell can't approve its own change. On yes, the property is locked
again as it is now, keeping the seed and reproduce string of its failure:
`verify` removes the entry once the property passes, also with that seed. A
removed or renamed property loses its entry. Commit `deputy.lock` with the
change.

## Output

Without `--json`, results go to stdout, and logs and errors go to stderr. An
error prints as two lines:

```
error[config.unknown_key]: deputy.yaml line 2: unknown key `round`.
hint: Did you mean `rounds`? Write `rounds: 3`.
```

With `--json`, stdout gets exactly one JSON document, whatever happens, and
logs go to stderr. Each document starts with its schema id:

| Schema id | When | JSON Schema |
|---|---|---|
| `deputy.<command>/1` | the command ran to the end | `doc/schema/<command>-1.schema.json` (`init`, `scan`, `generate` and `verify` so far) |
| `deputy.error/1` | the command failed | [`doc/schema/error-1.schema.json`](doc/schema/error-1.schema.json) |
| `deputy.help/1` | `--help` was given | [`doc/schema/help-1.schema.json`](doc/schema/help-1.schema.json) |

```json
{"schema":"deputy.error/1","command":"init","error":{"code":"config.unknown_key","message":"deputy.yaml line 2: unknown key `round`.","hint":"Did you mean `rounds`? Write `rounds: 3`."}}
```

`test/recorded/` holds a recorded output for each schema.

deputy never prompts, prints colour or animates progress when stdout isn't a
terminal, when `NO_COLOR` is set, or with `--json`. A step that would need to
ask a person fails with `needs.terminal` instead.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | everything ran and passed |
| 1 | a test failed: a property found a counterexample, or a plain test failed |
| 2 | the tests don't compile or load: with `--agent`, the agent didn't fix them within `rounds` |
| 3 | a guard or property-lock violation |
| 4 | a blocking problem in the setup: no package, a missing SDK, or a tool deputy ran failed |
| 64 | a usage error: fix the command line or `deputy.yaml` |
| 70 | a bug in deputy |

## Error codes

Codes are stable: agents match on them, and they are never renamed.

| Code | Exit | When |
|---|---|---|
| `usage.invalid` | 64 | The command line was rejected: an unknown command or option, a value that isn't allowed, or arguments to a command that takes none. |
| `command.not_implemented` | 64 | The command, or one of its flags, isn't built yet. |
| `needs.terminal` | 64 | A step needs to ask a person, and there's no interactive terminal (or `NO_COLOR` or `--json` was given). |
| `config.invalid_yaml` | 64 | `deputy.yaml` isn't valid YAML. |
| `config.unknown_key` | 64 | `deputy.yaml` has a key deputy doesn't know. The hint suggests the closest key. |
| `config.wrong_type` | 64 | A `deputy.yaml` value has the wrong type, e.g. `rounds: "3"`. |
| `config.invalid_value` | 64 | A `deputy.yaml` value isn't allowed, e.g. `agent: gpt`, `tests` outside `test/`, or a `command` that needs a shell. |
| `init.agent_differs` | 64 | `init --agent` asks for a different agent than `deputy.yaml` sets. |
| `init.sheriff_differs` | 64 | `init --ref` asks for a different sheriff than the package depends on. |
| `target.not_found` | 64 | A path given to `scan`, `generate` or `verify` doesn't exist. |
| `target.not_dart` | 64 | A file given to `scan`, `generate` or `verify` isn't a `.dart` file. |
| `target.no_dart_files` | 64 | A directory given to `scan` holds no Dart files to scan. |
| `target.outside_package` | 64 | A path given to `scan`, `generate` or `verify` is outside the package deputy runs in, or in a package nested in it. The hint gives the `cd` that fixes it. |
| `verify.no_tests` | 64 | `verify` found no tests: no `_test.dart` files under `tests` from `deputy.yaml` or in a directory given, or test files that declare no tests. |
| `target.syntax_error` | 4 | A Dart file given to `scan` doesn't parse. The message gives the first error's line and column. |
| `package.not_found` | 4 | There's no `pubspec.yaml` in the working directory. |
| `package.invalid_pubspec` | 4 | `pubspec.yaml` can't be read as a package's pubspec. |
| `tool.not_found` | 4 | A tool deputy runs, `dart`, `flutter` or `git`, isn't on `PATH`, or `scan` found no Dart SDK (set `DART_SDK`). |
| `package.no_lockfile` | 4 | An agent would run, and the package (or its workspace root) has no `pubspec.lock`. Run `dart pub get` and commit it. |
| `tool.failed` | 4 | A tool deputy ran failed, e.g. `pub get --enforce-lockfile` when `pubspec.lock` doesn't match `pubspec.yaml`. The message shows what it printed. |
| `tool.timed_out` | 4 | A tool deputy ran didn't finish in time, and deputy stopped it. For `dart test`, the message names the tests still running. |
| `skills.not_installed` | 4 | `init --skills` ran `skills get`, which exited 0, but the skills aren't in `.claude/skills/` or `.agents/skills/` afterwards, or don't match the resolved sheriff's. The message shows what it printed. |
| `git.no_work_tree` | 4 | `generate` or `verify --agent` would run an agent, and the package isn't in a git work tree. |
| `git.uncommitted_changes` | 4 | `generate` or `verify --agent` would run an agent (or run the tests after one), and the package has uncommitted changes outside `test/` (a staged rename counts its source), or no commit yet. The message lists them. |
| `git.index_flags` | 4 | `generate` or `verify --agent` would run an agent, and git's index marks files in the package (`test/` included) skip-worktree or assume-unchanged. The hint clears the flags. |
| `agent.command_missing` | 64 | The `custom` agent is chosen, and `deputy.yaml` sets no `command`. |
| `agent.not_found` | 4 | The agent's command, e.g. `claude`, isn't on `PATH`. |
| `agent.failed` | 4 | The agent reported an error or exited with one. The message shows what it said. |
| `guard.outside_test` | 3 | While writing tests or fixing their compile errors, the agent changed files outside `test/`. deputy undid the changes, and the message lists them. |
| `guard.outside_triage_file` | 3 | During triage, the agent changed a file other than `.dart_tool/deputy/triage.json`. deputy undid the changes. |
| `guard.protected_file` | 3 | The agent changed `deputy.lock`, or a test file with a locked property. deputy undid the changes. |
| `guard.git_changed` | 3 | The agent moved `HEAD`, created, moved or deleted a ref (a branch, a tag, `refs/replace/`), or changed git's hooks, config or `info/` files, and nothing else. deputy put them back. |
| `guard.test_deleted` | 3 | In a `verify` compile-fix round, the agent deleted a test file deputy was checking. The hint gives the `git checkout` that brings it back. |
| `guard.not_undone` | 3 | The agent changed what it may not, and deputy could not undo all of it, or the guard itself failed. The hint gives the commands that finish the job. |
| `guard.link_planted` | 3 | A directory on the way to one of deputy's own files under `.dart_tool/deputy/` (a brief) is a link, which an earlier agent run may have planted. deputy won't write through it; the hint removes the link. |
| `property.changed_after_failure` | 3 | A property in `deputy.lock` changed, or was removed or renamed, since it failed. The hint says how to drop the change (put the property back as the entry's `source` in `deputy.lock` stores it) or, if it's intended, to have a person run `deputy approve <id>` in their own terminal. |
| `lock.invalid` | 3 | `deputy.lock` isn't a property lock deputy can read: it was edited by hand. The hint restores it with `git checkout -- deputy.lock`. |
| `lock.duplicate_name` | 64 | A failed property has the same full name as another test in its file, so deputy can't lock it by name. Give each property its own description. |
| `lock.unknown_id` | 64 | `deputy approve` was given an id that isn't in `deputy.lock`. The hint lists the ids. |
| `internal.error` | 70 | A bug in deputy. |

## `deputy.yaml`

Every key is optional. `deputy init` writes the defaults:

```yaml
agent: claude          # claude | print | custom
command: null          # custom only, e.g. "my-agent --prompt-file {brief}"
rounds: 3              # times compile errors go back to the agent
tests: test/sheriff    # where generated tests go, under test/
claude:
  model: null          # null means Claude Code's default model
  max_budget_usd: 5    # passed to claude --max-budget-usd
```

An unknown key or a wrong type fails with a coded error that names the key,
its line, and the fix.

## Development

```sh
dart test                    # from deputy/
DEPUTY_RECORD=1 dart test test/schema_test.dart   # rewrite test/recorded/ after an intended change
```
