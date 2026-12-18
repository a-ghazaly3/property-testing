// Prepared property for lib/cart.dart. It fails on purpose, and its seed
// is pinned so it shrinks to the same counterexample on every run: see
// README.md.
import 'package:cart/cart.dart';
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

/// Carts of up to 3 lines, with prices from a small set that includes 0 and
/// quantities from 1 to 5. Every generator here is bounded, so the exhaust
/// phase (A12) can walk them all once it lands.
final carts = lists(
  tuples2(
    sampled([0, 1, 5, 99]),
    integers(min: 1, max: 5),
  ).map((line) => Item(line.$1, line.$2)),
  maxLength: 3,
).map(Cart.new);

void main() {
  group('applyPromo', () {
    property(
      'a promotion never raises the total above the subtotal',
      (t) {
        final cart = t.draw(carts, label: 'cart');
        final promo = t.draw(enums(Promo.values), label: 'promo');
        expect(applyPromo(cart, promo).total, lessThanOrEqualTo(cart.subtotal));
      },
      settings: const Settings(seed: 0x396),
    );
  });
}
