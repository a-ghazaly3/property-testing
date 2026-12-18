// The API-shape test for the parts of spec §2 that sheriff doesn't export yet
// (D33). They live in lib/src as stubs, or are recorded but not reported, and
// join package:sheriff with the ticket that builds them:
//
// - A10: `note`, `collect`, `classify` and `cover` on TestCase. They are
//   checked here on ConcreteTestCase, which records them today.
// - A11: `stateful`, `action`, Action, Behaviour, Harness, Invariant, Pool,
//   and `Settings.maxSteps`.
// - A12: Exhaustive, the `exhaustive:` argument of `property` and
//   `forAll1`–`forAll4`, and `Phase.exhaust`.
// - A13: `law1`–`law4` and the top-level `assume`.
//
// When a ticket exports its names, it moves their checks to
// api_shape_test.dart, which sees only package:sheriff's exports. Checks for
// a name that isn't in lib/src at all (`Settings.maxSteps`, `Phase.exhaust`,
// the `exhaustive:` argument of `property` and `forAll`) come back with that
// ticket too. Spec §2 still gives their shapes.
//
// Compiling this file is the check, as in api_shape_test.dart.
import 'dart:async';

import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/api/property.dart'
    show assume, law1, law2, law3, law4;
import 'package:sheriff/src/api/settings.dart' show Exhaustive;
import 'package:sheriff/src/core/case.dart' show ConcreteTestCase;
import 'package:sheriff/src/stateful/action.dart' show Action, action;
import 'package:sheriff/src/stateful/behaviour.dart'
    show Behaviour, Harness, Invariant;
import 'package:sheriff/src/stateful/pool.dart' show Pool;
import 'package:sheriff/src/stateful/stateful.dart' show stateful;
import 'package:test/test.dart';

import 'api_shape_test.dart' show ExactType, Item, Promo, expectType;

void main() {
  test('the API that is not exported yet keeps the shapes the spec gives', () {
    // Never called. Compiling them is what this test checks.
    expect(shapes, hasLength(7));
  });
}

/// Every shape check in this file.
const shapes = <void Function()>[
  exactSignatures,
  lawForms,
  testCaseForms,
  designSection5,
  poolForms,
  designSection8,
  docExamples,
];

// ---------------------------------------------------------------------------
// Spec §2: the exact signature of every function, constructor and member
// that isn't exported yet.
// ---------------------------------------------------------------------------

/// `law1` (spec §2.1).
typedef Law1Signature = void Function<A>(
    String description, Generator<A> a, bool Function(A a) body,
    {List<String>? labels,
    Settings? settings,
    Exhaustive? exhaustive,
    String? reproduce,
    String? testOn,
    Timeout? timeout,
    Object? skip,
    Object? tags,
    Map<String, dynamic>? onPlatform});

/// `law2` (spec §2.1).
typedef Law2Signature = void Function<A, B>(String description, Generator<A> a,
    Generator<B> b, bool Function(A a, B b) body,
    {List<String>? labels,
    Settings? settings,
    Exhaustive? exhaustive,
    String? reproduce,
    String? testOn,
    Timeout? timeout,
    Object? skip,
    Object? tags,
    Map<String, dynamic>? onPlatform});

/// `law3` (spec §2.1).
typedef Law3Signature = void Function<A, B, C>(String description,
    Generator<A> a, Generator<B> b, Generator<C> c, bool Function(A, B, C) body,
    {List<String>? labels,
    Settings? settings,
    Exhaustive? exhaustive,
    String? reproduce,
    String? testOn,
    Timeout? timeout,
    Object? skip,
    Object? tags,
    Map<String, dynamic>? onPlatform});

/// `law4` (spec §2.1).
typedef Law4Signature = void Function<A, B, C, D>(
    String description,
    Generator<A> a,
    Generator<B> b,
    Generator<C> c,
    Generator<D> d,
    bool Function(A a, B b, C c, D d) body,
    {List<String>? labels,
    Settings? settings,
    Exhaustive? exhaustive,
    String? reproduce,
    String? testOn,
    Timeout? timeout,
    Object? skip,
    Object? tags,
    Map<String, dynamic>? onPlatform});

/// `stateful` (spec §2.5).
typedef StatefulSignature = void Function<M, S>(
    String description, Behaviour<M, S> behaviour,
    {Settings? settings,
    Exhaustive? exhaustive,
    String? reproduce,
    String? testOn,
    Timeout? timeout,
    Object? skip,
    Object? tags,
    Map<String, dynamic>? onPlatform});

/// `action` (spec §2.5).
typedef ActionSignature = Action<M, S> Function<M, S, A>(
  String name, {
  bool Function(M model)? precondition,
  A Function(TestCase t)? args,
  required FutureOr<Object?> Function(S sut, A args) run,
  void Function(M model, A args)? update,
  void Function(M model, A args, Object? result)? postcondition,
});

