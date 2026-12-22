/// A first-in, first-out queue with a fixed capacity.
library;

/// A queue that holds at most [capacity] ints, oldest first.
class RingQueue {
  /// An empty queue that holds at most [capacity] values.
  ///
  /// Throws an [ArgumentError] when [capacity] is less than 1.
  RingQueue(this.capacity)
    : _slots = List.filled(capacity < 1 ? 1 : capacity, 0) {
    if (capacity < 1) throw ArgumentError.value(capacity, 'capacity');
  }

  /// The most values the queue holds at once.
  final int capacity;

  final List<int> _slots;
  int _head = 0;
  int _length = 0;

  /// How many values the queue holds.
  int get length => _length;

  /// Whether the queue holds no values.
  bool get isEmpty => _length == 0;

  /// Whether the queue holds [capacity] values.
  bool get isFull => _length == capacity;

  /// Adds [value] at the back. Returns false, and changes nothing, when the
  /// queue is full.
  bool add(int value) {
    if (isFull) return false;
    _slots[(_head + _length) % capacity] = value;
    _length++;
    return true;
  }

  /// Removes and returns the value at the front.
  ///
  /// Throws a [StateError] when the queue is empty.
  int removeFirst() {
    if (isEmpty) throw StateError('removeFirst on an empty queue');
    final value = _slots[_head];
    _head = _head + 1 < capacity - 1 ? _head + 1 : 0;
    _length--;
    return value;
  }

  /// The values from front to back.
  List<int> toList() => [
    for (var i = 0; i < _length; i++) _slots[(_head + i) % capacity],
  ];
}
