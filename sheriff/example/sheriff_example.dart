// Start here: one property that draws its input, and the typed shorthand for
// the simple case. The other files in this directory show one pattern each.
//
// Run it with `dart test example/sheriff_example.dart`.
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  group('List.reversed', () {
    property('reversing twice gives the list back', (t) {
      final xs = t.draw(lists(integers()), label: 'xs');
      expect(xs.reversed.toList().reversed.toList(), xs);
    });
  });

  group('int +', () {
    // Typed shorthand: one generator per input, and a label for each.
    forAll2('the order of the operands does not matter', integers(), integers(),
        (a, b) {
      expect(a + b, b + a);
    }, labels: ['a', 'b']);
  });
}