/// Pins every signature in spec §2 that isn't exported yet.
void exactSignatures() {
  // §2.1 Laws and the top-level assume (A13).
  expectType<Law1Signature>(law1.exactType);
  expectType<Law2Signature>(law2.exactType);
  expectType<Law3Signature>(law3.exactType);
  expectType<Law4Signature>(law4.exactType);
  expectType<void Function(bool condition)>(assume.exactType);

  // §2.2 The TestCase members A10 exports.
  final ConcreteTestCase t = _unreachable();
  expectType<void Function(String message)>(t.note.exactType);
  expectType<void Function(Object? value, {String label})>(t.collect.exactType);
  expectType<void Function(bool condition, String label)>(t.classify.exactType);
  expectType<void Function(double percent, bool condition, String label)>(
      t.cover.exactType);

  // §2.3 Exhaustive (A12).
  expectType<Exhaustive Function({int budget, int maxSteps, bool mergeStates})>(
      Exhaustive.new.exactType);
  const exhaustive = Exhaustive();
  expectType<int>(exhaustive.budget.exactType);
  expectType<int>(exhaustive.maxSteps.exactType);
  expectType<bool>(exhaustive.mergeStates.exactType);

  // §2.5 Stateful testing (A11).
  final Behaviour<CounterModel, Counter> behaviour = _unreachable();
  expectType<Harness<Counter>>(behaviour.harness.exactType);
  expectType<CounterModel Function()>(behaviour.initial.exactType);
  expectType<List<Action<CounterModel, Counter>>>(behaviour.actions.exactType);
  expectType<List<Invariant<CounterModel, Counter>>>(
      behaviour.properties.exactType);
  expectType<List<Pool<Object?>>>(behaviour.pools.exactType);

  expectType<
      Harness<S> Function<S>(
          {required FutureOr<S> Function() create,
          FutureOr<void> Function(S sut)? dispose})>(Harness.new.exactType);
  final Harness<Counter> harness = _unreachable();
  expectType<FutureOr<Counter> Function()>(harness.create.exactType);
  expectType<FutureOr<void> Function(Counter sut)?>(harness.dispose.exactType);

  final Action<CounterModel, Counter> anAction = _unreachable();
  expectType<String>(anAction.name.exactType);
  expectType<ActionSignature>(action.exactType);

  expectType<
          Invariant<M, S> Function<M, S>(
              String name, FutureOr<void> Function(M model, S sut) check)>(
      Invariant.new.exactType);
  final Invariant<CounterModel, Counter> invariant = _unreachable();
  expectType<String>(invariant.name.exactType);
  expectType<FutureOr<void> Function(CounterModel model, Counter sut)>(
      invariant.check.exactType);

  expectType<Pool<T> Function<T>(String name)>(Pool.new.exactType);
  final pool = Pool<int>('ids');
  expectType<String>(pool.name.exactType);
  expectType<void Function(int value)>(pool.add.exactType);
  expectType<Generator<int> Function()>(pool.draw.exactType);
  expectType<Generator<int> Function()>(pool.consume.exactType);
  expectType<bool>(pool.isEmpty.exactType);

  expectType<StatefulSignature>(stateful.exactType);
}

// ---------------------------------------------------------------------------
// Spec §2.1: law1–4 and assume (A13).
// ---------------------------------------------------------------------------

/// `law1`–`law4` in the restricted style of design §8.1, and top-level
/// `assume`.
void lawForms() {
  law1('clamping stays in range', integers(), (n) {
    expectType<int>(n.exactType);
    final clamped = n.clamp(0, 100);
    return 0 <= clamped && clamped <= 100;
  }, labels: ['n']);

  law2('x', integers(), booleans(), (a, b) {
    expectType<int>(a.exactType);
    expectType<bool>(b.exactType);
    assume(a > 0);
    return b || !b;
  });

  law3('three inputs', integers(min: 0), integers(min: 0), integers(min: 0),
      (a, b, c) {
    assume(a <= b);
    assume(b <= c);
    return a <= c;
  }, labels: ['a', 'b', 'c']);

  law4('four inputs', booleans(), booleans(), booleans(), enums(Promo.values),
      (a, b, c, code) {
    expectType<Promo>(code.exactType);
    return (a && (b || c)) == ((a && b) || (a && c));
  }, exhaustive: const Exhaustive(budget: 64), tags: ['law']);

  law1('an expression body', booleans(), (b) => b || !b);

  property('top-level assume works in any property body', (t) {
    final n = t.draw(integers(), label: 'n');
    assume(n != 0);
    t.assume(n != 1);
  });
}

