/// Carts, and the promotions a shopper can apply at checkout.
///
/// Amounts are whole numbers in the smallest unit of the currency, such as
/// cents.
library;

import 'discount.dart';

/// A promotion code entered at checkout.
enum Promo {
  /// No promotion.
  none,

  /// 10 off an order with a subtotal of at least 50.
  tenOff,

  /// Half off the whole order, with the discount rounded down.
  halfPrice,
}

/// The lowest a promotion can bring the total of an order down to.
const minimumCharge = 5;

/// One line in a cart: a unit [price] and a [quantity].
final class Item {
  /// A line of [quantity] items at [price] each.
  const Item(this.price, this.quantity);

  /// The price of one item.
  final int price;

  /// How many of the item are in the cart.
  final int quantity;

  /// The price of the whole line.
  int get total => price * quantity;

  @override
  String toString() => 'Item($price, $quantity)';
}

/// The lines in a shopper's cart.
final class Cart {
  /// A cart holding [items].
  const Cart(this.items);

  /// The lines in the cart, in the order they were added.
  final List<Item> items;

  /// Whether the cart has no lines.
  bool get isEmpty => items.isEmpty;

  /// The sum of every line's total, before any promotion.
  int get subtotal => items.fold(0, (sum, item) => sum + item.total);

  @override
  String toString() => 'Cart($items)';
}

/// What the shopper pays for a cart, and how that was worked out.
final class Receipt {
  /// A receipt for [subtotal], less [discount], coming to [total].
  const Receipt({
    required this.subtotal,
    required this.discount,
    required this.total,
  });

  /// The cart's subtotal.
  final int subtotal;

  /// How much came off the [subtotal].
  final int discount;

  /// The amount to pay.
  final int total;

  @override
  String toString() =>
      'Receipt(subtotal: $subtotal, discount: $discount, total: $total)';
}

/// Works out what the shopper pays for [cart] with [promo].
///
/// The promotion's discount comes off the subtotal, but it can't take the
/// total of a cart with items in it below [minimumCharge].
Receipt applyPromo(Cart cart, Promo promo) {
  final subtotal = cart.subtotal;
  final discount = switch (promo) {
    Promo.none => 0,
    Promo.tenOff => subtotal >= 50 ? 10 : 0,
    Promo.halfPrice => subtotal ~/ 2,
  };
  var total = applyDiscount(subtotal, discount);
  if (!cart.isEmpty && total < minimumCharge) {
    total = minimumCharge;
  }
  return Receipt(subtotal: subtotal, discount: subtotal - total, total: total);
}
