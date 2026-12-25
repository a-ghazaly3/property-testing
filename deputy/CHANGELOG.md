## 0.2.0-dev (unreleased)

- The brief's API sheet lists sheriff's 0.2 generators: `bigInts`,
  `durations`, `dateTimes`, `bytes`, `runes`, `uris`, and `unicode: true` on
  `strings` and `characters`.

## 0.1.0 (2026-12-25)

The first release, installed with `dart pub global activate --source git`.
Nothing is on pub.dev yet.

- Renamed from `property_testing_cli` to `deputy`.
- B1: the command structure (`init`, `doctor`, `scan`, `brief`, `generate`,
  `verify`, `approve`, `prove`), `--json` output with a JSON Schema per
  document, coded errors with hints, exit codes, `deputy.yaml` loading and
  validation, and `deputy init`. The other commands fail with
  `command.not_implemented`, and `approve` already refuses to run without a
  terminal.
- B2: `deputy scan <file|dir>...` with `package:analyzer`: public declarations,
  purity with evidence, candidate properties (round-trip, idempotence,
  ordering, equality, commutativity, model-based, invariant) with a reach tag
  (exhaustive-ready, provable, tested-only) and a `why`. Writes
  `.dart_tool/deputy/scan.json` (`deputy.scan/1`, with a JSON Schema). New
  error codes `target.not_found`, `target.not_dart`, `target.no_dart_files`,
  `target.outside_package` and `target.syntax_error`.
- B5: `deputy generate <file>...` with the `claude`, `print` and `custom`
  agents, and the guard. Each run gets a brief (a placeholder until the full
  brief builder lands), and any change the agent makes outside `test/` is
  undone, with exit 3. `generate` needs a git work tree with no uncommitted
  changes outside `test/` before it runs an agent. Writes the
  `deputy.generate/1` document. New error codes `git.no_work_tree`,
  `git.uncommitted_changes`, `agent.command_missing`, `agent.not_found`,
  `agent.failed`, `guard.outside_test`, `guard.outside_triage_file` and
  `guard.protected_file`.
- B5 review: the guard also puts back `HEAD`, its branch, the index and git's
  hooks, config and `info/` files; watches ignored files in `lib/`, `bin/`,
  `hook/` and the root config files; undoes in a fixed order and checks
  again; runs git with hooks and the file-system monitor off; survives
  unreadable directories and pipes; and, on Ctrl-C, waits for the agent and
  undoes before exiting. Kept ignored files are listed (`ignored` in
  `deputy.generate/1`). New error codes `git.index_flags`,
  `guard.git_changed` and `guard.not_undone`.
- B5 review 2: the guard also watches `.dart_tool/package_config.json` and
  `package_graph.json` (put back), the `.dart_tool/pub/` and
  `.dart_tool/test/` caches (cleared) and `pubspec.lock` even when git
  ignores it; puts back every ref, not just `HEAD`'s branch, and runs git
  with `--no-replace-objects`; moves a new file to
  `.dart_tool/deputy/undone/<time>/` instead of deleting it; copies links as
  links and follows a linked hooks directory; clears skip-worktree and
  assume-unchanged flags set during the run, on test files too; reports a swapped `.git` as
  `guard.not_undone`; and judges new files only by the ignore rules from
  before the run. deputy writes its own files without following a planted
  link, passes Ctrl-C and SIGTERM on to the agent (a second one kills it),
  and refuses a `custom` placeholder inside a script word. New error code
  `guard.link_planted`.
