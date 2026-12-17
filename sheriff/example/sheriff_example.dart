// The sketch from design §4: one property that draws its input, and one
// typed shorthand. Run it with `dart test example/sheriff_example.dart`.
//
// The API is stubbed until the engine lands, so this compiles but doesn't
// run yet.
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  property('reverse twice is identity', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    expect(xs.reversed.toList().reversed.toList(), xs);
  });

  // Typed shorthand for the simple case.
  forAll2('addition commutes', integers(), integers(), (a, b) {
    expect(a + b, b + a);
  }, labels: ['a', 'b']);
}
