# sheriff

Property-based testing for Dart. You write the law, and sheriff checks the code
against it.

What works today: `property` and `forAll1`–`forAll4`, the generators of spec §2.4,
stateful testing with `stateful`, `Behaviour`, `Harness`, `action`, `Invariant`
and `Pool` (spec §2.5), shrinking, reproduce strings, `SHERIFF_REPORT=json`
records, and the filter and too-large health checks. A property that passes gets
the **tested** verdict.

The rest of spec §2 isn't exported until the ticket that builds it lands (D33):
`note`, `collect`, `classify` and `cover` (A10), exhaustive mode and its verdict
(A12), `law1`–`law4` with the top-level `assume` (A13), and stateful exhaustive
(A14).
See the [v0.1 plan](../docs/PLAN.md). [`docs/SPEC.md`](../docs/SPEC.md) gives the
API, and [`docs/DESIGN.md`](../docs/DESIGN.md) describes the design.

`test/api_shape_test.dart` checks that the exported signatures match the spec, and
`test/api_shape_pending_test.dart` keeps the shapes of the rest until they're
exported.

sheriff supports Dart 3.5 and later (D30). It isn't on pub.dev yet (D17).
