# v0.1 plan

Status: draft, 2026-12-16. Deadline: **Thursday 2026-12-24**, code freeze at noon.

This plan cuts the design (`DESIGN.md`) down to what fits in eight days. The design stays the
source of truth for *what* sheriff and deputy are. This file says what ships first, who builds it,
and in what order. Every § number here refers to `DESIGN.md`. The decisions this plan relies on are
D15 to D20 in §10.

## Goal

A property-based testing solution that runs in a real app's test suite before the end of the year.
Lean proofs make it stronger, but they're an enhancement. If time runs short, they move to after
the deadline and nothing else does (D15).

## Scope

**Must ship (v0.1):**

| Area | What | Design |
|---|---|---|
| Setup | Rename packages to `sheriff` and `deputy`, CI on VM and Chrome, the 32-bit PRNG | M0, §3.2 |
| Engine | Choice sequence, spans, generators with edge bias, `property`, `forAll1`–`forAll4`, shrinker, failure report | M1, §3, §4 |
| Reproducibility | Seeds, `sheriff1:` reproduce strings, environment variables, JSON report | M2 (no failure database) |
| Insight | `assume`, `note`, `collect`, `classify`, `cover`, health checks | M3 (no `target`) |
| Stateful | Harness, behaviour, actions, invariants, pools | M4 |
| Exhaustive | Exhaust phase for functions, default bounds, unbounded-draw health check, verdicts and fixed wording in the report | M5, §3.5, §8.9 |
| Laws | `law1`–`law4` as an ordinary property API, so laws written now can be proven later | §8.1 |
| deputy | `scan`, `generate` (Claude Code and `print`), `verify` loop | M6, §7 |
| App integration | sheriff properties in the target app's test suite, written through deputy and triaged | none yet |

**Stretch, in this order:**

1. Stateful exhaustive: breadth-first search to `maxSteps`, with `mergeStates` (§3.5).
2. Swarm testing (§5).
3. One **proven** slice: `deputy prove` for laws over `int`, `bool` and enums on pure functions,
   with the translator, the gate and the refinement check (§8). The demo is the §8.4 discount
   law: the proof fails on overflow, sheriff reproduces the counterexample, the developer
   approves `assume(subtotal >= 0)`, and the law is proven.

**Not in v0.1:** `sheriff_flutter` (an add-on later, D16), the failure database, `target`, behaviour
proofs (M9), everything in M10, `bigInts`, the v1.x generators, and publishing to pub.dev (D17).

## Definition of done

v0.1 is done when all of these hold:

1. CI is green on `main`: `dart analyze`, `dart format`, and `dart test` on the VM and Chrome.
   A CI step fails if `sheriff/lib` imports `dart:io`.
2. A failing property prints the shrunk counterexample with labels and a reproduce string.
   Passing that string back replays the same failure on the VM and on Chrome.
3. `SHERIFF_REPORT=json` writes the report described in `docs/report.md`, with a verdict
   (`tested` or `exhaustive`) and the fixed wording from §8.9 for each property.
4. The §5 counter behaviour runs, and a planted bug in it shrinks to a short action sequence.
5. The §3.5 cart property gets the exhaustive verdict with its case count. An unbounded draw gets
   the health-check message that names the draw to bound.
6. `deputy scan`, `deputy generate --agent claude` and `--agent print`, and `deputy verify` work
   end to end on `examples/cart`. deputy rejects any agent change outside `test/`.
7. The target app's test suite contains sheriff properties that run with its other tests. deputy's
   report for the app lists what was generated and any bugs found. Bugs are reported to the owner,
   never "fixed" by weakening a property.
8. A `v0.1.0` tag and GitHub release exist, with READMEs, CHANGELOGs and an example per package.
   No text claims "bug-free", "verified" without saying what was checked, or a "percentage
   correct".

The proven slice, if it lands, adds a ninth: `deputy prove` gives the discount law the proven
verdict, and `deputy verify --proofs` reruns the gate and the refinement check without an agent.

## Day-1 contracts

The three streams (see Streams) work in parallel, so the interfaces between them are fixed first.
Stream A lands these in its first PR on Thursday, before noon:

1. **sheriff's public API** as Dart stubs: every public signature from §4, §5 and §8.1, with
   dartdoc, and bodies that throw `UnimplementedError`. deputy's brief and the agent's generated
   tests are written against these names.
2. **The JSON report** in `docs/report.md`: one entry per property with name, file, status,
   verdict, evidence (cases, seed, bounds, states merged), counterexample (labelled values),
   reproduce string and wording. deputy's `verify` parses it, so it gets a version field.
3. **The reproduce-string format** `sheriff1:`, a versioned encoding of the choice sequence.
4. **The v0.1 law subset** (Stream C only): the §8.1 body shape, over `int`, `bool` and enums
   (the first rows of §8.5).

Until stream A's real code lands, streams B and C build against the stubs and a hand-written
sample report.

## Streams

| Stream | Owns | Owner |
|---|---|---|
| **A: engine** | `sheriff/` | agent 1 |
| **B: deputy and the app** | `deputy/` except `deputy/lib/src/prove/`, `examples/cart/`, the integration in the app | agent 2 |
| **C: proofs (stretch)** | `deputy/lib/src/prove/`, the Lean project template | a third agent, if we add one |

Without a third agent, stream C starts only when the app integration is under way (Tuesday). That
leaves time for the translator and the gate, but not the refinement check, so no proven verdict
would ship.

Working rules:

