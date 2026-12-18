// Prepared property for lib/discount.dart. It fails on purpose, and its seed
// is pinned so it shrinks to the same counterexample on every run: see
// README.md.
import 'package:cart/discount.dart';
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  group('applyDiscount', () {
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
