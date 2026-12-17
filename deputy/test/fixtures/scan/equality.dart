// Equality laws (spec §6.3): overrides == and hashCode. Overriding == alone
// is flagged too, since equal values may then hash differently.

/// An amount of money in cents.
class Money {
  const Money(this.cents);

  final int cents;

  @override
  bool operator ==(Object other) => other is Money && other.cents == cents;

  @override
  int get hashCode => cents.hashCode;
}

/// Overrides == but not hashCode.
class Label {
  const Label(this.text);

  final String text;

  @override
  // ignore: hash_and_equals
  bool operator ==(Object other) => other is Label && other.text == text;
}
