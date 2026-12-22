// Pattern: monotonicity, a relation between two calls.
//
// Use it when the docs, or common sense, say that more of one input never
// means less of the output: a wider column never needs more lines, a longer
// text never needs fewer, a higher setting never gives a lower result. Call
// the code twice, once with the larger input, and compare.
//
// It catches results that are wrong without being obviously wrong on their
// own: you can't tell how many lines a text should take, but you can tell it
// shouldn't take more at a wider width.
//
// Run it with `dart test example/monotonic.dart`.
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

// The code under test. In a real package it lives in lib/, and the test file
// imports it.

/// Breaks [text] into lines at spaces, each at most [width] characters long.
/// The words stay in order. A word longer than [width] gets a line of its
/// own.
///
/// [width] must be at least 1.
List<String> wrap(String text, int width) {
  if (width < 1) throw RangeError.range(width, 1, null, 'width');
  final lines = <String>[];
  var line = '';
  for (final word in text.split(' ').where((word) => word.isNotEmpty)) {
    if (line.isEmpty) {
      line = word;
    } else if (line.length + 1 + word.length <= width) {
      line = '$line $word';
    } else {
      lines.add(line);
      line = word;
    }
  }
  if (line.isNotEmpty) lines.add(line);
  return lines;
}

// Texts of up to 12 short words. Size: at small widths that is already many
// lines, which is all the laws need. Spaces only between words keeps the
// focus on widths; another property would check runs of spaces.
final texts = lists(
  strings(alphabet: 'abc', minLength: 1, maxLength: 8),
  maxLength: 12,
).map((words) => words.join(' '));

// The tests: one group per function under test.
void main() {
  group('wrap', () {
    // "width must be at least 1". Size: the upper bound gets structure, not
    // safety: past the longest text (12 words of 8, 107 characters) every
    // width gives one line, and the law has nothing left to compare.
    final widths = integers(min: 1, max: 120);

    property('a wider width never gives more lines', (t) {
      final text = t.draw(texts, label: 'text');
      final a = t.draw(widths, label: 'a');
      final b = t.draw(widths, label: 'b');
      // Order the two draws instead of adding to one: `width + extra` could
      // leave the documented range, and adding is arithmetic that can wrap.
      final (narrow, wide) = a <= b ? (a, b) : (b, a);
      expect(
        wrap(text, wide).length,
        lessThanOrEqualTo(wrap(text, narrow).length),
      );
    });

    property('more text never gives fewer lines', (t) {
      final text = t.draw(texts, label: 'text');
      final more = t.draw(texts, label: 'more');
      final width = t.draw(widths, label: 'width');
      expect(
        wrap('$text $more', width).length,
        greaterThanOrEqualTo(wrap(text, width).length),
      );
    });

    // Not this: expect(wrap(text, w).length, (text.length / w).ceil()). It
    // guesses a formula for the answer, which is both a copy of the work and
    // wrong (words don't split). The relation needs no formula.
  });
}
