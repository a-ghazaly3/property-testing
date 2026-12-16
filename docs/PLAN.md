# v0.1 plan

Status: draft, 2026-12-16. Deadline: **Thursday 2026-12-24**, code freeze at noon.

This plan cuts the design (`DESIGN.md`) down to what fits in eight days, and splits it into tickets.
`SPEC.md` says exactly how each piece works: names, files, formats and algorithms. A bare § number
refers to `DESIGN.md`. "spec §x" refers to `SPEC.md`, and so does the rest of a list it starts. The decisions this plan relies on are D15 to D30 in §10.

## Goal

A property-based testing solution that runs in a real app's test suite before the end of the year.
Lean proofs make it stronger, but they're an enhancement. If time runs short, they move to after
the deadline and nothing else does (D15).

## Scope

**Must ship:**

| Area | What | Spec |
|---|---|---|
| Setup | Rename packages to `sheriff` and `deputy`, CI on VM, Chrome and wasm, the 32-bit PRNG | spec §1, §3.1, §5 |
| Engine | Choices and spans, generators with edge bias, `property`, `forAll1`–`forAll4`, shrinker, failure report | spec §2, §3 |
| Reproducibility | Seeds, `sheriff1:` reproduce strings, environment variables, JSON records | spec §2.3, §4 |
| Insight | `assume`, `note`, `collect`, `classify`, `cover`, health checks | spec §2.2, §3.4 |
| Stateful | Harness, behaviour, actions, invariants, pools | spec §2.5 |
| Exhaustive | Exhaust phase for functions, representative sets, verdicts and fixed wording | spec §3.6, §4.3 |
| Laws | `law1`–`law4` as an ordinary property API, so laws written now can be proven later | spec §2.1 |
| deputy | `init`, `scan`, `generate` (Claude Code, `print`, `custom`), `verify` with triage | spec §6 |
| Built for agents | Quiet, bounded output and fix-it errors in sheriff. In deputy: `--json` everywhere, `doctor`, `brief`, the property lock and a mode where an agent drives deputy. Two skills. An agent trial on `examples/cart`. | spec §10 |
| App integration | sheriff properties in the target app's test suite, written through deputy and triaged | none |

**Stretch, in this order:** stateful exhaustive, swarm testing, then the proven slice for laws over
`int`, `bool` and enums (spec §7).

**Not in v0.1:** `sheriff_flutter` (D16), the failure database, `target`, `deadline`, explicit
examples, behaviour proofs (M9), everything in M10, `bigInts`, the v1.x generators, `any<T>()`,
an MCP server for deputy (`--json` covers agents until then), and publishing to pub.dev (D17).

## Definition of done

1. CI (spec §5) is green on `main`: format, analyze, the rules job, and tests on VM, Chrome and
   wasm.
2. A failing property prints the shrunk counterexample with labels and a reproduce string
   (spec §4.1). Passing that string back replays the same failure on the VM, Chrome and wasm.
3. With `SHERIFF_REPORT=json`, every property prints one `SHERIFF/1` record (spec §4.2), with a
   verdict and the fixed wording from spec §4.3.
4. The counter in `examples/cart` fails, and shrinks to the shortest step sequence.
5. The cart property gets the exhaustive verdict with its case count and bounds. An unbounded draw
   gets the health-check message that names the draw to bound.
6. deputy's end-to-end test passes on `examples/cart` (spec §9). One manual run with
   `--agent claude` has been recorded. The guard undoes any agent change outside `test/`.
7. The target app's test suite contains sheriff properties that run with its other tests, and
   deputy's report for the app lists what was generated and any bugs found. Bugs are reported to
   the owner, never "fixed" by weakening a property.
8. A `v0.1.0` tag and GitHub release exist, with READMEs, CHANGELOGs and an example per package.
   No text claims "bug-free", "verified" without saying what was checked, or a "percentage
   correct".

9. The agent trial (spec §10.4) passes with Claude Code: a fresh session with only the skills and
   deputy finds all four planted bugs in `examples/cart` without touching anything outside
   `test/`. `skills_lint` passes in CI.

