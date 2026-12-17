# sheriff

Property-based testing for Dart. You write the law, and sheriff checks the code
against it. A property earns one of three verdicts: **tested** (random cases),
**exhaustive** (every input within bounds) or **proven** (Lean-checked laws).

This package holds template code only. The public API comes in ticket A2 of the
[v0.1 plan](../docs/PLAN.md), and [`docs/DESIGN.md`](../docs/DESIGN.md) describes
the design.

sheriff supports Dart 3.5 and later (D30). It isn't on pub.dev yet (D17).
