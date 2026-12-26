// The API-shape test: sheriff's public API has the signatures spec §2 gives,
// and the examples in design §4 compile as written, with the types inferred
// that the examples rely on. The parts of spec §2 that aren't exported yet
// (D33), with design §8.1, are in api_shape_pending_test.dart.
//
// Compiling this file is the check. `main` never calls the functions below:
// it only counts them. A wrong signature, or an inference that falls back to
// `dynamic` or to the wrong type, is a compile error here.
//
// How the type checks work: `expectType<T>(x.exactType)` compiles only when
// the static type of `x` is exactly `T`. `exactType` wraps the type in a
// function type that is invariant in it, so a subtype, a supertype and
// `dynamic` all fail. `dynamic` fails because analysis_options.yaml turns on
// `strict-casts`.
import 'dart:async';

import 'dart:typed_data';

import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  test('the API compiles in the shapes the spec and design use', () {
    // Never called. Compiling them is what this test checks.
    expect(shapes, hasLength(10));
  });
}

/// Every shape check in this file.
const shapes = <void Function()>[
  exactSignatures,
  designSection4,
  propertyForms,
  forAllForms,
  testCaseForms,
  settingsForms,
  generatorForms,
  designSection5,
  poolForms,
  docExamples,
];

// ---------------------------------------------------------------------------
// Type-check helpers
// ---------------------------------------------------------------------------

/// [T] in a position that is both covariant and contravariant.
typedef Exactly<T> = T Function(T);

/// Captures the static type of an expression.
extension ExactType<T> on T {
  /// The static type of this expression, as an [Exactly].
  Exactly<T> get exactType => (value) => value;
}

/// Compiles only when [exactType] came from an expression whose static type
/// is exactly [T].
void expectType<T>(Exactly<T> exactType) {}

// ---------------------------------------------------------------------------
// Spec §2: the exact signature of every public function, constructor and
// member.
// ---------------------------------------------------------------------------

/// `property` (spec §2.1).
typedef PropertySignature = void Function(
    String description, FutureOr<void> Function(TestCase t) body,
    {Settings? settings,
    Exhaustive? exhaustive,
    List<Map<String, Object?>>? examples,
    String? reproduce,
    String? testOn,
    Timeout? timeout,
    Object? skip,
    Object? tags,
    Map<String, dynamic>? onPlatform});

/// `forAll1` (spec §2.1).
typedef ForAll1Signature = void Function<A>(
    String description, Generator<A> a, FutureOr<void> Function(A a) body,
    {List<String>? labels,
    Settings? settings,
    Exhaustive? exhaustive,
    List<A>? examples,
    String? reproduce,
    String? testOn,
    Timeout? timeout,
    Object? skip,
    Object? tags,
    Map<String, dynamic>? onPlatform});

/// `forAll2` (spec §2.1).
typedef ForAll2Signature = void Function<A, B>(String description,
    Generator<A> a, Generator<B> b, FutureOr<void> Function(A a, B b) body,
    {List<String>? labels,
    Settings? settings,
    Exhaustive? exhaustive,
    List<(A, B)>? examples,
    String? reproduce,
    String? testOn,
    Timeout? timeout,
    Object? skip,
    Object? tags,
    Map<String, dynamic>? onPlatform});

/// `forAll3` (spec §2.1).
typedef ForAll3Signature = void Function<A, B, C>(
    String description,
    Generator<A> a,
    Generator<B> b,
    Generator<C> c,
    FutureOr<void> Function(A a, B b, C c) body,
    {List<String>? labels,
    Settings? settings,
    Exhaustive? exhaustive,
    List<(A, B, C)>? examples,
    String? reproduce,
    String? testOn,
    Timeout? timeout,
    Object? skip,
    Object? tags,
    Map<String, dynamic>? onPlatform});

/// `forAll4` (spec §2.1).
typedef ForAll4Signature = void Function<A, B, C, D>(
    String description,
    Generator<A> a,
    Generator<B> b,
    Generator<C> c,
    Generator<D> d,
    FutureOr<void> Function(A a, B b, C c, D d) body,
    {List<String>? labels,
    Settings? settings,
    Exhaustive? exhaustive,
    List<(A, B, C, D)>? examples,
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
  FutureOr<void> Function(M model, A args)? update,
  FutureOr<void> Function(M model, A args, Object? result)? postcondition,
});