If the proven slice lands, a tenth item applies: `deputy prove` gives the discount law the proven
verdict, and `deputy verify --proofs` reruns the gate and refinement without an agent.

## Assumptions

- Agents work through the weekend, and the user reviews PRs every day.
- Stream C has an owner only if a third agent is added. Until then, its tickets are unassigned.
- The target app is named by Thursday. If it's a Flutter app, sheriff tests its logic under
  `flutter test`. Widget testing stays out (D16).

## Contracts between streams

The streams run in parallel because they meet only at these interfaces:

- sheriff's public API (spec §2)
- the JSON record (spec §4.2)
- the reproduce-string format (spec §4.4)
- the law subset (spec §7)

Changing one takes a PR that updates `SPEC.md` first, reviewed by the owners of the other streams.

## Tickets

Each ticket is one PR. "Needs" lists the tickets that must merge first. "Done when" is what the
reviewer checks.

### Stream A: engine (`sheriff/`), agent 1

| # | Ticket | Needs | Done when | Day |
|---|---|---|---|---|
| A1 | Rename the packages, add `examples/cart` to the workspace, CI (spec §1, §5), and set sheriff's SDK floor to `^3.5.0` (D30) | none | CI is green, including the min-sdk job. The rules job fails on a planted `dart:io` import. | Thu |
| A2 | Public API stubs with dartdoc (spec §2) | A1 | `dart analyze --fatal-infos` is clean with `public_member_api_docs` on, and every name in spec §2 exists | Thu |
| A3 | PRNG (spec §3.1) | A1 | The golden vectors match on VM, Chrome and wasm | Thu |
| A4 | Dependency smoke test in a throwaway Flutter app (risks R3, R8) | A2 | One property runs under `flutter test`, and the env var and `--dart-define` both reach sheriff. D20 records the outcome. | Thu |
| A5 | Choices, `TestCase`, spans, replay, overrun (spec §3.2, §3.3) | A3 | Unit tests cover clamping on replay, the simplest-value fill and overrun | Fri |
| A6 | Generators with edge bias (spec §2.4) | A5 | Per generator: bounds respected, simplest value correct, `bounds` text correct | Fri |
| A7 | `property`, `forAll1`–`forAll4`, `Settings`, env overrides, reproduce phase, human report (spec §2.1, §2.3, §3.3, §4.1) | A6 | A planted failing property fails with the spec §4.1 output. Passing properties print nothing. Long values and step lists are cut (spec §10.1). | Fri–Sat |
| A8 | Shrinker (spec §3.5) | A7 | The shrink targets in spec §8 pass | Sat |
| A9 | Reproduce strings, JSON records, tested wording (spec §4.2–§4.4) | A7 | Encode/decode is the identity. A string replays on Chrome. Golden JSON matches. | Sat |
| A10 | `assume`, `note`, `collect`, `classify`, `cover`, health checks, misuse errors (spec §3.4, §10.1) | A7 | Each health check and each misuse error in spec §10.1 has a golden test that shows the fix as code | Sun |
| A11 | Stateful testing (spec §2.5) | A8 | The `examples/cart` counter bug shrinks to the shortest sequence | Sun |
| A12 | Exhaust phase, representative sets, exhaustive wording (spec §3.6, §4.3) | A8, A9 | The exhaust tests in spec §8 pass. The cart property gets the exhaustive verdict. | Mon |
| A13 | `law1`–`law4` and top-level `assume` (spec §2.1) | A7 | A false law fails with "law returned false" and a shrunk counterexample | Mon |
| A14 | Stretch: stateful exhaustive (spec §3.6) | A11, A12 | The counter is searched exhaustively within 5 steps | Tue |
| A15 | Stretch: swarm testing (§5) | A11 | Each case disables a random subset of actions, and shrinking still works | Tue |
| A16 | READMEs, dartdoc, CHANGELOG | A13 | `dart doc` runs without warnings | Wed |
| A17 | One example file per pattern in `example/`, pulled into dartdoc with `{@example}`, and the record's JSON Schema (spec §10.1) | A13 | The examples run in CI. The golden records validate against the schema. | Tue |
| A18 | The two skills, with references, `skills_lint` and the example sync check in CI (spec §10.3) | A13 for the draft, A17 for the final | `skills_lint` passes. Draft by Mon for the first trial, final by Wed. | Mon–Wed |

