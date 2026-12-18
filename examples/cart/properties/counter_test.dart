// Prepared property for lib/counter.dart. It fails on purpose, and its seed
// is pinned so it shrinks to the same counterexample on every run: see
// README.md.
import 'package:cart/counter.dart';
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

/// What a [Counter] should hold: the plain sum of its steps since the last
/// reset.
final class CounterModel {
  int value = 0;
}

final class CounterBehaviour extends Behaviour<CounterModel, Counter> {
  @override
  Harness<Counter> get harness => Harness(create: Counter.new);

  @override
  CounterModel initial() => CounterModel();

  @override
  List<Action<CounterModel, Counter>> get actions => [
    action(
      'add',
      args: (t) => t.draw(integers(min: 1, max: 10), label: 'by'),
      run: (sut, by) => sut.add(by),
      update: (model, by) => model.value += by,
    ),
    action(
      'reset',
      run: (sut, _) => sut.reset(),
      update: (model, _) => model.value = 0,
    ),
  ];

  @override
  List<Invariant<CounterModel, Counter>> get properties => [
    Invariant(
      'count matches model',
      (model, sut) => expect(sut.value, model.value),
    ),
  ];
}

void main() {
  group('Counter', () {
    stateful(
      'add and reset match a plain running sum',
      CounterBehaviour(),
      settings: const Settings(seed: 0x396),
    );
  });
}
