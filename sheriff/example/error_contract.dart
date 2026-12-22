// Pattern: error contract.
//
// Use it when the docs say what happens on bad input: "throws a
// FormatException", "throws an ArgumentError if width < 1". Generate inputs
// that break the documented rule, and check that exactly that error comes
// out. Check the valid side too: valid input never throws.
//
// It catches bad input that slips through (a wrong value instead of an
// error) and the wrong kind of error (a RangeError from a substring where the
// docs promise a FormatException).
//
// Run it with `dart test example/error_contract.dart`.
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

// The code under test. In a real package it lives in lib/, and the test file
// imports it.

/// A colour as red, green and blue channels, each 0 to 255.
final class Rgb {
  /// A colour with the given channels.
  const Rgb(this.red, this.green, this.blue);

  /// Parses `#rrggbb`: a `#` and six hex digits, in either case.
  ///
  /// Throws a [FormatException] for anything else.
  factory Rgb.parse(String source) {
    if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(source)) {
      throw FormatException('Expected #rrggbb', source);
    }
    int channel(int at) => int.parse(source.substring(at, at + 2), radix: 16);
    return Rgb(channel(1), channel(3), channel(5));
  }

  /// The red channel.
  final int red;

  /// The green channel.
  final int green;

  /// The blue channel.
  final int blue;
}

const hexDigits = '0123456789abcdefABCDEF';

// Characters that aren't hex digits. '+' and '-' are here on purpose:
// int.parse('+f', radix: 16) is 15, so a parser that only calls int.parse
// accepts them.
const notHex = 'gGzZ+- .#x';

// The tests: one group per declaration under test.
void main() {
  group('Rgb.parse', () {
    // The valid side, as an inverse: format three channels, parse them back.
    // `returnsNormally` alone would pass a parser that always returned black.
    property('parsing a formatted colour gives its channels back', (t) {
      // "each 0 to 255"
      final red = t.draw(integers(min: 0, max: 255), label: 'red');
      final green = t.draw(integers(min: 0, max: 255), label: 'green');
      final blue = t.draw(integers(min: 0, max: 255), label: 'blue');
      final upper = t.draw(booleans(), label: 'upper'); // "in either case"
      String hex(int channel) => channel.toRadixString(16).padLeft(2, '0');
      final digits = '${hex(red)}${hex(green)}${hex(blue)}';
      final colour = Rgb.parse('#${upper ? digits.toUpperCase() : digits}');
      expect([colour.red, colour.green, colour.blue], [red, green, blue]);
    });

    property('the wrong number of digits throws a FormatException', (t) {
      // Two bounded generators instead of `where((s) => s.length != 6)`.
      // The simplest branch (too short) comes first. Size: up to 12 digits,
      // twice the right length, is enough to show any length check.
      final digits = t.draw(
        oneOf([
          strings(alphabet: hexDigits, maxLength: 5),
          strings(alphabet: hexDigits, minLength: 7, maxLength: 12),
        ]),
        label: 'digits',
      );
      expect(() => Rgb.parse('#$digits'), throwsA(isA<FormatException>()));
    });

    property('a character that is not a hex digit throws a FormatException', (
      t,
    ) {
      final digits = t.draw(
        strings(alphabet: hexDigits, minLength: 6, maxLength: 6),
        label: 'digits',
      );
      final at = t.draw(integers(min: 0, max: 5), label: 'at');
      final bad = t.draw(characters(alphabet: notHex), label: 'bad');
      final source = '#${digits.replaceRange(at, at + 1, bad)}';
      t.note('source = $source');
      expect(() => Rgb.parse(source), throwsA(isA<FormatException>()));
    });

    // Seven digits and no #: the length is right, so only the missing # is
    // wrong, and the property checks that the parser looks for it.
    forAll1(
      'a digit instead of the # throws a FormatException',
      strings(alphabet: hexDigits, minLength: 7, maxLength: 7),
      (digits) {
        expect(() => Rgb.parse(digits), throwsA(isA<FormatException>()));
      },
      labels: ['digits'],
    );

    // Not this: throwsA(anything), or throwsException. Both also pass when
    // the code throws a RangeError or a TypeError by accident. Name the
    // exception the docs name.
  });
}