### Stream B: deputy and the app (`deputy/`, `examples/cart/`), agent 2

| # | Ticket | Needs | Done when | Day |
|---|---|---|---|---|
| B1 | `CommandRunner`, `deputy.yaml`, `init`, Flutter detection, `--json` output and coded errors for every command (spec §6.1, §6.2, §10.2) | A1 | `deputy init` on a fresh package adds sheriff, and `pub get` resolves. Running it twice changes nothing. Without a terminal, nothing prompts. | Thu |
| B2 | `scan` (spec §6.3) | B1 | Fixture tests cover every pattern and reach tag, and `scan.json` matches schema 1 | Thu–Fri |
| B3 | `examples/cart`, with hand-written properties for each planted bug (spec §9) | A2 | It compiles against the stubs. Once A12 lands, each property fails with the expected counterexample. | Sat |
| B4 | Brief builder, API sheet, pattern catalogue, `tool/embed_assets.dart` (spec §6.4) | A2 | The brief for `lib/cart.dart` has all 8 sections | Sat |
| B5 | Adapters and guard (spec §6.5, §6.6) | B1 | A fake agent that edits `lib/` is undone, and deputy exits with 3 | Sat |
| B6 | `verify` without an agent and with rounds: tool runs, test-event parsing, `SHERIFF/1` extraction (spec §6.7) | B5; A9 for real records, mocked before that | Recorded event streams parse. The round limit exits with 2. `--json` output validates against its schema. | Sun |
| B7 | Triage, the property lock, `approve`, and the report (spec §6.7, §10.2) | B6 | Changing a failed property makes `verify` exit 3. `approve` refuses to run without a terminal. A fixed bug clears its lock entry. The report lists bugs with reproduce strings. | Sun–Mon |
| B8 | End-to-end test on `examples/cart`, plus one manual Claude Code run (spec §9) | B3, B7, A12 | Every planted bug is reported with the right counterexample | Mon |
| B9 | **App integration** | B8, the app named | The app's suite runs sheriff properties, and deputy's report for the app exists | Tue–Wed |
| B10 | deputy README, including every error code and exit code | B8 | It covers `init` to report on a sample package | Wed |
| B11 | `doctor` and `brief` (spec §10.2) | B4, B5 | `doctor` reports each failing check with a hint, and exits 4 on a blocking one | Mon |
| B12 | `init --skills`: install through `dart run skills@ get`, or fall back to copying (spec §10.3) | B1, A18 draft | In a Flutter app with sheriff as a git dev-dependency, the skills land in `.claude/skills/` and `.agents/skills/`. The README records which install path works. | Tue |

### Stream C: proofs (`deputy/lib/src/prove/`), stretch, needs a third agent

| # | Ticket | Needs | Done when | Day |
|---|---|---|---|---|
| C1 | Lean through `elan`, pinned toolchain, `proofs/` template (spec §7) | none | `lake build` succeeds on the template | Thu |
| C2 | Parser for the law subset, with diagnostics for unsupported code | none | Supported fixtures parse. Each unsupported construct is reported with its line. | Thu–Fri |
| C3 | Translator: prelude, `Statement`, `Check` and `Theorems` files | C2 | Golden Lean output for 5 laws, and it builds | Fri |
| C4 | Gate (spec §7) | C1, C3 | Each banned token, extra axiom, or edited `Generated/` file fails the gate | Sat |
| C5 | Model server, plus generated refinement and translation-check properties | C3, A7 | Refinement runs against a hand-written model, and catches a planted mismatch | Sun |
| C6 | `deputy prove`: agent rounds, assumption proposals, `deputy.lock` | C4, C5, B5 | A law with a hand-written proof gets through prove end to end | Mon |
| C7 | Discount demo, and `verify --proofs` | C6 | Definition-of-done item 9 | Tue |