/// Pins every signature in spec §2 that package:sheriff exports.
void exactSignatures() {
  // §2.1 Declaring properties.
  expectType<PropertySignature>(property.exactType);
  expectType<ForAll1Signature>(forAll1.exactType);
  expectType<ForAll2Signature>(forAll2.exactType);
  expectType<ForAll3Signature>(forAll3.exactType);
  expectType<ForAll4Signature>(forAll4.exactType);
  expectType<
      Future<void> Function(
          String description, FutureOr<void> Function(TestCase t) body,
          {Settings? settings,
          Exhaustive? exhaustive,
          List<Map<String, Object?>>? examples,
          String? reproduce})>(checkProperty.exactType);

  // §2.3 Exhaustive (0.2, P4).
  expectType<Exhaustive Function({int budget, int maxSteps, bool mergeStates})>(
      Exhaustive.new.exactType);
  const exhaustive = Exhaustive();
  expectType<int>(exhaustive.budget.exactType);
  expectType<int>(exhaustive.maxSteps.exactType);
  expectType<bool>(exhaustive.mergeStates.exactType);
  expectType<Phase>(Phase.exhaust.exactType);

  // §2.2 TestCase.
  final TestCase t = _unreachable();
  expectType<T Function<T>(Generator<T> generator, {String? label})>(
      t.draw.exactType);
  expectType<void Function(bool condition)>(t.assume.exactType);
  expectType<void Function(String message)>(t.note.exactType);
  expectType<void Function(Object? value, {String label})>(t.collect.exactType);
  expectType<void Function(bool condition, String label)>(t.classify.exactType);
  expectType<void Function(double percent, bool condition, String label)>(
      t.cover.exactType);
  expectType<void Function(double score, {String label})>(t.target.exactType);

  // §2.3 Settings.
  expectType<
      Settings Function(
          {int runs,
          int? seed,
          int maxShrinks,
          int maxSteps,
          List<Phase> phases,
          Verbosity verbosity,
          Duration? deadline,
          bool? database})>(Settings.new.exactType);
  const settings = Settings();
  expectType<int>(settings.runs.exactType);
  expectType<int?>(settings.seed.exactType);
  expectType<int>(settings.maxShrinks.exactType);
  expectType<int>(settings.maxSteps.exactType);
  expectType<List<Phase>>(settings.phases.exactType);
  expectType<Verbosity>(settings.verbosity.exactType);
  expectType<Duration?>(settings.deadline.exactType);
  expectType<bool?>(settings.database.exactType);
  expectType<List<Phase>>(Phase.values.exactType);
  expectType<List<Verbosity>>(Verbosity.values.exactType);

  // §2.4 Generators.
  final Generator<int> g = _unreachable();
  expectType<String>(g.bounds.exactType);
  expectType<Generator<R> Function<R>(R Function(int value) convert)>(
      g.map.exactType);
  expectType<Generator<R> Function<R>(Generator<R> Function(int value) next)>(
      g.flatMap.exactType);
  expectType<Generator<int> Function(bool Function(int value) test)>(
      g.where.exactType);

  expectType<Generator<int> Function({int? min, int? max})>(integers.exactType);
  expectType<Generator<bool> Function()>(booleans.exactType);
  expectType<
      Generator<double> Function(
          {double? min,
          double? max,
          bool? allowNaN,
          bool? allowInfinity})>(doubles.exactType);
  expectType<
      Generator<String> Function(
          {String? alphabet,
          int minLength,
          int? maxLength,
          bool unicode})>(strings.exactType);
  expectType<Generator<String> Function({String? alphabet, bool unicode})>(
      characters.exactType);
  // 0.2, P1.
  expectType<Generator<BigInt> Function({BigInt? min, BigInt? max})>(
      bigInts.exactType);
  expectType<Generator<Duration> Function({Duration? min, Duration? max})>(
      durations.exactType);
  expectType<
      Generator<DateTime> Function(
          {DateTime? min, DateTime? max, bool utc})>(dateTimes.exactType);
  expectType<Generator<Uint8List> Function({int minLength, int? maxLength})>(
      bytes.exactType);
  expectType<Generator<int> Function({int min, int max})>(runes.exactType);
  expectType<Generator<Uri> Function({List<String> schemes})>(uris.exactType);
  expectType<
      Generator<List<T>> Function<T>(Generator<T> of,
          {int minLength,
          int? maxLength,
          bool unique,
          Object? Function(T element)? uniqueBy})>(lists.exactType);
  expectType<int Function({int? seed})>(integers().example.exactType);
  expectType<Generator<T> Function<T>()>(generatorFor.exactType);
  expectType<void Function<T>(Generator<T> generator)>(
      registerGenerator.exactType);
  expectType<String>(Alphabet.letters.exactType);
  expectType<String>(Alphabet.ascii.exactType);
  expectType<
      Generator<Set<T>> Function<T>(Generator<T> of,
          {int minLength, int? maxLength})>(sets.exactType);
  expectType<
      Generator<Map<K, V>> Function<K, V>(
          Generator<K> keys, Generator<V> values,
          {int minLength, int? maxLength})>(maps.exactType);
  expectType<Generator<(A, B)> Function<A, B>(Generator<A>, Generator<B>)>(
      tuples2.exactType);
  expectType<
      Generator<(A, B, C)> Function<A, B, C>(
          Generator<A>, Generator<B>, Generator<C>)>(tuples3.exactType);
  expectType<
      Generator<(A, B, C, D)> Function<A, B, C, D>(Generator<A>, Generator<B>,
          Generator<C>, Generator<D>)>(tuples4.exactType);
  expectType<
      Generator<(A, B, C, D, E)> Function<A, B, C, D, E>(
          Generator<A>,
          Generator<B>,
          Generator<C>,
          Generator<D>,
          Generator<E>)>(tuples5.exactType);
  expectType<
      Generator<(A, B, C, D, E, F)> Function<A, B, C, D, E, F>(
          Generator<A>,
          Generator<B>,
          Generator<C>,
          Generator<D>,
          Generator<E>,
          Generator<F>)>(tuples6.exactType);
  expectType<
      Generator<(A, B, C, D, E, F, G)> Function<A, B, C, D, E, F, G>(
          Generator<A>,
          Generator<B>,
          Generator<C>,
          Generator<D>,
          Generator<E>,
          Generator<F>,
          Generator<G>)>(tuples7.exactType);
  expectType<
      Generator<(A, B, C, D, E, F, G, H)> Function<A, B, C, D, E, F, G, H>(
          Generator<A>,
          Generator<B>,
          Generator<C>,
          Generator<D>,
          Generator<E>,
          Generator<F>,
          Generator<G>,
          Generator<H>)>(tuples8.exactType);
  expectType<Generator<T> Function<T>(T value)>(just.exactType);
  expectType<Generator<T> Function<T>(List<T> values, {List<double>? weights})>(
      sampled.exactType);
  expectType<Generator<E> Function<E extends Enum>(List<E> values)>(
      enums.exactType);
  expectType<
      Generator<T> Function<T>(List<Generator<T>> generators,
          {List<double>? weights})>(oneOf.exactType);
  expectType<Generator<T?> Function<T>(Generator<T> generator)>(
      nullable.exactType);
  expectType<
      Generator<T> Function<T>(
          Generator<T> base, Generator<T> Function(Generator<T> inner) extend,
          {int maxDepth})>(recursive.exactType);
  expectType<Generator<T> Function<T>(Generator<T> Function() generator)>(
      deferred.exactType);
  expectType<Generator<T> Function<T>(T Function(TestCase t) body)>(
      composite.exactType);

  // §2.5 Stateful testing.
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

  // The exceptions thrown to users (spec §3.3, §3.4).
  expectType<PropertyFailure Function(String message)>(
      PropertyFailure.new.exactType);
  expectType<HealthCheckFailure Function(String message)>(
      HealthCheckFailure.new.exactType);
  // Both are TestFailures, so package:test reports a failed property as
  // failed, not as an error.
  final TestFailure propertyFailure = PropertyFailure('falsified');
  final TestFailure healthCheckFailure = HealthCheckFailure('filtered');
  expectType<String?>(propertyFailure.message.exactType);
  expectType<String?>(healthCheckFailure.message.exactType);
}

