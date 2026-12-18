// The API-shape test for the parts of spec §2 that sheriff doesn't export yet
// (D33). They live in lib/src as stubs, or are recorded but not reported, and
// join package:sheriff with the ticket that builds them:
//
// - A10: `note`, `collect`, `classify` and `cover` on TestCase. They are
//   checked here on ConcreteTestCase, which records them today.
// - A12: Exhaustive, the `exhaustive:` argument of `property` and
//   `forAll1`–`forAll4`, and `Phase.exhaust`.
// - A13: `law1`–`law4` and the top-level `assume`.
// - A14: the `exhaustive:` argument of `stateful`.
//
// When a ticket exports its names, it moves their checks to
// api_shape_test.dart, which sees only package:sheriff's exports. Checks for
// a name that isn't in lib/src at all (`Phase.exhaust`, and the `exhaustive:`
// argument of `property`, `forAll` and `stateful`) come back with that
// ticket too. Spec §2 still gives their shapes.
//
// Compiling this file is the check, as in api_shape_test.dart.
import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/api/property.dart'
    show assume, law1, law2, law3, law4;
import 'package:sheriff/src/api/settings.dart' show Exhaustive;
import 'package:sheriff/src/core/case.dart' show ConcreteTestCase;
import 'package:test/test.dart';

import 'api_shape_test.dart' show ExactType, Item, Promo, expectType;

void main() {
  test('the API that is not exported yet keeps the shapes the spec gives', () {
    // Never called. Compiling them is what this test checks.
    expect(shapes, hasLength(5));
  });
}

/// Every shape check in this file.
const shapes = <void Function()>[
  exactSignatures,
  lawForms,
  testCaseForms,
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
}

/// A value of any type, for checking member types without a real instance.
/// Never called.
T _unreachable<T>() => throw StateError('never called');
