import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  property('addition commutes', (t) {
    final a = t.draw(integers(min: -20, max: 20), label: 'a');
    final b = t.draw(integers(min: -20, max: 20), label: 'b');
    expect(a + b, b + a);
  }, settings: const Settings(seed: 1, runs: 20));

  forAll2(
    'addition still commutes',
    integers(min: -5, max: 5),
    integers(min: -5, max: 5),
    (a, b) {
      expect(a + b, b + a);
    },
    labels: ['a', 'b'],
    settings: const Settings(seed: 2, runs: 10),
  );

  forAll1('an async body is awaited', just(1), (n) async {
    await Future<void>.value();
    expect(n, 1);
  }, settings: const Settings(seed: 1, runs: 3));

  group('inside a group', () {
    property('a grouped property runs', (t) {
      expect(t.draw(just(true), label: 'ok'), isTrue);
    }, settings: const Settings(seed: 1, runs: 2));
  });

  property('this body does not run', (t) {
    throw StateError('ran');
  }, skip: true);
}
