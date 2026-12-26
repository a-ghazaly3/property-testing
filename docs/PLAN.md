# v0.1 plan

Status: draft, 2026-12-18. Deadline: **Thursday 2026-12-24**, code freeze at noon.

This plan cuts the design (`DESIGN.md`) down to what fits in the remaining days, and splits it into
tickets. `SPEC.md` says exactly how each piece works: names, files, formats and algorithms. A bare
§ number refers to `DESIGN.md`. "spec §x" refers to `SPEC.md`, and so does the rest of a list it
starts. The decisions this plan relies on are D15 to D36 in §10.

## Goal

Ship a modular property-based testing framework for Dart: random and stateful properties people
and agents can write today, plus a CLI and skills that help an agent drive that work. The engine
stays a base others can build on. Exhaustive search, Lean proofs, Flutter widget testing and a
real-app trial come after v0.1 as add-ons on that base (D15, D31).

## Scope

**Must ship:**

| Area | What | Spec |
|---|---|---|
| Setup | Rename packages to `sheriff` and `deputy`, CI on VM, Chrome and wasm, the 32-bit PRNG | spec §1, §3.1, §5 |
| Engine | Choices and spans, generators with edge bias, `property`, `forAll1`–`forAll4`, shrinker, failure report | spec §2, §3 |
| Reproducibility | Seeds, `sheriff1:` reproduce strings, environment variables, JSON records | spec §2.3, §4 |
| Insight | `assume`, `note`, `collect`, `classify`, `cover`, health checks | spec §2.2, §3.4 |
| Stateful | Harness, behaviour, actions, invariants, pools | spec §2.5 |
| deputy | `init`, `scan`, `generate` (Claude Code, `print`, `custom`), `verify` with triage | spec §6 |
| Built for agents | Quiet, bounded output and fix-it errors in sheriff. In deputy: `--json` everywhere, `doctor`, `brief`, the property lock and a mode where an agent drives deputy. Two skills. An agent trial on `examples/cart`. | spec §10 |

**Stretch for v0.1, in this order if a stream finishes early:** the exhaust phase for functions
(A12), `law1`–`law4` as an ordinary property API (A13), stateful exhaustive, swarm testing, then the
proven slice for laws over `int`, `bool` and enums (spec §7).

**After v0.1, as modular add-ons:** app integration with a named Flutter target, `sheriff_flutter`
(D16), and anything still left in the stretch list.

**Not in v0.1:** the failure database, `target`, `deadline`, explicit examples, behaviour proofs
(M9), everything in M10, `bigInts`, the v1.x generators, `any<T>()`, an MCP server for deputy
(`--json` covers agents until then), and publishing to pub.dev (D17).

## Definition of done

1. CI (spec §5) is green on `main`: format, analyze, the rules job, and tests on the VM. The web
   job runs but isn't required for v0.1 (D34).
2. A failing property prints the shrunk counterexample with labels and a reproduce string
   (spec §4.1). Passing that string back replays the same failure on the VM.
3. With `SHERIFF_REPORT=json`, every property prints one `SHERIFF/1` record (spec §4.2), with a
   tested verdict and the fixed wording from spec §4.3.
4. The counter in `examples/cart` fails, and shrinks to the shortest step sequence.
5. deputy's end-to-end test passes on `examples/cart` (spec §9). One manual run with
   `--agent claude` has been recorded. The guard undoes any agent change outside `test/`.
6. A `v0.1.0` tag and GitHub release exist, with READMEs, CHANGELOGs and an example per package.
   No text claims "bug-free", "verified" without saying what was checked, or a "percentage
   correct".
7. The agent trial (spec §10.4) passes with Claude Code: a fresh session with only the skills and
   deputy finds the planted bugs in `examples/cart` that the engine can check in v0.1, without
   touching anything outside `test/`. `skills_lint` passes in CI.

If a stretch ticket lands before freeze, its definition-of-done item applies: exhaust wording for
the cart property (A12), laws that fail with "law returned false" (A13), or `deputy prove` for the
discount law (stream C).

## How the work runs