// ---------------------------------------------------------------------------
// Design §4: the API sketch, as written there.
// ---------------------------------------------------------------------------

/// Design §4.
void designSection4() {
  property('reverse twice is identity', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    expectType<List<int>>(xs.exactType);
    expect(xs.reversed.toList().reversed.toList(), xs);
  });

  // Typed shorthand for the simple case.
  forAll2('addition commutes', integers(), integers(), (a, b) {
    expectType<int>(a.exactType);
    expectType<int>(b.exactType);
    expect(a + b, b + a);
  });
}

// ---------------------------------------------------------------------------
// Spec §2.1: property and forAll1–4.
// ---------------------------------------------------------------------------

/// `property` with no named arguments, every named argument, and an async
/// body.
void propertyForms() {
  property('no named arguments', (t) {
    expectType<TestCase>(t.exactType);
  });

  property('every named argument', (t) {},
      settings: const Settings(runs: 500, seed: 0x4f2a9c11),
      reproduce: 'sheriff1:AAEC',
      testOn: 'vm',
      timeout: const Timeout(Duration(seconds: 30)),
      skip: 'not yet',
      tags: ['slow'],
      onPlatform: {'browser': const Skip('VM only')});

  property('skip and tags take their other package:test forms', (t) {},
      skip: true, tags: 'slow', timeout: Timeout.none);

  property('an async body', (t) async {
    final n = t.draw(integers(min: 0, max: 9), label: 'n');
    expectType<int>(n.exactType);
    await Future<void>.delayed(Duration.zero);
  });

  group('inside a group', () {
    property('a property in a group', (t) {});
  });
}

