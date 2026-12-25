// Copied into a throwaway Flutter app by tool/flutter_compat.sh (ticket A4,
// spec §5). Every test here passes, so `flutter test` prints no sheriff output
// for this file.
//
// It imports what a widget test file in an app imports. Flutter's widgets
// library also exports a class named `Action`, so the import hides it, or
// sheriff's `Action` is ambiguous.
import 'package:flutter/material.dart' hide Action;
import 'package:flutter_test/flutter_test.dart';
import 'package:sheriff/sheriff.dart';

void main() {
  property('reverse twice is identity', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    expect(xs.reversed.toList().reversed.toList(), xs);
  });

  forAll2('addition commutes', integers(), integers(), (a, b) {
    expect(a + b, b + a);
  });

  group('in a group', () {
    property('an async body is awaited', (t) async {
      final n = t.draw(integers(min: 0, max: 5), label: 'n');
      await Future<void>.delayed(Duration.zero);
      expect(n, inInclusiveRange(0, 5));
    });
  });

  stateful('counter matches its model', CounterBehaviour());

  testWidgets('a widget test runs next to the properties', (tester) async {
    await tester.pumpWidget(
      const Directionality(textDirection: TextDirection.ltr, child: Text('ok')),
    );
    expect(find.text('ok'), findsOneWidget);
  });

  // checkProperty runs a property inside testWidgets, with the tester.
  testWidgets('a property inside a widget test', (tester) async {
    await checkProperty('the text shows what was drawn', (t) async {
      final word = t.draw(strings(alphabet: Alphabet.letters, minLength: 1),
          label: 'word');
      await tester.pumpWidget(
        Directionality(textDirection: TextDirection.ltr, child: Text(word)),
      );
      expect(find.text(word), findsOneWidget);
    });
  });
}

class Counter {
  int value = 0;
  void add(int by) => value += by;
  void reset() => value = 0;
}

class CounterModel {
  int value = 0;
}

final class CounterBehaviour extends Behaviour<CounterModel, Counter> {
  @override
  Harness<Counter> get harness => Harness(create: () async => Counter());

  @override
  CounterModel initial() => CounterModel();

  @override
  List<Action<CounterModel, Counter>> get actions => [
        action('add',
            args: (t) => t.draw(integers(min: 1, max: 10), label: 'by'),
            run: (sut, by) => sut.add(by),
            update: (model, by) => model.value += by),
        action('reset',
            run: (sut, _) => sut.reset(),
            update: (model, _) => model.value = 0),
      ];

  @override
  List<Invariant<CounterModel, Counter>> get properties => [
        Invariant('value matches model',
            (model, sut) => expect(sut.value, model.value)),
      ];
}