### Shared

| # | Ticket | Needs | Done when | Day |
|---|---|---|---|---|
| S1 | Merge this plan (PR #3) | none | Merged | Wed 16 |
| S4 | Agent trial (spec §10.4): a first run with the draft skills, then the final run with Claude Code and Codex | B8, B11, B12, A18 | Results in `docs/trials/`. The Claude Code run passes. | Mon 21, Wed 23 |
| S2 | Release candidate: tag `v0.1.0-rc.1` | A16, B9, B10, S4 | Definition-of-done items 1 to 9 hold | Wed 23 |
| S3 | Release `v0.1.0` with GitHub release notes | S2 | The tag and release exist | Thu 24 |

## Checkpoints

- **CP1, Sat 19 evening.** A1 to A9 are merged. `property` finds and shrinks a planted bug on the
  VM and Chrome, and the reproduce string replays it.
- **CP2, Mon 21 evening.** A12, A13 and B8 are merged, and engine features freeze, except A14,
  A15 and fixes. The first agent trial (S4) has run, and its findings are filed as fixes. **Cut line for proofs:** if C3 and C4 aren't merged, stream C stops, and proofs
  move to after the deadline.
- **CP3, Wed 23 evening.** The final agent trial passes, S2 is tagged, and the integration (B9) is
  merged in the app's repo.

If a stream falls behind, drop work in this order:

1. stream C
2. A14 (stateful exhaustive)
3. A15 (swarm testing)
4. the Codex run in S4
5. triage in B7 (report the raw failures instead)
6. `cover` and `classify` from A10

Never drop shrinking, reproduce strings, the JSON records, the exhaust phase for functions, web CI,
the guard, the property lock, the fixed wording, the skills, or the Claude Code trial.

## Risks

| # | Risk | Mitigation |
|---|---|---|
| R1 | Stream A is the critical path and has no slack before Tuesday. The shrinker is the part most likely to overrun. | Follow Hypothesis's design, and its minimal reimplementation minithesis, instead of inventing one. Use the drop order. |
| R2 | dart2js ints are exact only to ±2^53. | Unbounded draws stay within ±2^53 on JS, and the report records the platform (spec §3.2, §11). |
| R3 | `flutter_test` pins `test_api` to one exact version (0.7.12 in the local Flutter SDK), and each `package:test` release pins its own (0.7.16 for the latest). A sheriff that depends on `package:test` may not resolve in a Flutter app. But `test_api`'s README says it isn't meant for direct use yet. | A4 tries `test_api: '>=0.7.0 <0.8.0'` first (D20), and falls back to `test: '>=1.25.0 <2.0.0'`. Whichever resolves next to `flutter_test` wins. |
| R4 | Agents may not write Lean proofs reliably, and Lean isn't installed on this machine yet. | Stream C is a stretch with a cut line (CP2). The demo law is small 64-bit arithmetic. |
| R5 | The target app isn't named yet. | Name it by Thursday, so B9 can start on time. |
| R6 | Two or three agents make many PRs, and the user is the only reviewer. | One ticket per PR, green CI first, and the other agent reviews before the user does. |
| R7 | The deadline falls on Christmas Eve. | Code freeze at noon on Thursday. The year-end goal leaves room for integration follow-ups up to Dec 31. |
| R8 | `flutter test` may not pass environment variables through to the test process. | sheriff also reads `--dart-define` values (spec §2.3), and A4 checks both. |
| R9 | `dart run skills@ get` may not find skills in a git dev-dependency. The `package:skills` docs don't say. | B12 tests it, and `init` falls back to copying the skill directories itself. |
| R10 | The agent trial could fail too late to fix. | A first trial runs Monday with the draft skills, which leaves two days for fixes. |

## Still needed from the user

- **The target app:** its repository, whether it's Dart or Flutter, and which logic to cover first.
  Needed Thursday.
- **A third agent for stream C:** yes or no.
- **Sign-off** on the proposed decisions D18 to D30 in §10.
