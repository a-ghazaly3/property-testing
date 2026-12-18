// Prepared property for lib/discount.dart. It fails on purpose, and its seed
// is pinned so it shrinks to the same counterexample on every run: see
// README.md.
import 'package:cart/discount.dart';
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  group('applyDiscount', () {
    // discount is drawn before subtotal: once a case reaches the smallest int
    // as subtotal, the shrinker brings discount down to 1 before it tries
    // subtotal. See README.md.
    forAll2(
      'a discount never raises the amount to pay',
      integers(min: 0),
      integers(),
      (discount, subtotal) {
        expect(applyDiscount(subtotal, discount), lessThanOrEqualTo(subtotal));
      },
      labels: ['discount', 'subtotal'],
      settings: const Settings(seed: 0x396),
    );
  });
}