Agreed with the user on 2026-12-16, with the 2026-12-18 scope cut (D31):

- **Orchestration.** The planning thread orchestrates. Each ticket runs as its own Claude agent,
  started through T3 in a separate git worktree, and opens one PR. The orchestrator starts
  tickets as their dependencies merge, and keeps this plan current.
- **Two agents at a time.** On 2026-12-16, three agents running at once hit the Claude API rate
  limit and all stopped (R11). Streams A and B get the two slots. Stream C uses a slot only when
  one is free, so the drop order applies to it first.
- **Merging.** The user reviews and merges every PR. Before asking, the orchestrator makes sure
  CI is green and gets the PR reviewed by a separate review agent. Branch protection on `main`
  requires green CI from the moment A1's CI lands.
- **Stream C** stays stretch. Proofs are an add-on on the law API, not part of the v0.1 bar.
- **Flutter on Android and iOS comes first (D34).** Web isn't required for v0.1: its CI job runs
  but doesn't block a merge, and a web-only failure gets noted in the PR rather than fixed. sheriff
  must resolve next to `flutter_test` on Flutter 3.41.9 (A4). A named app trial waits until after
  the package (D31).
- Agents work through the weekend.

## Contracts between streams

The streams run in parallel because they meet only at these interfaces:

- sheriff's public API (spec §2)
- the JSON record (spec §4.2)
- the reproduce-string format (spec §4.4)
- the law subset (spec §7), only if A13 or stream C is picked up

Changing one takes a PR that updates `SPEC.md` first, reviewed by the owners of the other streams.

## Tickets

Each ticket is one PR. "Needs" lists the tickets that must merge first. "Done when" is what the
reviewer checks.

### Stream A: engine (`sheriff/`)