- Small PRs off `origin/main`, merged at least once a day. CI must be green before review.
- Shared files (`docs/DESIGN.md`, the root `pubspec.yaml`, CI workflows) change in their own small
  PRs, so the streams don't conflict.
- The other agent reviews each PR before it goes to the user, to keep review load manageable.

## Schedule

The schedule assumes agents work through the weekend and PRs get reviewed every day.

| Day | A: engine | B: deputy and the app | C: proofs (stretch) |
|---|---|---|---|
| **Wed 16** | Plan agreed. PR #2 (names) merged. | | |
| **Thu 17** | M0: rename, CI, PRNG with golden vectors (same output on VM and Chrome). Day-1 contracts. Dependency smoke test in a Flutter app (R3). | deputy skeleton: `CommandRunner`, `deputy.yaml`, `init`. `scan` over `package:analyzer`. | Install Lean with `elan`. Lean project template. Parser for the law subset. |
| **Fri 18** | `TestCase`, choices, spans. Generators with edge bias. `property`, `forAll1`–`forAll4`. | `scan`: candidates, patterns, verdict tags, JSON and text output, fixture tests. | Translator: law to Lean theorem plus its `Bool` version, with golden tests. |
| **Sat 19** | Shrinker (all §3.4 passes). Failure report, reproduce strings, environment variables, JSON report. | Brief builder: API reference, pattern catalogue, conventions. `print` and Claude Code adapters. Diff guard. `examples/cart` with planted bugs. | Gate (§8.6): `lake build`, banned tokens, `#print axioms`, statement check, `deputy.lock`. |
| **Sun 20** | Stateful: harness, behaviour, actions, invariants, pools. `assume`, `note`, `collect`, `classify`, `cover`. Health checks. | `verify` loop (§7.3): format, analyze, test, send errors back for N rounds, triage. | Lean models built as one executable with JSON in and out. Refinement property and translation check. |
| **Mon 21** | Exhaustive for functions (§3.5): choice tree, budget, default bounds, health check. Verdicts and wording in the report. `law1`–`law4`. | End to end on `examples/cart`: `scan`, `generate`, `verify`. | `deputy prove`: the agent writes models and proofs, `lake build` errors go back to it, assumption proposals. |
| **Tue 22** | Stretch: stateful exhaustive. Fixes found by the integration. | **App integration**: add sheriff to the app, run deputy on its logic, triage. | Discount demo end to end. One law from the app, if it fits the subset. |
| **Wed 23** | Fixes. dartdoc API reference. READMEs, CHANGELOGs, examples. | App integration continues. deputy report for the app. | Past the cut line: polish. Otherwise write down what's left. |
| **Thu 24** | Release `v0.1.0` (tag and GitHub release). Fixes only, until noon. | | |

## Checkpoints

- **CP1, Sat 19 evening.** `property` finds and shrinks a planted bug on the VM and Chrome, the
  reproduce string replays it, and the JSON report matches `docs/report.md`.
- **CP2, Mon 21 evening.** Engine features freeze, except stateful exhaustive and fixes.
  `deputy generate` works end to end on `examples/cart`. **Cut line for proofs:** if the translator
  and the gate aren't passing their tests, stream C stops and proofs move to after the deadline.
- **CP3, Wed 23 evening.** Release candidate tagged. The integration is merged in the app's repo.

If a stream falls behind, drop work in this order: stream C, stateful exhaustive, swarm testing,
deputy's triage (report the raw failures instead), then `cover` and `classify`. Never drop:
shrinking, reproduce strings, the JSON report, exhaustive mode for functions, Chrome in CI, deputy's
`lib/` guard, or the fixed wording.

## Risks

| # | Risk | Mitigation |
|---|---|---|
| R1 | Stream A is the critical path and has no slack before Tuesday. The shrinker is the part most likely to overrun. | Follow Hypothesis's design and its minimal reimplementation, minithesis, instead of inventing one. Use the drop order under Checkpoints. |
| R2 | dart2js ints are doubles, exact only to ±2^53, while the VM and wasm have 64-bit ints. Unbounded `integers()` can't behave the same everywhere. | Settle on Thursday (§11). Proposal: on JS, unbounded draws stay within ±2^53, and the report records the platform. |
| R3 | `flutter_test` pins `test_api` to one exact version (0.7.12 in the local Flutter SDK), and each `package:test` release pins its own (0.7.16 for the latest). If sheriff depends on `package:test`, it may not resolve inside a Flutter app. | D20: sheriff depends on `test_api` (its `scaffolding.dart` exports `test` and `group`), `matcher` and `meta`, with wide ranges. A Thursday smoke test runs a sheriff property under `flutter test`. |
| R4 | Agents may not write Lean proofs reliably, and Lean isn't installed on this machine yet. | Stream C is a stretch with a cut line (CP2). The demo law is small 64-bit arithmetic. |
| R5 | The target app isn't named yet, so stream B can't scan it early. | Name it by Thursday. If it's a Flutter app, sheriff tests its logic under `flutter test`. Widget testing stays out (D16). |
| R6 | Two or three agents make many PRs, and the user is the only person reviewing them. | Small PRs, green CI first, and the other agent reviews each PR before the user does. |
| R7 | The deadline falls on Christmas Eve. | Code freeze at noon on Thursday. The year-end app goal leaves room for integration follow-ups up to Dec 31. |

## Still needed from the user

- **The target app**: its repository, whether it's Dart or Flutter, and which parts of its logic
  to cover first. Needed Thursday.
- **A third agent for stream C**: yes or no. Without one, v0.1 ships no proven verdict (see Streams).
- **Sign-off on D18 to D20** in §10.
