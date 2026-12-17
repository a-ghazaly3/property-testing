// Tested only (spec §6.3): types that are neither enumerable nor in the
// proof subset, such as double, num, dynamic, Object, functions, DateTime,
// a class with a mutable field, or an abstract class.

double half(double x) => x / 2;

num twice(num x) => x * 2;

dynamic identity(dynamic x) => x;

String show(Object value) => '$value';

int applyTwice(int Function(int) f, int x) => f(f(x));

int year(DateTime date) => date.year;

/// A box whose value can change.
class Box {
  Box(this.value);

  int value;
}

int unbox(Box box) => box.value;

abstract class Animal {
  String get sound;
}

String speak(Animal animal) => animal.sound;