| # | Ticket | Needs | Done when | Day |
|---|---|---|---|---|
| A1 | Rename the packages, add `examples/cart` to the workspace, CI (spec §1, §5), and set sheriff's SDK floor to `^3.5.0` (D30) | none | CI is green, including the min-sdk job. The rules job fails on a planted `dart:io` import. | Thu |
| A2 | Public API stubs with dartdoc (spec §2) | A1 | `dart analyze --fatal-infos` is clean with `public_member_api_docs` on, and every name in spec §2 exists | Thu |
| A3 | PRNG (spec §3.1) | A1 | The golden vectors match on VM, Chrome and wasm | Thu |
| A4 | Dependency smoke test in a throwaway Flutter app on Flutter 3.41.9, kept as the flutter-compat CI job (spec §5; risks R3, R8) | A2 | One property runs under `flutter test`, and the env var and `--dart-define` both reach sheriff. D20 records the outcome. **Done 2026-12-21** (`sheriff/tool/flutter_compat.sh`). | Thu |
| A5 | Choices, `TestCase`, spans, replay, overrun, and edge bias for integer and float draws (spec §3.2, §3.3) | A3 | Unit tests cover clamping on replay, the simplest-value fill and overrun. Over many seeded draws, every edge value in range appears. A seed gives the same choices on VM, Chrome and wasm. | Fri |
| A6 | Generators and collection sizing (spec §2.4, §3.2). Integer and float edge bias comes from A5's choices. | A5 | Per generator: bounds respected, simplest value correct, `bounds` text correct | Fri |
| A7 | `property`, `forAll1`–`forAll4`, `Settings`, env overrides, reproduce phase, human report (spec §2.1, §2.3, §3.3, §4.1) | A6 | A planted failing property fails with the spec §4.1 output. Passing properties print nothing. Long values and step lists are cut (spec §10.1). | Fri–Sat |
| A8 | Shrinker (spec §3.5) | A7 | The shrink targets in spec §8 pass, except the stateful counter, which is A11 | Sat |
| A9 | Reproduce strings, JSON records, tested wording (spec §4.2–§4.4) | A7 | Encode/decode is the identity. A string replays on Chrome. Golden JSON matches. | Sat |
| A10 | `assume`, `note`, `collect`, `classify`, `cover`, health checks, misuse errors (spec §3.4, §10.1) | A7 | Each health check and each misuse error in spec §10.1 has a golden test that shows the fix as code | Sun |
| A11 | Stateful testing (spec §2.5) | A8 | The `examples/cart` counter bug shrinks to the shortest sequence | Sun |
| A12 | Stretch: exhaust phase, representative sets, exhaustive wording (spec §3.6, §4.3) | A8, A9 | The exhaust tests in spec §8 pass. The cart property gets the exhaustive verdict. | after core |
| A13 | Stretch: `law1`–`law4` and top-level `assume` (spec §2.1) | A7 | A false law fails with "law returned false" and a shrunk counterexample | after core |
| A14 | Stretch: stateful exhaustive (spec §3.6) | A11, A12 | The counter is searched exhaustively within 5 steps | after core |
| A15 | Stretch: swarm testing (§5) | A11 | Each case disables a random subset of actions, and shrinking still works | after core |
| A16 | READMEs, dartdoc, CHANGELOG | A11 | `dart doc` runs without warnings. **Done 2026-12-22** for sheriff: README, CHANGELOG and dartdoc, with 0 warnings from `dart doc`, also with `--validate-links`. deputy's README is B10. | Wed |
| A17 | One example file per pattern in `example/`, pulled into dartdoc with `{@example}`, and the record's JSON Schema (spec §10.1) | A11 | The examples run in CI. The golden records validate against the schema. **Done 2026-12-22:** seven patterns on neutral domains, copied to the skill with an index, and `doc/schema/record-1.schema.json`. | Tue |
| A18 | The two skills, with references, `skills_lint` and the example sync check in CI (spec §10.3) | A11 for the draft, A17 for the final | `skills_lint` passes. Draft by Mon for the first trial, final by Wed. Updated for the finished deputy on 2026-12-22 (#38); the overflow rule came from S4. **Done 2026-12-22:** A17 (#40) linked the examples from both skills. | Mon–Wed |

A ticket that builds part of spec §2 also exports it from `package:sheriff`, and moves its checks
from the pending API-shape test to `test/api_shape_test.dart` (D33). Since 0.2 (P7), nothing is
pending. Spec §2 lists which
names each of A10 to A13 exports.

### Stream B: deputy (`deputy/`, `examples/cart/`)

| # | Ticket | Needs | Done when | Day |
|---|---|---|---|---|
| B1 | `CommandRunner`, `deputy.yaml`, `init`, Flutter detection, `--json` output and coded errors for every command (spec §6.1, §6.2, §10.2) | A1 | `deputy init` on a fresh package adds sheriff, and `pub get` resolves. Running it twice changes nothing. Without a terminal, nothing prompts. | Thu |
| B2 | `scan` (spec §6.3) | B1 | Fixture tests cover every pattern and reach tag, and `scan.json` matches schema 1 | Thu–Fri |
| B3 | `examples/cart`, with hand-written properties for each planted bug the engine can check in v0.1 (spec §9) | A2 | It compiles against the stubs. Once A11 lands, the counter property fails with the expected sequence. Exhaust-only bugs wait on A12. | Sat |
| B4 | Brief builder, API sheet, pattern catalogue, `tool/embed_assets.dart` (spec §6.4) | A2 | The brief for `lib/cart.dart` has all 8 sections | Sat |
| B5 | Adapters and guard (spec §6.5, §6.6) | B1 | A fake agent that edits `lib/` is undone, and deputy exits with 3 | Sat |
| B6 | `verify` without an agent and with rounds: tool runs, test-event parsing, `SHERIFF/1` extraction (spec §6.7) | B5; A9 for real records, mocked before that | Recorded event streams parse. The round limit exits with 2. `--json` output validates against its schema. | Sun |
| B7 | The property lock, `approve`, and the report (spec §6.7, §10.2). Triage was dropped on 2026-12-21 (drop order 7). | B6 | Changing a failed property makes `verify` exit 3. `approve` refuses to run without a terminal. A fixed bug clears its lock entry. The report lists bugs with reproduce strings. | Sun–Mon |
| B8 | End-to-end test on `examples/cart`, plus one manual Claude Code run (spec §9) | B3, B7, A11 | Every planted bug the engine can check in v0.1 is reported with the right counterexample | Mon |
| B9 | **App integration** (after the package) | B8, the app named | The app's suite runs sheriff properties, and deputy's report for the app exists | after v0.1 |
| B10 | deputy README, including every error code and exit code | B8 | It covers `init` to report on a sample package. **Done 2026-12-22** (`deputy/README.md`). | Wed |
| B11 | `doctor` and `brief` (spec §10.2) | B4, B5 | `doctor` reports each failing check with a hint, and exits 4 on a blocking one. **Done 2026-12-22** (#34, review fixes #36). | Mon |
| B12 | `init --skills` through `skills get` (spec §10.3) | B1, A18 draft | In a Flutter app with sheriff as a git dev-dependency, the skills land in `.claude/skills/` and `.agents/skills/`. When nothing gets installed, `init` fails with `skills.not_installed`, even though `skills get` exits 0. **Done 2026-12-22** (#33). On Dart 3.11, `dart run skills@` doesn't exist, so deputy falls back to `dart pub global run skills` (spec §10.3). | Tue |

### Stream C: proofs (`deputy/lib/src/prove/`), stretch

| # | Ticket | Needs | Done when | Day |
|---|---|---|---|---|
| C1 | Pinned toolchain and the `proofs/` template (spec §7). elan and Lean v4.37.0 are already installed, and the spike's project in `/tmp/claude-1000/sheriff-spike-lean/` is a starting point. | A1 | `lake build` succeeds on the template from an empty `.lake` | stretch |
| C2 | Parser for the law subset, with diagnostics for unsupported code | none | Supported fixtures parse. Each unsupported construct is reported with its line. | stretch |
| C3 | Translator: prelude, `Statement`, `Check` and `Theorems` files | C2 | Golden Lean output for 5 laws, and it builds | stretch |
| C4 | Gate (spec §7) | C1, C3 | Each banned token, extra axiom, or edited `Generated/` file fails the gate, and so does the spike's `debug.skipKernelTC` proof of `1 = 2` | stretch |
| C5 | Model server, plus generated refinement and translation-check properties | C3, A7 | Refinement runs against a hand-written model, and catches a planted mismatch | stretch |
| C6 | `deputy prove`: agent rounds, assumption proposals, `deputy.lock` | C4, C5, B5 | A law with a hand-written proof gets through prove end to end | stretch |
| C7 | Discount demo, and `verify --proofs` | C6 | The discount law gets the proven verdict | stretch |

### Shared

| # | Ticket | Needs | Done when | Day |
|---|---|---|---|---|
| S1 | Merge this plan (PR #3) | none | Merged | Wed 16 |
| S4 | Agent trial (spec §10.4): a first run with the draft skills, then the final run with Claude Code and Codex | B8, B11, B12, A18 | Results in `docs/trials/`. The Claude Code run passes. **Done 2026-12-22:** passed with Claude Code (Opus 5.5), round 2 (`docs/trials/2026-12-22-s4.md`). Codex dropped (drop order 6): not installed. | Mon 21, Wed 23 |
| S2 | Release candidate: tag `v0.1.0-rc.1` | A16, B10, S4 | Definition-of-done items 1 to 7 hold. **Checked 2026-12-22** on `main` at 2d0d237: all hold except the tag and release in item 6. | Wed 23 |
| S3 | Release `v0.1.0` with GitHub release notes. The tagged commit switches `deputy init --ref`'s default from `main` to `v0.1.0` (`SheriffSource.defaultRef` in `deputy/lib/src/package.dart`). | S2 | The tag and release exist, and `deputy init` from the tag pins sheriff at `v0.1.0` | Thu 24 |

## Checkpoints

**Status, 2026-12-18:** A1 to A3, A5 to A9, B1 and B2 are merged. A7 to A9 landed a day early,
squashed into #11. A4 is a day late. The workspace builds with Dart 3.11 (D32), and sheriff
exports only what works (D33). Web was taken out of the v0.1 bar the same day (D34).

**Status, 2026-12-18 evening:** A11 is PR #19; its review approved it after small fixes, which are
in progress. B5 is PR #20; its review found ways past the guard (commits, staging, git-ignored
files under `lib/`), and the fixes are in progress, followed by a second review. B3 follows A11 in
the engine slot, and B6 to B8 follow B5 as stacked PRs, so the chain doesn't wait on merges. The
account's 5-hour usage limit stopped the agents once in the afternoon (R11).

**Status, 2026-12-21 morning:** A11 (#19), B5 (#20), the shrinker overflow fix (#22) and the
mobile-first docs (#18) are merged. B3 (#21) and B6 (#23) passed review and are rebased onto
`main`, waiting to merge. B7 is in progress on `b7-lock-report`, stacked on B6, and the A18 skills
draft started this morning. The 5-hour usage limit and API outages cost most of Sunday afternoon
and night (R11), so the schedule moves:

- **Triage is dropped from B7** (drop-order item 7, agreed with the user today). The report lists
  the raw failures, and the triage contract in spec §6.7 waits until after v0.1. It comes back
  if there's time.
- **The first agent trial (S4) moves to Tue 22**, once B8 and the A18 draft are in. CP2 moves
  with it.
- **Next in the two slots:** B8 after B7, then B11, B12 and A4. A10, A16 and A17 follow. If they
  fall behind, `cover` and `classify` from A10 are next in the drop order.

**Status, 2026-12-21 afternoon:** A4 is done (branch `a4-flutter-compat`). sheriff resolves next to
`flutter_test` on Flutter 3.41.9 without changes, and D20 records the outcome. The flutter-compat
job isn't a required check until it's added to branch protection. A4 found one clash: Flutter's
`Action` and sheriff's `Action` (design §11).

**Status, 2026-12-22:** deputy is feature-complete for v0.1. B11 (#34, fixes #36), B12 (#33),
A16 (#35), B10 (#37) and the A18 update (#38) are merged, and so is a fix for a stale golden that
had turned `main` red (#32). The S4 trial ran on two models, twice
(`docs/trials/2026-12-22-s4.md`). In round 1 both found three of the four planted bugs and missed
the discount overflow, because they bounded draws to avoid overflow. A general rule in
`sheriff-write-properties` ("don't narrow a draw to keep arithmetic from overflowing") fixed it for
Opus 5.5, which passed round 2. Sonnet 5.5 still bounded the draw, which the trial record keeps as a
finding. Left for v0.1: A17 (the examples, drawn from the trial's properties), the final A18 pass,
then S2 on Wed 23 and S3 on Thu 24.

**Status, 2026-12-22 evening:** S4 (#39) and A17 (#40) are merged, which finishes A18. Every
ticket in the v0.1 scope is done except the release, S2 and S3. Sonnet 5.5 ran on the cart once
more with the examples, and on a neutral package, `kit` (`docs/trials/2026-12-22-s4.md`): it found
all four `kit` bugs, and on the cart it still bounds the draw where a doc is silent about the
range. That stays a finding for after v0.1. deputy gets an `example/` for definition-of-done item
6. Next: S2 on Wed 23, S3 on Thu 24.

**Status, 2026-12-25:** v0.1.0 is released. The repository was renamed to `a-ghazaly3/sheriff`
(D39) and licensed under BSD-3-Clause (D40). S2's `v0.1.0-rc.1` tag was skipped: the checks it
stood for passed on `main`, so the release went straight to `v0.1.0`. Work after v0.1 aims at
parity with kiri_check, glados and hegel, starting with generators.

- **CP1, Sat 19 evening.** A1 to A9 are merged. `property` finds and shrinks a planted bug on the
  VM, and the reproduce string replays it.
- **CP2, Mon 21 evening.** A11 and B8 are merged, and the engine freezes except stretch tickets and
  fixes. The first agent trial (S4) has run, and its findings are filed as fixes. **Cut line for
  proofs:** if C3 and C4 aren't merged by then, stream C stops for the deadline.
- **CP3, Wed 23 evening.** The final agent trial passes and S2 is tagged. App integration (B9)
  stays after the package.

If a stream falls behind, drop work in this order:

1. stream C
2. A12 (exhaust)
3. A13 (laws)
4. A14 (stateful exhaustive)
5. A15 (swarm testing)
6. the Codex run in S4
7. triage in B7 (report the raw failures instead): **dropped on 2026-12-21**
8. `cover` and `classify` from A10

Never drop shrinking, reproduce strings, the JSON records, stateful testing, the guard, the property
lock, the fixed wording, the skills, or the Claude Code trial. Web support isn't in this list: v0.1
doesn't require it (D34).

## Risks

| # | Risk | Mitigation |
|---|---|---|
| R1 | Stream A is the critical path and has little slack. The shrinker and stateful testing are the parts most likely to overrun. | Follow Hypothesis's design, and its minimal reimplementation minithesis, instead of inventing one. Use the drop order. |
| R2 | dart2js ints are exact only to ±2^53. | Unbounded draws stay within ±2^53 on JS, and the report records the platform (D35, spec §3.2). v0.1 doesn't require web (D34). |
| R3 | `flutter_test` pins `test_api` to one exact version: 0.7.10 in Flutter 3.41.9. Each `package:test` release pins its own, and `test_api`'s README says it isn't meant for direct use yet. | Both options resolve for Flutter 3.41.9: `test_api: '>=0.7.0 <0.8.0'` directly (D20), or `test: '>=1.25.0 <2.0.0'`, which picks `test` 1.30.0 (it pins 0.7.10). A4 ran the check on Flutter 3.41.9: sheriff's direct `test_api` range resolves to 0.7.10 with no change (D20), and the flutter-compat job keeps it in CI. |
| R4 | Agents may not write Lean proofs reliably. | A spike on 2026-12-17 proved the demo law and a second + law with `grind`, with no banned tactic, in under a second. `*`, `~/` and `%` are untested. Stream C stays a stretch with a cut line (CP2). |
| R12 | The gate as first written could be fooled: an agent file using `set_option debug.skipKernelTC` with `run_cmd` added a false theorem that passed every check (spike, 2026-12-17). | Fixed in spec §7: `leanchecker` from a clean build, and a longer banned list that includes metaprogramming. C4's tests include the exploit. |
| R5 | ~~The target app isn't named yet.~~ **Closed 2026-12-18:** B9 waits until after the package (D31). Naming the app is no longer on the v0.1 critical path. | Pick the app when packaging the trial after freeze. |
| R6 | About 40 PRs, and the user reviews and merges every one. | One ticket per PR. CI green and a review agent's pass before the user is asked. PRs that unblock other tickets are flagged first. |
| R7 | The deadline falls on Christmas Eve. | Code freeze at noon on Thursday. The modular cut (D31) leaves room after freeze for exhaust, laws, proofs and the app trial. |
| R8 | ~~`flutter test` may not pass environment variables through to the test process.~~ **Closed 2026-12-17:** a spike showed both environment variables and `--dart-define` reach the test under `flutter test`. Under `dart test`, only environment variables do, as spec §2.3 says. The flutter-compat job keeps checking it in CI (A4). |
| R9 | ~~`dart run skills@ get` may not find skills in a git dev-dependency.~~ **Closed 2026-12-17:** a spike installed skills from both a git and a path dev-dependency. | Works from git and path. On Dart 3.11, `dart run skills@` doesn't exist, so B12 falls back to the activated CLI, `dart pub global run skills` (spec §10.3). |
| R10 | The agent trial could fail too late to fix. | A first trial runs Monday with the draft skills, which leaves two days for fixes. |
| R11 | Claude API rate limits. On 2026-12-16 three agents at once hit the limit and all stopped. A weekly limit could run out before the deadline. | At most two agents at a time. Tickets sized to finish in one run. A stopped ticket resumes from its worktree. If the limit keeps biting, the drop order applies early. |

## Still needed from the user

- **Reviews and merges**, ideally twice a day, so dependent tickets don't wait.