/// `forAll1`–`forAll4`, checking that each input's type is inferred from its
/// generator.
void forAllForms() {
  forAll1('one input', lists(integers()), (xs) {
    expectType<List<int>>(xs.exactType);
  }, labels: ['xs']);

  forAll2('x', integers(), booleans(), (a, b) {
    expectType<int>(a.exactType);
    expectType<bool>(b.exactType);
  });

  forAll3('three inputs', integers(), strings(), nullable(doubles()),
      (a, b, c) {
    expectType<int>(a.exactType);
    expectType<String>(b.exactType);
    expectType<double?>(c.exactType);
  }, labels: ['a', 'b', 'c']);

  forAll4(
      'four inputs',
      booleans(),
      sets(integers()),
      maps(strings(), integers()),
      tuples2(integers(), booleans()), (a, b, c, d) {
    expectType<bool>(a.exactType);
    expectType<Set<int>>(b.exactType);
    expectType<Map<String, int>>(c.exactType);
    expectType<(int, bool)>(d.exactType);
  },
      labels: ['a', 'b', 'c', 'd'],
      settings: const Settings(runs: 10),
      reproduce: 'sheriff1:AAEC',
      testOn: 'vm',
      timeout: const Timeout.factor(2),
      skip: false,
      tags: ['slow'],
      onPlatform: {'windows': const Timeout.factor(2)});

  forAll1('an async body', integers(), (n) async {
    expectType<int>(n.exactType);
    await Future<void>.delayed(Duration.zero);
  });

  forAll1('an expression body', integers(), (n) => expect(n, n));
}

// ---------------------------------------------------------------------------
// Spec §2.2: TestCase.
// ---------------------------------------------------------------------------

/// Every `TestCase` method exported so far.
void testCaseForms() {
  property('test case methods', (t) {
    final unlabelled = t.draw(integers());
    final labelled = t.draw(integers(min: 1), label: 'n');
    expectType<int>(unlabelled.exactType);
    expectType<int>(labelled.exactType);
    t.assume(labelled > unlabelled);
    t.note('n is $labelled');
    t.collect(labelled);
    t.collect(labelled.isEven, label: 'even');
    t.classify(labelled > 100, 'large');
    t.cover(10, labelled > 100, 'large');
  });
}

// ---------------------------------------------------------------------------
// Spec §2.3: Settings, Phase and Verbosity.
// ---------------------------------------------------------------------------

