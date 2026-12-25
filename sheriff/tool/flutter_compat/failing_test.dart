// Copied into a throwaway Flutter app by tool/flutter_compat.sh (ticket A4,
// spec §5). Every property fails on purpose, and the script checks that the
// failure reports are shrunk and carry a reproduce string under
// `flutter test`.
import 'package:flutter/widgets.dart' hide Action;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheriff/sheriff.dart';

void main() {
  // Shrinks to the smallest failing input, 100.
  forAll1('every int is below 100', integers(), (x) {
    expect(x, lessThan(100));
  }, labels: ['x']);

  // A reset after the counter passes 100 is ignored. Eleven adds are the
  // fewest that pass 100, so the shortest failing sequence has twelve steps.
  stateful('counter with a buggy reset', BuggyCounterBehaviour());

  // A widget-bound property shrinks too: to the shortest word that overflows,
  // 'aaaaaaaaaa'.
  testWidgets('a failing property inside a widget test', (tester) async {
    await checkProperty('words fit in nine characters', (t) async {
      final word = t.draw(strings(alphabet: 'ab'), label: 'word');
      await tester.pumpWidget(
        Directionality(textDirection: TextDirection.ltr, child: Text(word)),
      );
      final shown = tester.widget<Text>(find.byType(Text)).data!;
      expect(shown.length, lessThan(10));
    });
  });
}

class BuggyCounter {
  int value = 0;
  void add(int by) => value += by;
  void reset() {
    if (value <= 100) value = 0;
  }
}

class CounterModel {
  int value = 0;
}

final class BuggyCounterBehaviour
    extends Behaviour<CounterModel, BuggyCounter> {
  @override
  Harness<BuggyCounter> get harness => Harness(create: BuggyCounter.new);

  @override
  CounterModel initial() => CounterModel();

  @override
  List<Action<CounterModel, BuggyCounter>> get actions => [
        action('add',
            args: (t) => t.draw(integers(min: 1, max: 10), label: 'by'),
            run: (sut, by) => sut.add(by),
            update: (model, by) => model.value += by),
        action('reset',
            run: (sut, _) => sut.reset(),
            update: (model, _) => model.value = 0),
      ];

  @override
  List<Invariant<CounterModel, BuggyCounter>> get properties => [
        Invariant('value matches model',
            (model, sut) => expect(sut.value, model.value)),
      ];
}
