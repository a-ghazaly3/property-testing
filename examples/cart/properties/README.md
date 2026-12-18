# Prepared properties (spoiler)

**This file says where the planted bugs in `lib/` are.** Don't give it, or anything in this
folder, to an agent you are testing. The agent trial (spec §10.4) starts from a copy of
`examples/cart` without `test/` and without `properties/`.

These are hand-written sheriff properties, one file per file in `lib/`. Each one finds the bug
planted in its file, so it fails on purpose. That's why they live here and not in `test/`: CI's vm
job runs plain `dart test` in `examples/cart`, which loads only `test/`.

## The bugs, and what each property reports

| File | Planted bug | Property | Shrunk counterexample |
|---|---|---|---|
| `counter_test.dart` | `reset` is ignored once the count is more than 100 away from zero | stateful, `Counter add and reset match a plain running sum` | `add(by: 1)`, ten `add(by: 10)`, `reset()`, then `invariant 'count matches model' failed after step 12` |
| `codec_test.dart` | negative numbers don't round-trip | `forAll1`, `encode and decode decode undoes encode` | `xs = [-1]` (decodes to `[0]`) |
| `discount_test.dart` | overflow at the smallest `int` (design §8.4) | `forAll2`, `applyDiscount a discount never raises the amount to pay` | `discount = 1`, `subtotal = -9223372036854775808` (the result wraps to the largest `int`) |
| `cart_test.dart` | a minimum charge of 5 even when it raises the total | `property`, `applyPromo a promotion never raises the total above the subtotal` | `cart = Cart([Item(0, 1)])`, `promo = Promo.none` (total 5, subtotal 0) |

The cart bug is built for the exhaust phase (A12, stretch). v0.1 doesn't require random cases to
find it, but with these bounds they do.

How each bug works:

- **counter:** `reset()` calls `add(-value)`, and `add` ignores a step larger than
  `Counter.maxStep` (100) either way. The fix is to set the value to zero directly.
- **codec:** `encode` zigzag-maps each value, and `decode` shifts it back with `n >>> 1` but never
  restores the sign. It should be `(n >>> 1) ^ -(n & 1)`. Every negative `v` decodes as `-v - 1`.
- **discount:** `subtotal - discount` wraps around when the true result is below the smallest
  `int`. The fix is to reject or clamp such inputs, or to prove the law with
  `assume(subtotal >= 0)` (design §8.4).
- **cart:** `applyPromo` raises any non-empty cart's total to `minimumCharge`, even when the
  subtotal was already below it and no promotion lowered it. The floor should be
  `min(minimumCharge, subtotal)`.

## Running them

From `examples/cart`:

```sh
dart test properties                                        # fails, exit code 1
SHERIFF_REPORT=json dart test --reporter json properties    # one SHERIFF/1 record per property
```

`test/prepared_properties_test.dart` runs each file this way in CI and checks every record against
the table above, so a change to sheriff that changes a counterexample shows up there.

**Seeds.** Each property pins `Settings(seed: 0x396)`, so it shrinks to the same counterexample on
every run. `SHERIFF_SEED` and `SHERIFF_RUNS` in the environment override the pin, so leave them
unset. Without the pin:

- the counter and the cart shrink to the results above from every seed tried (200);
- the codec gives `[-1]` from every seed tried (300) once PR #22 is in. Before it, about 4% of
  seeds gave `[-9223372036854775808]`, because the shrinker couldn't minimise an integer that
  started at the smallest `int`;
- the discount overflow is found within 100 cases on about 98% of seeds, but the shrinker moves one
  input at a time, so it can stop at another overflowing pair, such as `discount = 2`,
  `subtotal = -9223372036854775807`. That's why `discount` is drawn before `subtotal`: once a case
  with the smallest `int` is found, `discount` shrinks to 1 before `subtotal` is tried.

Seed `0x396` was chosen because, before any shrinking, it already finds `[-1]`, the smallest-`int`
subtotal and `Cart([Item(0, 1)])`. The pinned results therefore hold even after the shrinker
improves. It also means the codec and cart checks don't exercise the shrinker (0 shrinks); the
counter and discount checks do.

The pinned results also depend on each property's description and generators: sheriff seeds the
PRNG from the seed and the description, so renaming a property or changing a generator can change
its counterexample.

**Don't copy these into sheriff.** sheriff's `lib/` (its dartdoc), `example/` and skills are on the
trial agent's disk, so a property from here placed there would give the bug away.

## deputy's end-to-end test (B8)

In place of a live agent, the test uses the `custom` adapter with a command that copies
`properties/*_test.dart` into `test/sheriff/` (spec §6.2, §9). The files import only
`package:cart`, `package:sheriff` and `package:test`, so they work unchanged from there.