/// Every Settings argument.
void settingsForms() {
  const Settings(
    runs: 1000,
    seed: 0xDEADBEEF,
    maxShrinks: 100,
    maxSteps: 20,
    phases: [Phase.generate, Phase.shrink],
    verbosity: Verbosity.verbose,
  );
  const Settings(phases: Phase.values, verbosity: Verbosity.quiet);
  property('settings are optional', (t) {}, settings: const Settings());
}

// ---------------------------------------------------------------------------
// Design §5: the counter behaviour, as written there.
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

/// Design §5's `main`, and `stateful` with every named argument.
void designSection5() {
  stateful('counter matches its model', CounterBehaviour());

  stateful('counter matches its model, typed', CounterBehaviourInference(),
      settings: const Settings(runs: 20, maxSteps: 20),
      reproduce: 'sheriff1:AAEC',
      testOn: 'vm',
      timeout: const Timeout(Duration(minutes: 1)),
      skip: false,
      tags: ['stateful'],
      onPlatform: {'browser': const Skip('VM only')});
}

// ---------------------------------------------------------------------------
// Spec §2.5: pools, async harnesses and postconditions.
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
            // update and postcondition may be async.
            update: (model, names) async {
              await Future<void>.value();
              model.count += 2;
            },
            postcondition: (model, names, result) async =>
                expect(result, isNull)),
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
// Spec §2.4: generators and combinators.
// ---------------------------------------------------------------------------

/// Every generator, with the type each one returns.
void generatorForms() {
  expectType<Generator<int>>(integers().exactType);
  expectType<Generator<int>>(integers(min: 1, max: 5).exactType);
  expectType<Generator<bool>>(booleans().exactType);
  expectType<Generator<double>>(doubles().exactType);
  expectType<Generator<double>>(
      doubles(min: 0, max: 1, allowNaN: false, allowInfinity: false).exactType);
  expectType<Generator<String>>(strings().exactType);
  expectType<Generator<String>>(
      strings(alphabet: 'abc', minLength: 1, maxLength: 3).exactType);
  expectType<Generator<String>>(characters().exactType);
  expectType<Generator<String>>(characters(alphabet: 'xyz').exactType);

  expectType<Generator<List<int>>>(lists(integers()).exactType);
  expectType<Generator<List<bool>>>(
      lists(booleans(), minLength: 1, maxLength: 3).exactType);
  expectType<Generator<Set<int>>>(sets(integers()).exactType);
  expectType<Generator<Set<int>>>(
      sets(integers(), minLength: 1, maxLength: 3).exactType);
  expectType<Generator<Map<String, int>>>(
      maps(strings(), integers()).exactType);
  expectType<Generator<Map<String, int>>>(
      maps(strings(), integers(), minLength: 1, maxLength: 3).exactType);

  // Tuples are records.
  expectType<Generator<(int, bool)>>(tuples2(integers(), booleans()).exactType);
  expectType<Generator<(int, bool, String)>>(
      tuples3(integers(), booleans(), strings()).exactType);
  expectType<Generator<(int, bool, String, double)>>(
      tuples4(integers(), booleans(), strings(), doubles()).exactType);
  expectType<Generator<(int, int, int, int, int)>>(
      tuples5(integers(), integers(), integers(), integers(), integers())
          .exactType);
  expectType<Generator<(int, int, int, int, int, int)>>(tuples6(integers(),
          integers(), integers(), integers(), integers(), integers())
      .exactType);
  expectType<Generator<(int, int, int, int, int, int, int)>>(tuples7(
          integers(),
          integers(),
          integers(),
          integers(),
          integers(),
          integers(),
          integers())
      .exactType);
  expectType<Generator<(int, int, int, int, int, int, int, bool)>>(tuples8(
          integers(),
          integers(),
          integers(),
          integers(),
          integers(),
          integers(),
          integers(),
          booleans())
      .exactType);

  expectType<Generator<String>>(just('fixed').exactType);
  expectType<Generator<int>>(sampled([0, 1, 5, 99]).exactType);
  expectType<Generator<int>>(
      sampled([0, 1, 5, 99], weights: [4, 2, 1, 1]).exactType);
  expectType<Generator<Promo>>(enums(Promo.values).exactType);
  expectType<Generator<int>>(
      oneOf([integers(min: 0, max: 9), just(-1)]).exactType);
  expectType<Generator<int>>(
      oneOf([integers(), just(0)], weights: [1, 9]).exactType);
  expectType<Generator<int?>>(nullable(integers()).exactType);

  // Combinators infer their result types.
  final evens = integers(min: 0, max: 50).map((n) => n * 2);
  expectType<Generator<int>>(evens.exactType);
  final labels = integers().map((n) => 'n$n');
  expectType<Generator<String>>(labels.exactType);
  final listAndIndex = integers(min: 1, max: 10).flatMap((n) {
    expectType<int>(n.exactType);
    return tuples2(lists(booleans(), minLength: n, maxLength: n),
        integers(min: 0, max: n - 1));
  });
  expectType<Generator<(List<bool>, int)>>(listAndIndex.exactType);
  final odd = integers(min: 0, max: 99).where((n) => n.isOdd);
  expectType<Generator<int>>(odd.exactType);

  final items = composite((t) {
    expectType<TestCase>(t.exactType);
    return Item(
      price: t.draw(sampled([0, 1, 5, 99]), label: 'price'),
      qty: t.draw(integers(min: 1, max: 5), label: 'qty'),
    );
  });
  expectType<Generator<Item>>(items.exactType);

  final nested = recursive<Object>(
    integers(min: 0, max: 9),
    (inner) => lists(inner, maxLength: 3),
    maxDepth: 3,
  );
  expectType<Generator<Object>>(nested.exactType);
  final trees = recursive(
      integers().map<Tree>(Leaf.new),
      (inner) => tuples2(inner, inner).map<Tree>((pair) {
            expectType<(Tree, Tree)>(pair.exactType);
            return Node(pair.$1, pair.$2);
          }));
  expectType<Generator<Tree>>(trees.exactType);

  expectType<Generator<Expr>>(expressions.exactType);

  // A generator is drawn through the test case, whatever its type.
  property('drawing every kind of generator', (t) {
    expectType<Item>(t.draw(items, label: 'item').exactType);
    expectType<Tree>(t.draw(trees, label: 'tree').exactType);
    expectType<(int, bool)>(
        t.draw(tuples2(integers(), booleans()), label: 'pair').exactType);
    final (x, y) = t.draw(tuples2(integers(), booleans()), label: 'pair');
    expectType<int>(x.exactType);
    expectType<bool>(y.exactType);
    expectType<int>(t.draw(const Digits(), label: 'digit').exactType);
  });
}