// ---------------------------------------------------------------------------
// Spec §2.2: the TestCase members A10 exports.
// ---------------------------------------------------------------------------

/// `note`, `collect`, `classify` and `cover`, as a property body calls them.
void testCaseForms() {
  final ConcreteTestCase t = _unreachable();
  final labelled = t.draw(integers(min: 1), label: 'n');
  t.note('n is $labelled');
  t.collect(labelled);
  t.collect(labelled.isEven, label: 'even');
  t.classify(labelled > 100, 'large');
  t.cover(10, labelled > 100, 'large');
}

// ---------------------------------------------------------------------------
// Design §5: the counter behaviour, as written there (A11).
// ---------------------------------------------------------------------------

/// The system under test in design §5.
class Counter {
  /// The current value.
  int value = 0;

  /// Adds [by] to [value].
  void add(int by) => value += by;

  /// Sets [value] back to 0.
  void reset() => value = 0;

  /// Releases the counter.
  void close() {}
}

/// The model in design §5.
class CounterModel {
  /// The value the counter should have.
  int value = 0;
}

/// Design §5, verbatim.
final class CounterBehaviour extends Behaviour<CounterModel, Counter> {
  @override
  Harness<Counter> get harness =>
      Harness(create: Counter.new, dispose: (c) => c.close());

  @override
  CounterModel initial() => CounterModel();

