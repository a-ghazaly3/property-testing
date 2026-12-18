/// Discounts on an order.
library;

/// The amount left to pay after taking [discount] off [subtotal].
///
/// Amounts are whole numbers in the smallest unit of the currency, such as
/// cents. A [subtotal] can be negative, for an order already in credit. A
/// [discount] of zero or less leaves the [subtotal] as it is. A
/// [discount] larger than the [subtotal] leaves a negative amount: credit the
/// shop owes the customer.
int applyDiscount(int subtotal, int discount) {
  if (discount <= 0) return subtotal;
  return subtotal - discount;
}