/// A subclass, to check that [Generator.generate] can be overridden with the
/// spec's shape. Custom generators use `composite` instead.
final class Digits extends Generator<int> {
  /// Digits 0–9.
  const Digits();

  @override
  int generate(TestCase t) => t.draw(integers(min: 0, max: 9));

  @override
  String get bounds => 'integers 0–9';
}

// ---------------------------------------------------------------------------
// Types the generator checks use. api_shape_pending_test.dart uses them too.
// ---------------------------------------------------------------------------

/// The promo codes in design §8.1.
enum Promo {
  /// No promo.
  none,

  /// Ten percent off.
  tenOff,
}

/// A line of a cart.
class Item {
  /// An item of [qty] at [price] each.
  Item({required this.price, required this.qty});

  /// The price of one.
  final int price;

  /// How many.
  final int qty;
}

// ---------------------------------------------------------------------------
// The examples in sheriff's dartdoc, so they keep compiling.
// ---------------------------------------------------------------------------

/// Types used only by the `deferred` example.
sealed class Expr {}

/// A literal.
final class Literal extends Expr {
  /// The literal [value].
  Literal(this.value);

  /// The value.
  final int value;
}

/// A sum of two expressions.
final class Sum extends Expr {
  /// [left] plus [right].
  Sum(this.left, this.right);

  /// The left side.
  final Expr left;

  /// The right side.
  final Expr right;
}

/// A binary tree, for the `recursive` checks.
sealed class Tree {}

/// A leaf.
final class Leaf extends Tree {
  /// A leaf holding [value].
  Leaf(this.value);

  /// The value.
  final int value;
}

/// A node with two children.
final class Node extends Tree {
  /// A node over [left] and [right].
  Node(this.left, this.right);

