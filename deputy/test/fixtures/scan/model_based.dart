// Model-based (spec §6.3): a class with mutable fields and at least two
// public methods that change them.

/// Counts up, and resets to zero.
class Counter {
  int _count = 0;

  /// The current count.
  int get value => _count;

  void add(int by) => _count += by;

  void reset() => _resetTo(0);

  void _resetTo(int value) => _count = value;
}

/// A stack of numbers, kept in a final list that its methods change.
class Stack {
  final List<int> _items = [];

  bool get isEmpty => _items.isEmpty;

  void push(int value) => _items.add(value);

  int pop() => _items.removeLast();
}

/// A bank account with a balance in a `double`, so its actions can't be
/// enumerated.
class Account {
  double balance = 0;

  void deposit(double amount) => balance += amount;

  void withdraw(double amount) => balance -= amount;
}

/// Only one method changes it, so it's not model-based.
class Toggle {
  bool on = false;

  void flip() => on = !on;
}
