// Prepared property for lib/codec.dart. It fails on purpose, and its seed
// is pinned so it shrinks to the same counterexample on every run: see
// README.md.
import 'package:cart/codec.dart';
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  group('encode and decode', () {
    forAll1(
      'decode undoes encode',
      lists(integers()),
      (xs) {
        expect(decode(encode(xs)), xs);
      },
      labels: ['xs'],
      settings: const Settings(seed: 0x396),
    );
  });
}