  /// The left child.
  final Tree left;

  /// The right child.
  final Tree right;
}

/// The `deferred` example: a top-level variable can refer to itself.
final Generator<Expr> expressions = oneOf([
  integers(min: 0, max: 9).map(Literal.new),
  tuples2(deferred(() => expressions), deferred(() => expressions))
      .map((pair) => Sum(pair.$1, pair.$2)),
]);

/// The code examples from the dartdoc of each public symbol.
void docExamples() {
  // TestCase and its methods.
  property('reverse twice is identity', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    expect(xs.reversed.toList().reversed.toList(), xs);
    t.assume(xs.isNotEmpty);
    final n = t.draw(integers(min: 0, max: 9), label: 'n');
    expectType<int>(n.exactType);
    final sorted = [...xs]..sort();
    t.note('sorted = $sorted');
    t.collect(xs.length, label: 'length');
    t.classify(xs.isEmpty, 'empty');
    t.cover(10, xs.length > 5, 'long lists');
  });

  // Settings.
  property('sorting twice changes nothing', (t) {
    final xs = t.draw(lists(integers()), label: 'xs');
    final once = [...xs]..sort();
    expect([...once]..sort(), once);
  }, settings: const Settings(runs: 500));

  // forAll1.
  forAll1('a list survives a copy', lists(integers()), (xs) {
    expect(List.of(xs), xs);
  }, labels: ['xs']);

  // Generators.
  property('generator examples', (t) {
    final level = t.draw(integers(min: 1, max: 5), label: 'level');
    final enabled = t.draw(booleans(), label: 'enabled');
    final ratio = t.draw(doubles(min: 0, max: 1), label: 'ratio');
    final code = t.draw(strings(alphabet: 'ABC', maxLength: 4), label: 'code');
    final separator = t.draw(characters(alphabet: ',;|'), label: 'separator');
    final xs = t.draw(lists(integers(), maxLength: 10), label: 'xs');
    final ids =
        t.draw(sets(integers(min: 1, max: 99), maxLength: 5), label: 'ids');
    final scores = t.draw(
        maps(strings(maxLength: 3), integers(min: 0), maxLength: 4),
        label: 'scores');
    final (x, y) = t.draw(tuples2(integers(), booleans()), label: 'pair');
    final empty = t.draw(
        oneOf([just(<int>[]), lists(integers(), minLength: 1)]),
        label: 'xs');
    final price = t.draw(sampled([0, 1, 5, 99]), label: 'price');
    final promo = t.draw(enums(Promo.values), label: 'code');
    final n = t.draw(oneOf([integers(min: 0, max: 9), just(-1)]), label: 'n');
    final nickname = t.draw(nullable(strings(maxLength: 8)), label: 'nickname');
    final evens = integers(min: 0, max: 50).map((n) => n * 2);
    final even = t.draw(evens, label: 'x');

    expectType<int>(level.exactType);
    expectType<bool>(enabled.exactType);
    expectType<double>(ratio.exactType);
    expectType<String>(code.exactType);
    expectType<String>(separator.exactType);
    expectType<List<int>>(xs.exactType);
    expectType<Set<int>>(ids.exactType);
    expectType<Map<String, int>>(scores.exactType);
    expectType<int>(x.exactType);
    expectType<bool>(y.exactType);
    expectType<List<int>>(empty.exactType);
    expectType<int>(price.exactType);
    expectType<Promo>(promo.exactType);
    expectType<int>(n.exactType);
    expectType<String?>(nickname.exactType);
    expectType<int>(even.exactType);
  });

  // composite.
  Generator<Item> items({int maxQty = 5}) => composite((t) => Item(
        price: t.draw(sampled([0, 1, 5, 99]), label: 'price'),
        qty: t.draw(integers(min: 1, max: maxQty), label: 'qty'),
      ));
  expectType<Generator<Item>>(items().exactType);

  // Harness and Invariant.
  Harness(create: Counter.new, dispose: (c) => c.close());
  Invariant<List<int>, List<int>>(
      'sizes match', (model, sut) => expect(sut.length, model.length));
}

/// A value of any type, for checking member types without a real instance.
/// Never called.
T _unreachable<T>() => throw StateError('never called');
