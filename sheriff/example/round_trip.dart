// Pattern: round trip.
//
// Use it when the code has two functions that undo each other: encode and
// decode, toJson and fromJson, format and parse. The law: decoding what you
// encoded gives back what you started with.
//
// It catches information the pair loses or garbles: an input the encoder
// writes in a form the decoder reads back differently. Broad random inputs
// rarely reach some shapes, here runs of ten or more, so a second property
// on a narrower slice reaches them, and when it fails, says which part broke.
//
// Run it with `dart test example/round_trip.dart`.
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

// The code under test. In a real package it lives in lib/, and the test file
// imports it.

/// Run-length encodes [text]: each run of one character becomes the run's
/// length and the character, so `'aaab'` becomes `'3a1b'`.
///
/// [text] must not contain digits: [decodeRuns] would read them as lengths.
String encodeRuns(String text) {
  final out = StringBuffer();
  var start = 0;
  while (start < text.length) {
    var end = start + 1;
    while (end < text.length && text[end] == text[start]) {
      end++;
    }
    out
      ..write(end - start)
      ..write(text[start]);
    start = end;
  }
  return out.toString();
}

/// Undoes [encodeRuns]: `'3a1b'` becomes `'aaab'`.
String decodeRuns(String encoded) => [
      for (final run in RegExp(r'(\d+)(\D)').allMatches(encoded))
        run[2]! * int.parse(run[1]!),
    ].join();

// The tests: one group per function under test.
void main() {
  group('encodeRuns and decodeRuns', () {
    // The doc rules out digits, so the alphabet has none. A small alphabet
    // makes runs of the same character common, which is what the code is
    // about.
    const letters = 'ab .é';

    property('decoding an encoded text gives the text back', (t) {
      // Size: 30 characters hold several runs of each letter. Longer texts
      // only repeat the same shapes.
      final text = t.draw(
        strings(alphabet: letters, maxLength: 30),
        label: 'text',
      );
      expect(decodeRuns(encodeRuns(text)), text);
    });

    // The narrower slice: one long run. Random texts seldom hold a run of 10
    // or more, so the property above rarely meets a two-digit length. This
    // one checks lengths alone: when it fails, the lengths are at fault, not
    // how the text was split into runs.
    property('decoding one encoded run gives the run back', (t) {
      final letter = t.draw(characters(alphabet: letters), label: 'letter');
      // Size: up to 1000 reaches lengths of one to four digits.
      final length = t.draw(integers(min: 1, max: 1000), label: 'length');
      final run = letter * length;
      expect(decodeRuns(encodeRuns(run)), run);
    });

    // Not this: expect(encodeRuns(text), myOwnRunLength(text)). A second copy
    // of the encoder agrees with the first, bugs and all, and checks nothing.
    // The round trip states what the pair promises without redoing its work.

    // The doc's own example pins the format the round trip can't see: a pair
    // that wrote '3a' as 'a3' would still round-trip.
    test('the documented example', () {
      expect(encodeRuns('aaab'), '3a1b');
      expect(decodeRuns('3a1b'), 'aaab');
    });
  });
}
