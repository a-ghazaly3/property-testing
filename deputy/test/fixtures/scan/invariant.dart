// Invariant (spec §6.3): every other pure function.

/// Clamps a percentage to 0–100.
int clampPercent(int percent) => percent.clamp(0, 100);

/// Whether a word reads the same backwards.
bool isPalindrome(String word) => word == word.split('').reversed.join();

/// A rectangle.
class Rect {
  const Rect(this.width, this.height);

  final int width;
  final int height;

  int get area => width * height;

  static Rect square(int side) => Rect(side, side);
}
