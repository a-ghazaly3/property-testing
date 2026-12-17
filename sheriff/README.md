# sheriff

Property-based testing for Dart. You write the law, and sheriff checks the code
against it. A property earns one of three verdicts: **tested** (random cases),
**exhaustive** (every input within bounds) or **proven** (Lean-checked laws).

The public API (spec §2) is in place as documented stubs: every function and
class exists, but the bodies throw `UnimplementedError` until the engine lands in
later tickets of the [v0.1 plan](../docs/PLAN.md). [`docs/SPEC.md`](../docs/SPEC.md)
gives the API, and [`docs/DESIGN.md`](../docs/DESIGN.md) describes the design.
`test/api_shape_test.dart` checks that the signatures match the spec.

sheriff supports Dart 3.5 and later (D30). It isn't on pub.dev yet (D17).