- B6: `deputy verify [<test file>...]` formats, analyzes and runs the tests
  with `--reporter json` and `SHERIFF_REPORT=json`, and reads one `SHERIFF/1`
  record per property from the test events: file and line, status, verdict
  and wording, or counterexample, steps and reproduce string. Load and compile
  errors are told apart from failed tests. With `--agent`, analysis and load
  errors go back to the agent under the guard for at most `rounds` rounds.
  Before the tests run, `.dart_tool/pub/` and `.dart_tool/test/` are deleted
  (and, in a workspace member, the workspace root's `.dart_tool/pub/bin/`),
  then `pub get` runs: with `--enforce-lockfile` when an agent ran, and the
  clean-work-tree check runs again. Every tool runs with a timeout. `generate`
  verifies the test files the agent wrote. Exit codes 0 (passed), 1 (a test
  failed) and 2 (the tests don't compile or load; 2 wins over 1). Writes the
  `deputy.verify/1` document. New error codes `tool.timed_out`,
  `verify.no_tests`, `package.no_lockfile` and `guard.test_deleted`.
- B6 review: a test that reports an error after it passed counts as failed,
  and a failed run with no failed test is `tool.failed`. A compile-fix round
  that deletes a test file stops with exit 3. A property that failed in one
  round is locked for the next ones. An agent run needs a `pubspec.lock`;
  without an agent, `pub get` doesn't enforce one. `--agent print` hands off
  to a plain `deputy verify`. Skipped tests are counted on their own, and
  `next` in `deputy.generate/1` is null when every test passed.
- B7: the property lock. A property that fails with a counterexample is
  locked in `deputy.lock` with a fingerprint of its tokens, its source, seed
  and reproduce string. A locked property that changed, or is gone, fails
  `verify` with `property.changed_after_failure` (exit 3). A locked property
  that passes unchanged runs again with the seed of its failure, and its
  entry is removed only when that passes too. `generate` and the compile-fix
  rounds protect locked test files. `deputy approve <id>` shows the diff
  since the property was locked and, on yes at an interactive terminal,
  locks it again as it is now. `verify` writes `.dart_tool/deputy/report.md`
  and `report.json` (`deputy.report/1`), also when a guard or lock violation
  ends the run, and `deputy.verify/1` gains `lock`. Triage is deferred past
  v0.1, and `--no-triage` is removed. New error codes
  `property.changed_after_failure`, `lock.invalid` and `lock.unknown_id`.
- B7 review: the replay sets `SHERIFF_RUNS` from the failure's case count,
  so an inherited one can't clear an entry. The fingerprint also covers the
  file's imports and library annotations and the locals the property uses,
  and counts only real references (not argument labels, names after a `.`,
  or the property's own parameters). A skipped locked property counts as
  failed. An entry with no seed stays, and a failed replay still writes the
  lock and the report. The report no longer says to add `reproduce:` to a
  locked property. New error code `lock.duplicate_name`.
- The `property.changed_after_failure` hint no longer suggests `git
  checkout`, which fails on an untracked test file and drops other new
  properties in a tracked one. It says to put the property back as the
  entry's `source` in `deputy.lock` stores it, or to have a person run
  `deputy approve <id>`.
- B4: the brief builder. `generate` writes the full brief of spec §6.4: the
  task, the rules, the target's source, its scan result, the sheriff API
  sheet, the pattern catalogue, the conventions and what to do when done.
  `tool/embed_assets.dart` embeds the skill's `references/api.md` and
  `references/patterns.md`, and a test fails when the embedded copy is
  stale. The rules now cover `deputy.lock`, and the compile-fix brief shares
  the rules for `test/` and labels.
- B8: an end-to-end test (`test/e2e_cart_test.dart`, tag `e2e`) builds deputy
  with `dart compile exe` and runs `init`, `scan`, `generate` and `verify` on
  a one-commit copy of `examples/cart`, with a `custom` agent that writes the
  prepared properties. It checks each planted bug's counterexample in the
  output, the lock and the report, then a weakened locked property (exit 3),
  a fixed bug clearing its entry, and an agent that edits `lib/` (exit 3,
  undone).
- `scan` no longer crashes (`internal.error`) in a deputy built with `dart
  compile exe`: the analyzer looked for the Dart SDK next to deputy's
  executable. deputy now looks there, then in `DART_SDK` (warning when it
  isn't an SDK), then in the package's `.fvm/flutter_sdk`, then through
  `dart` or `flutter` on `PATH`, and without one fails with `tool.not_found`,
  whose hint says what `DART_SDK` must hold.
- The `claude` adapter also allows `SHERIFF_REPORT=json dart test` (the
  skill's machine-readable run, which `Bash(dart test:*)` doesn't match) and
  `deputy scan`. B8's manual run was denied both every time.
- B12: `deputy init --skills` installs sheriff's two agent skills into
  `.claude/skills/` and `.agents/skills/` through `dart run skills@ get`,
  falling back to the activated `dart pub global run skills` on Dart 3.11.
  deputy checks the installed files against the resolved sheriff's, not
  `skills get`'s exit code, and runs it only for an agent whose skills are
  missing or differ. The skills step runs last. `deputy.init/1` gains
  `skills`. New error code `skills.not_installed`.
- B11: `deputy doctor` checks the Dart and Flutter SDKs, `deputy.yaml`,
  sheriff, git, the agent CLI, the skills and Lean, each as ok, warn, fail or
  skipped with a hint and the error code a command would report, and exits
  with 4 when a check fails (`deputy.doctor/1`). `deputy brief <file>` prints
  the brief on stdout for an agent already in a session (`deputy.brief/1`).
- B10: the README covers every command, the agents, the guard, the property
  lock, `deputy.yaml`, `--json` and every exit and error code, with a
  walkthrough from `init` to the report on a sample package.