  @override
  List<Action<CounterModel, Counter>> get actions => [
        action('increment',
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

/// The same behaviour, with block bodies that check what Dart infers inside
/// each function (D25).
final class CounterBehaviourInference extends Behaviour<CounterModel, Counter> {
  @override
  Harness<Counter> get harness => Harness(
      create: Counter.new,
      dispose: (c) {
        expectType<Counter>(c.exactType);
        c.close();
      });

  @override
  CounterModel initial() => CounterModel();

  @override
  List<Action<CounterModel, Counter>> get actions => [
        action('increment', precondition: (model) {
          expectType<CounterModel>(model.exactType);
          return model.value < 1000;
        }, args: (t) {
          expectType<TestCase>(t.exactType);
          return t.draw(integers(min: 1, max: 10), label: 'by');
        }, run: (sut, by) {
          expectType<Counter>(sut.exactType);
          expectType<int>(by.exactType);
          sut.add(by);
          return sut.value;
        }, update: (model, by) {
          expectType<CounterModel>(model.exactType);
          expectType<int>(by.exactType);
          model.value += by;
        }, postcondition: (model, by, result) {
          expectType<CounterModel>(model.exactType);
          expectType<int>(by.exactType);
          expectType<Object?>(result.exactType);
          expect(result, model.value);
        }),
        // Without `args`, the argument type is Object?, and the action's
        // functions get null.
        action('reset', run: (sut, args) {
          expectType<Object?>(args.exactType);
          sut.reset();
          return null;
        }, update: (model, args) {
          expectType<Object?>(args.exactType);
          model.value = 0;
        }),
      ];

  @override
  List<Invariant<CounterModel, Counter>> get properties => [
        Invariant('value matches model', (model, sut) {
          expectType<CounterModel>(model.exactType);
          expectType<Counter>(sut.exactType);
          expect(sut.value, model.value);
        }),
      ];
}

/// Design §5's `main`, and `stateful` with every named argument it has
/// today. `settings: const Settings(maxSteps: 20)` comes back with A11.
void designSection5() {
  stateful('counter matches its model', CounterBehaviour());

  stateful('counter matches its model, typed', CounterBehaviourInference(),
      settings: const Settings(runs: 20),
      exhaustive: const Exhaustive(maxSteps: 4, mergeStates: true),
      reproduce: 'sheriff1:AAEC',
      testOn: 'vm',
      timeout: const Timeout(Duration(minutes: 1)),
      skip: false,
      tags: ['stateful'],
      onPlatform: {'browser': const Skip('VM only')});
}

// ---------------------------------------------------------------------------
// Spec §2.5: pools, async harnesses and postconditions (A11).
// ---------------------------------------------------------------------------

/// A system under test that hands out ids.
class Store {
  /// Stores [name] and returns its id.
  int add(String name) => 0;

  /// Removes the item with [id].
  void remove(int id) {}

  /// Looks up the name stored under [id].
  String? lookup(int id) => null;

  /// How many items are stored.
  int get length => 0;

  /// Releases the store.
  Future<void> close() async {}
}

/// The model of [Store].
class StoreModel {
  /// How many items the store should hold.
  var count = 0;
}

/// A behaviour whose actions pass ids to each other through a pool.
final class StoreBehaviour extends Behaviour<StoreModel, Store> {
  /// The ids the store has handed out.
  final ids = Pool<int>('ids');

  @override
  Harness<Store> get harness => Harness(
      create: () async => Store(), dispose: (store) async => store.close());

  @override
  StoreModel initial() => StoreModel();

  @override
  List<Pool<Object?>> get pools => [ids];

  @override
  List<Action<StoreModel, Store>> get actions => [
        action('add',
            args: (t) => t.draw(strings(maxLength: 5), label: 'name'),
            run: (sut, name) {
              final id = sut.add(name);
              ids.add(id);
              return id;
            },
            update: (model, name) => model.count++,
            postcondition: (model, name, result) => expect(result, isA<int>())),
        action('lookup',
            precondition: (_) => !ids.isEmpty,
            args: (t) => t.draw(ids.draw(), label: 'id'),
            run: (sut, id) async => sut.lookup(id),
            postcondition: (model, id, result) => expect(result, isNotNull)),
        action('remove',
            precondition: (_) => !ids.isEmpty,
            args: (t) => t.draw(ids.consume(), label: 'id'),
            run: (sut, id) => sut.remove(id),
            update: (model, id) => model.count--),
        action('add two',
            args: (t) {
              final first = t.draw(strings(), label: 'first');
              final second = t.draw(strings(), label: 'second');
              return (first, second);
            },
            run: (sut, names) {
              expectType<(String, String)>(names.exactType);
              final (first, second) = names;
              ids
                ..add(sut.add(first))
                ..add(sut.add(second));
              return null;
            },
            update: (model, names) => model.count += 2),
      ];

  @override
  List<Invariant<StoreModel, Store>> get properties => [
        Invariant('length matches model', (model, sut) async {
          await Future<void>.delayed(Duration.zero);
          expect(sut.length, model.count);
        }),
      ];
}

/// Pools in a stateful property.
void poolForms() {
  stateful('store matches its model', StoreBehaviour());
}

// ---------------------------------------------------------------------------
// Design §8.1: a law over a custom generator, as written there (A12, A13).
// ---------------------------------------------------------------------------

/// The cart in design §8.1.
class Cart {
  /// A cart of [items].
  Cart(this.items);

  /// The cart's lines.
  final List<Item> items;

  /// Whether every line has a positive quantity.
  bool get isValid => items.every((item) => item.qty > 0);

  /// The sum of every line.
  int get subtotal => 0;
}

/// The result of [applyPromo].
class Priced {
  /// The total after the promo.
  int get total => 0;
}

/// The function under test in design §8.1.
Priced applyPromo(Cart cart, Promo code) => Priced();

/// A custom generator of carts, built with `composite`.
Generator<Cart> carts(
        {required int maxItems,
        required int maxQty,
        required List<int> prices}) =>
    composite((t) => Cart(t.draw(
        lists(
            composite((t) => Item(
                  price: t.draw(sampled(prices), label: 'price'),
                  qty: t.draw(integers(min: 1, max: maxQty), label: 'qty'),
                )),
            maxLength: maxItems),
        label: 'items')));

/// Design §8.1, verbatim.
void designSection8() {
  law2(
      'promo never exceeds subtotal',
      carts(maxItems: 3, maxQty: 5, prices: [0, 1, 5, 99]),
      enums(Promo.values), (cart, code) {
    assume(cart.isValid);
    return applyPromo(cart, code).total <= cart.subtotal;
  }, exhaustive: Exhaustive(budget: 200000));

  // The same law, checking the inferred input types.
  law2(
      'promo never exceeds subtotal, typed',
      carts(maxItems: 3, maxQty: 5, prices: [0, 1, 5, 99]),
      enums(Promo.values), (cart, code) {
    expectType<Cart>(cart.exactType);
    expectType<Promo>(code.exactType);
    return true;
  }, labels: ['cart', 'code']);
}

// ---------------------------------------------------------------------------
// The examples in the dartdoc of the names that aren't exported yet.
// ---------------------------------------------------------------------------

/// The code examples from the dartdoc of each name that isn't exported yet.
void docExamples() {
  // collect, classify and cover (A10).
  final ConcreteTestCase t = _unreachable();
  final xs = t.draw(lists(integers()), label: 'xs');
  t.collect(xs.length, label: 'length');
  t.classify(xs.isEmpty, 'empty');
  t.cover(10, xs.length > 5, 'long lists');

  // law1 and assume (A13).
  law1('halving an even number', integers(min: -1000, max: 1000), (n) {
    assume(n.isEven);
    return (n ~/ 2) * 2 == n;
  }, labels: ['n']);

  // Harness and Invariant (A11).
  Harness(create: Counter.new, dispose: (c) => c.close());
  Invariant<CounterModel, Counter>(
      'value matches model', (model, sut) => expect(sut.value, model.value));
}

/// A value of any type, for checking member types without a real instance.
/// Never called.
T _unreachable<T>() => throw StateError('never called');
