// Exhaustive-ready (spec §6.3): every input is bool, an enum, int, String, a
// List or Set of those, or a record or final-field class built from them.

enum Suit { clubs, diamonds, hearts, spades }

/// A playing card: final fields of an int and an enum.
class Card {
  const Card(this.rank, this.suit);

  final int rank;
  final Suit suit;
}

/// A shape is one of two kinds, each built from ints.
sealed class Shape {
  const Shape();
}

class Circle extends Shape {
  const Circle(this.radius);

  final int radius;
}

class Square extends Shape {
  const Square(this.side);

  final int side;
}

bool isRed(Suit suit) => suit == Suit.hearts || suit == Suit.diamonds;

int handValue(List<Card> hand, {bool acesHigh = false}) =>
    hand.fold(0, (sum, card) => sum + card.rank);

String describe(({int count, String unit}) amount, Set<bool> flags) =>
    '${amount.count} ${amount.unit}';

int sides(Shape shape) => switch (shape) {
  Circle() => 0,
  Square() => 4,
};

/// A nullable int can be enumerated too: null, then the ints.
int orZero(int? value) => value ?? 0;
