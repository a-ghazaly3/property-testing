// What scan lists: public declarations only, no setters, no abstract or
// external members, and no toString, == or hashCode as members.

int publicFunction(int x) => _privateFunction(x);

int _privateFunction(int x) => x + 1;

class _Hidden {
  int visible() => 1;
}

int useHidden() => _Hidden().visible();

/// An interface with one concrete member.
abstract class Shape {
  int get sides;

  int doubled() => sides * 2;
}

class Temperature {
  Temperature(this._celsius);

  int _celsius;

  int get celsius => _celsius;

  set celsius(int value) => _celsius = value.clamp(-273, 1000);

  @override
  String toString() => '$_celsius°C';
}
