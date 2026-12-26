# CLAUDE.md

An AI-assisted property-based testing framework for Dart and Flutter. Properties can earn three
verdicts: **tested** (random cases), **exhaustive** (every input within bounds) and **proven**
(Lean-checked laws, linked back to the Dart code).

Names: **`sheriff`** is the engine (you write the law, the sheriff upholds it), **`sheriff_flutter`**
adds widget testing, and **`deputy`** is the CLI that hands work to an AI agent. Say the tool
*checks* code against laws, never that it "enforces" them.

**`docs/DESIGN.md` is the source of truth.** Read §1 (goal and principles), §10 (decisions so far)
and §11 (open questions) before designing or building anything. Change the design there, not only
in code or chat.

**`docs/PLAN.md` is the v0.1 plan** (due 2026-12-24): scope, the tickets for each stream, which
directories each stream owns, checkpoints, and what to drop first if a stream falls behind.
**`docs/PLAN-0.2.md` is the plan after v0.1.0** (released 2026-12-25): parity with kiri_check,
glados and hegel, one ticket (P1, P2, …) at a time, with Lean proofs as an extra.
**`docs/SPEC.md` is the spec**: the exact API, formats and algorithms each ticket builds.
Pick up work by ticket number, keep the plan current when the schedule moves, and change the spec
before changing a contract between streams.

## Layout

A pub workspace (root `pubspec.yaml`, Dart SDK `^3.11.0`, the Dart in Flutter 3.41; D32):

| Directory | Package | Today |
|---|---|---|
| `sheriff/` | `sheriff`: the engine | The 0.2 engine: generators (also by type), `property`, `forAll1`–`forAll4`, `law1`–`law4`, `checkProperty`, `stateful` (with swarm testing and fixed steps), exhaustive mode, explicit examples, `target`, `deadline`, the failure database, shrinking, reproduce strings, JSON records, `assume`/`note`/`collect`/`classify`/`cover` and health checks. The README maps every kiri_check and glados call to sheriff. The two agent skills in `skills/` (A18). One example per pattern in `example/`, copied into the skill, and the record's JSON Schema in `doc/schema/` (A17). Exports only what works (D33). SDK floor `^3.5.0` (D30). |
| `deputy/` | `deputy`: the agent-driven CLI | Every v0.1 command works: `init` (with `--skills`), `doctor`, `scan`, `brief`, `generate`, `verify` and `approve`, each with `--json` and coded errors. `prove` is stretch. |
| `examples/cart/` | `cart`: small package with planted bugs (spec §9) | Four files with planted bugs. The prepared properties in `properties/` fail on purpose, so they stay out of `test/`; `test/` checks their counterexamples. `properties/README.md` is a spoiler. |
| (not created yet) | `sheriff_flutter`: widget properties | |

The `property_testing` name is taken on pub.dev (D14), so the packages were renamed. Nothing is
published in v0.1 (D17).

## Commands

Run from the repo root unless noted:

```sh
dart pub get                                       # resolves the whole workspace
dart format .                                      # format
dart analyze --fatal-infos                         # all packages, as CI runs it
(cd sheriff && dart test)                          # tests run per package, not from the root
(cd deputy && dart test)
(cd examples/cart && dart test)
(cd examples/cart && dart test properties)         # the planted bugs: fails on purpose
(cd sheriff && dart test -p chrome)                       # web (JS)
(cd sheriff && dart test -p chrome --compiler dart2wasm)  # web (wasm)
(cd sheriff && dart run tool/check_rules.dart)     # no dart:io, no dart:math Random in lib/
(cd sheriff && dart run tool/sync_skill_examples.dart)  # copy example/ into the skill; CI runs --check
dart pub global activate skills_lint 0.5.2         # once; the skills job's linter
(cd sheriff && dart pub global run skills_lint --skills-directory skills \
  --published-skill-name --check-relative-paths --check-absolute-paths)
(cd deputy && dart run)
sheriff/tool/flutter_compat.sh                     # sheriff in a throwaway Flutter app (needs flutter)
```

CI (`.github/workflows/ci.yaml`, spec §5) runs these as the jobs `check`, `rules`, `skills`, `vm` and `web`,
plus `min-sdk`, which tests a standalone copy of sheriff on Dart 3.5.0, and `flutter-compat`, which
runs `sheriff/tool/flutter_compat.sh` on Flutter 3.41.9. The `web` job isn't
required for v0.1 (D34): it runs, but a failure there doesn't block a merge.

The web runs need Chrome. If only Chromium is installed, set `CHROME_EXECUTABLE` to its path
first (for example `/usr/bin/chromium`).

## Rules from the design

These are design decisions, not style preferences. Breaking one is a bug.

- **Export only what works (D33).** `sheriff/lib/sheriff.dart` exports a name once its ticket builds
  it, never as a stub. A stub stays in `lib/src`, with a pending API-shape test pinning its
  signature, until its ticket exports it and moves the checks to `test/api_shape_test.dart`.
  Since 0.2 (P7), every name in spec §2 is exported.
- **The engine stays pure Dart.** `sheriff/lib` must not import `dart:io`. Code that needs files (the
  failure database) goes behind a conditional import, so web stays possible after v0.1.
- **Android and iOS come first (D34).** Flutter apps on mobile are the main target. Web (JS and
  wasm) isn't required for v0.1: if a failure shows up only on Chrome or wasm, note it in the PR
  instead of spending time on it. When mobile and web compete for time or design, mobile wins.
- **Determinism.** Generators never call `Random` directly. Every random decision goes through the
  test case as a recorded choice (§3.1). The PRNG uses only 32-bit operations, so a seed gives the
  same sequence on every platform (§3.2).
- **The agent proposes, a checker decides.** No agent output counts until a mechanical check
  (compiler, `dart test`, Lean checker, gate, refinement) accepts it.
- **deputy never lets an agent edit `lib/`, or weaken a property to make it pass.** Properties are
  the spec.
- **The agent never writes theorem statements.** They come from the fixed law translator (§8.1).
- **Verdict wording is fixed (§8.9).** Never write "bug-free", "verified" without saying what was
  verified, or a "percentage correct", in code, docs or report text.
- **Built for agents (§7.5).** A passing property prints nothing. Every misuse error gives the fix
  as code. Every deputy command takes `--json`, writes logs to stderr, and never prompts without a
  terminal. The brief and the skills share one API sheet
  (`sheriff/skills/sheriff-write-properties/references/api.md`). Every ` ```dart ` block in the
  skills' references is a whole test file that `sheriff/test/skills/` runs, and the sheet lists
  only exported names, so update it in the same PR that changes an export.
- **Who runs what:** Dart runs all tests, random and exhaustive. Lean runs no tests. Its compiled
  models run only during the refinement check (§8.7).

## Working in this repo

- Another agent also works on this repo. `main` is the default and only long-lived branch. Work on a
  branch off `origin/main`, push it, and merge through a PR. Never rewrite `main`.
- Keep `docs/DESIGN.md` in step with decisions. When something is settled, add it to §10 and
  remove it from §11. Keep section references (§x.y) valid when renumbering.
- Use the team's vocabulary in code and docs: law, property, verdict, harness, behaviour, action,
  model, refinement, gate.
