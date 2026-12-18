/// A counter for things that come and go, such as people in a room.
library;

/// A running count that goes up and down in steps.
///
/// A step larger than [maxStep] either way is ignored, so that one misread
/// from a sensor can't throw the count off.
class Counter {
  /// The largest change a single [add] makes, up or down.
  static const maxStep = 100;

  int _value = 0;

  /// The current count. A new counter starts at zero.
  int get value => _value;

  /// Changes the count by [by], which may be negative. A change larger than
  /// [maxStep] either way is ignored.
  void add(int by) {
    if (by > maxStep || by < -maxStep) return;
    _value += by;
  }

  /// Sets the count back to zero.
  void reset() => add(-_value);
}
