// A realistic file: the cart from design §3.5.

/// A promotion code.
enum Promo { none, tenPercent, freeShipping }

/// One line in a cart: a price in cents and a quantity.
class Item {
  const Item(this.price, this.quantity);

  final int price;
  final int quantity;
}

/// The items in a cart.
class Cart {
  const Cart(this.items);

  final List<Item> items;

  /// The sum of price × quantity, in cents.
  int get subtotal =>
      items.fold(0, (sum, item) => sum + item.price * item.quantity);
}

/// The result of applying a promotion.
class Priced {
  const Priced(this.total, this.shipping);

  final int total;
  final int shipping;
}

/// Applies [promo] to [cart].
Priced applyPromo(Cart cart, Promo promo) {
  final subtotal = cart.subtotal;
  return switch (promo) {
    Promo.none => Priced(subtotal, 499),
    Promo.tenPercent => Priced(subtotal - subtotal ~/ 10, 499),
    Promo.freeShipping => Priced(subtotal, 0),
  };
}

/// A cart being filled in, with a running count of changes.
class CartBuilder {
  final List<Item> _items = [];
  int changes = 0;

  void add(Item item) {
    _items.add(item);
    changes++;
  }

  void removeAt(int index) {
    _items.removeAt(index);
    changes++;
  }

  void clear() {
    _items.clear();
    changes++;
  }

  Cart build() => Cart(List.unmodifiable(_items));
}
