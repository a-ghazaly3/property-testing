import 'dart:async';

import 'package:meta/meta.dart';
import 'package:test_api/hooks.dart' show TestFailure;
import 'package:test_api/scaffolding.dart' show Timeout, test;

import '../core/test_case.dart';
import '../gen/generator.dart';
import '../gen/misuse.dart';
import '../runner/runner.dart';
import 'failures.dart';
import 'settings.dart';

/// Declares a property: a test that checks [body] on many generated cases.
///
/// [body] draws its inputs through the [TestCase] it's given, and fails the
/// way any test does: by throwing, usually through `expect`. sheriff runs it
/// on [Settings.runs] random cases. When a case fails, sheriff shrinks it to
/// a simpler case that fails the same way, and fails the test with a
/// [PropertyFailure] that names the counterexample and how to reproduce it.
/// A passing property prints nothing.
///
/// ```dart
/// property('reverse twice is identity', (t) {
///   final xs = t.draw(lists(integers()), label: 'xs');
///   expect(xs.reversed.toList().reversed.toList(), xs);
/// });
/// ```
///
/// [body] may be `async`, and sheriff awaits it. Await everything inside it.
///
/// - [settings] sets the number of runs, the seed and so on. See [Settings].
/// - [reproduce] takes a reproduce string (`sheriff1:…`) from a failure
///   report. Only that case runs. Add it to debug a failure, and remove it
///   once the code is fixed.
/// - [testOn], [timeout], [skip], [tags] and [onPlatform] pass through to
///   `test` from `package:test`, and mean the same as there. [timeout]
///   covers the whole property, not each case.
///
/// Declare a property where you'd declare a `test`: at the top level of
/// `main`, or inside a `group`. A property declared inside another
/// property's body is an error. `setUp` and `tearDown` run once per
/// property, not once per case.
///
/// A complete round-trip example, from `example/round_trip.dart`:
///
/// {@example /example/round_trip.dart}
@isTest
void property(
  String description,
  FutureOr<void> Function(TestCase t) body, {
  Settings? settings,
  Exhaustive? exhaustive,
  List<Map<String, Object?>>? examples,
  String? reproduce,
  String? testOn,
  Timeout? timeout,
  Object? skip,
  Object? tags,
  Map<String, dynamic>? onPlatform,
}) {
  _declare(
    'property',
    description,
    body,
    settings: settings,
    exhaustive: exhaustive,
    examples: examples,
    reproduce: reproduce,
    testOn: testOn,
    timeout: timeout,
    skip: skip,
    tags: tags,
    onPlatform: onPlatform,
  );
}

/// Declares a property with one generated input, drawn from [a] and passed
/// to [body].
///
/// It's shorthand for a [property] that makes one draw, and keeps the input
/// statically typed. In the failure report the input is labelled `arg1`,
/// unless [labels] names it. When given, [labels] has one label per input.
///
/// ```dart
/// forAll1('a list survives a copy', lists(integers()), (xs) {
///   expect(List.of(xs), xs);
/// }, labels: ['xs']);
/// ```
///
/// The other named arguments are as for [property]. [body] may be `async`.
/// `forAll2` to `forAll4` take one generator per input.
///
/// A complete error-contract example, from `example/error_contract.dart`:
///
/// {@example /example/error_contract.dart}
@isTest
void forAll1<A>(
  String description,
  Generator<A> a,
  FutureOr<void> Function(A a) body, {
  List<String>? labels,
  Settings? settings,
  Exhaustive? exhaustive,
  List<A>? examples,
  String? reproduce,
  String? testOn,
  Timeout? timeout,
  Object? skip,
  Object? tags,
  Map<String, dynamic>? onPlatform,
}) {
  _checkLabels('forAll1', labels, 1);
  _declare(
    'forAll1',
    description,
    (t) async {
      final first = t.draw(a, label: _labelAt(labels, 0));
      await body(first);
    },
    settings: settings,
    exhaustive: exhaustive,
    examples: _examples1(labels, examples),
    reproduce: reproduce,
    testOn: testOn,
    timeout: timeout,
    skip: skip,
    tags: tags,
    onPlatform: onPlatform,
  );
}

/// Declares a property with two generated inputs, drawn from [a] and [b]
/// and passed to [body] in that order.
///
/// ```dart
/// forAll2('addition commutes', integers(), integers(), (a, b) {
///   expect(a + b, b + a);
/// });
/// ```
///
/// The inputs are labelled `arg1` and `arg2`, unless [labels] names them.
/// See [forAll1].
///
/// A complete invariant example, from `example/invariant.dart`:
///
/// {@example /example/invariant.dart}
@isTest
void forAll2<A, B>(
  String description,
  Generator<A> a,
  Generator<B> b,
  FutureOr<void> Function(A a, B b) body, {
  List<String>? labels,
  Settings? settings,
  Exhaustive? exhaustive,
  List<(A, B)>? examples,
  String? reproduce,
  String? testOn,
  Timeout? timeout,
  Object? skip,
  Object? tags,
  Map<String, dynamic>? onPlatform,
}) {
  _checkLabels('forAll2', labels, 2);
  _declare(
    'forAll2',
    description,
    (t) async {
      final first = t.draw(a, label: _labelAt(labels, 0));
      final second = t.draw(b, label: _labelAt(labels, 1));
      await body(first, second);
    },
    settings: settings,
    exhaustive: exhaustive,
    examples: _examples(labels, examples, (e) => [e.$1, e.$2]),
    reproduce: reproduce,
    testOn: testOn,
    timeout: timeout,
    skip: skip,
    tags: tags,
    onPlatform: onPlatform,
  );
}

/// Declares a property with three generated inputs, drawn from [a], [b] and
/// [c] and passed to [body] in that order.
///
/// The inputs are labelled `arg1`, `arg2` and `arg3`, unless [labels] names
/// them. See [forAll1].
@isTest
void forAll3<A, B, C>(
  String description,
  Generator<A> a,
  Generator<B> b,
  Generator<C> c,
  FutureOr<void> Function(A a, B b, C c) body, {
  List<String>? labels,
  Settings? settings,
  Exhaustive? exhaustive,
  List<(A, B, C)>? examples,
  String? reproduce,
  String? testOn,
  Timeout? timeout,
  Object? skip,
  Object? tags,
  Map<String, dynamic>? onPlatform,
}) {
  _checkLabels('forAll3', labels, 3);
  _declare(
    'forAll3',
    description,
    (t) async {
      final first = t.draw(a, label: _labelAt(labels, 0));
      final second = t.draw(b, label: _labelAt(labels, 1));
      final third = t.draw(c, label: _labelAt(labels, 2));
      await body(first, second, third);
    },
    settings: settings,
    exhaustive: exhaustive,
    examples: _examples(labels, examples, (e) => [e.$1, e.$2, e.$3]),
    reproduce: reproduce,
    testOn: testOn,
    timeout: timeout,
    skip: skip,
    tags: tags,
    onPlatform: onPlatform,
  );
}

/// Declares a property with four generated inputs, drawn from [a], [b], [c]
/// and [d] and passed to [body] in that order.
///
/// The inputs are labelled `arg1` to `arg4`, unless [labels] names them.
/// See [forAll1].
@isTest
void forAll4<A, B, C, D>(
  String description,
  Generator<A> a,
  Generator<B> b,
  Generator<C> c,
  Generator<D> d,
  FutureOr<void> Function(A a, B b, C c, D d) body, {
  List<String>? labels,
  Settings? settings,
  Exhaustive? exhaustive,
  List<(A, B, C, D)>? examples,
  String? reproduce,
  String? testOn,
  Timeout? timeout,
  Object? skip,
  Object? tags,
  Map<String, dynamic>? onPlatform,
}) {
  _checkLabels('forAll4', labels, 4);
  _declare(
    'forAll4',
    description,
    (t) async {
      final first = t.draw(a, label: _labelAt(labels, 0));
      final second = t.draw(b, label: _labelAt(labels, 1));
      final third = t.draw(c, label: _labelAt(labels, 2));
      final fourth = t.draw(d, label: _labelAt(labels, 3));
      await body(first, second, third, fourth);
    },
    settings: settings,
    exhaustive: exhaustive,
    examples: _examples(labels, examples, (e) => [e.$1, e.$2, e.$3, e.$4]),
    reproduce: reproduce,
    testOn: testOn,
    timeout: timeout,
    skip: skip,
    tags: tags,
    onPlatform: onPlatform,
  );
}

/// Declares a law with one input: a property whose [body] returns its
/// condition.
///
/// A law runs like [forAll1]. The input is drawn from [a] and passed to
/// [body], and the case fails when [body] returns `false` ("law returned
/// false") or throws. It gets the tested verdict, or the exhaustive one with
/// [exhaustive]. A law is written in a restricted style so that `deputy
/// prove` can translate it into a theorem, and try to prove it for every
/// input, not only the generated ones.
///
/// The body has three parts, in this order:
///
/// 1. zero or more `assume(<condition>);` lines, using the top-level
///    [assume];
/// 2. then `final` local variables;
/// 3. then `return <condition>;`.
///
/// ```dart
/// law1('clamping stays in range', integers(), (n) {
///   final clamped = n.clamp(0, 100);
///   return 0 <= clamped && clamped <= 100;
/// }, labels: ['n']);
/// ```
///
/// A law outside this style still runs as a test. In the failure report the
/// input is labelled `arg1`, unless [labels] names it. The other named
/// arguments are as for [property]. `law2` to `law4` take one generator per
/// input.
@isTest
void law1<A>(
  String description,
  Generator<A> a,
  bool Function(A a) body, {
  List<String>? labels,
  Settings? settings,
  Exhaustive? exhaustive,
  List<A>? examples,
  String? reproduce,
  String? testOn,
  Timeout? timeout,
  Object? skip,
  Object? tags,
  Map<String, dynamic>? onPlatform,
}) {
  _checkLabels('law1', labels, 1);
  _declare(
    'law1',
    description,
    (t) async {
      final first = t.draw(a, label: _labelAt(labels, 0));
      if (!body(first)) {
        throw TestFailure('law returned false');
      }
    },
    settings: settings,
    exhaustive: exhaustive,
    examples: _examples1(labels, examples),
    reproduce: reproduce,
    testOn: testOn,
    timeout: timeout,
    skip: skip,
    tags: tags,
    onPlatform: onPlatform,
  );
}

/// Declares a law with two inputs, drawn from [a] and [b] and passed to
/// [body] in that order.
///
/// ```dart
/// law2('merging sorted lists keeps them sorted',
///     lists(integers(min: 0, max: 9), maxLength: 3),
///     lists(integers(min: 0, max: 9), maxLength: 3),
///     (a, b) {
///   final merged = merge(a..sort(), b..sort());
///   return isSorted(merged) && merged.length == a.length + b.length;
/// }, exhaustive: Exhaustive(budget: 2000000));
/// ```
///
/// The inputs are labelled `arg1` and `arg2`, unless [labels] names them.
/// See [law1].
@isTest
void law2<A, B>(
  String description,
  Generator<A> a,
  Generator<B> b,
  bool Function(A a, B b) body, {
  List<String>? labels,
  Settings? settings,
  Exhaustive? exhaustive,
  List<(A, B)>? examples,
  String? reproduce,
  String? testOn,
  Timeout? timeout,
  Object? skip,
  Object? tags,
  Map<String, dynamic>? onPlatform,
}) {
  _checkLabels('law2', labels, 2);
  _declare(
    'law2',
    description,
    (t) async {
      final first = t.draw(a, label: _labelAt(labels, 0));
      final second = t.draw(b, label: _labelAt(labels, 1));
      if (!body(first, second)) {
        throw TestFailure('law returned false');
      }
    },
    settings: settings,
    exhaustive: exhaustive,
    examples: _examples(labels, examples, (e) => [e.$1, e.$2]),
    reproduce: reproduce,
    testOn: testOn,
    timeout: timeout,
    skip: skip,
    tags: tags,
    onPlatform: onPlatform,
  );
}

/// Declares a law with three inputs, drawn from [a], [b] and [c] and
/// passed to [body] in that order.
///
/// The inputs are labelled `arg1`, `arg2` and `arg3`, unless [labels] names
/// them. See [law1].
@isTest
void law3<A, B, C>(
  String description,
  Generator<A> a,
  Generator<B> b,
  Generator<C> c,
  bool Function(A a, B b, C c) body, {
  List<String>? labels,
  Settings? settings,
  Exhaustive? exhaustive,
  List<(A, B, C)>? examples,
  String? reproduce,
  String? testOn,
  Timeout? timeout,
  Object? skip,
  Object? tags,
  Map<String, dynamic>? onPlatform,
}) {
  _checkLabels('law3', labels, 3);
  _declare(
    'law3',
    description,
    (t) async {
      final first = t.draw(a, label: _labelAt(labels, 0));
      final second = t.draw(b, label: _labelAt(labels, 1));
      final third = t.draw(c, label: _labelAt(labels, 2));
      if (!body(first, second, third)) {
        throw TestFailure('law returned false');
      }
    },
    settings: settings,
    exhaustive: exhaustive,
    examples: _examples(labels, examples, (e) => [e.$1, e.$2, e.$3]),
    reproduce: reproduce,
    testOn: testOn,
    timeout: timeout,
    skip: skip,
    tags: tags,
    onPlatform: onPlatform,
  );
}

/// Declares a law with four inputs, drawn from [a], [b], [c] and [d] and
/// passed to [body] in that order.
///
/// The inputs are labelled `arg1` to `arg4`, unless [labels] names them.
/// See [law1].
@isTest
void law4<A, B, C, D>(
  String description,
  Generator<A> a,
  Generator<B> b,
  Generator<C> c,
  Generator<D> d,
  bool Function(A a, B b, C c, D d) body, {
  List<String>? labels,
  Settings? settings,
  Exhaustive? exhaustive,
  List<(A, B, C, D)>? examples,
  String? reproduce,
  String? testOn,
  Timeout? timeout,
  Object? skip,
  Object? tags,
  Map<String, dynamic>? onPlatform,
}) {
  _checkLabels('law4', labels, 4);
  _declare(
    'law4',
    description,
    (t) async {
      final first = t.draw(a, label: _labelAt(labels, 0));
      final second = t.draw(b, label: _labelAt(labels, 1));
      final third = t.draw(c, label: _labelAt(labels, 2));
      final fourth = t.draw(d, label: _labelAt(labels, 3));
      if (!body(first, second, third, fourth)) {
        throw TestFailure('law returned false');
      }
    },
    settings: settings,
    exhaustive: exhaustive,
    examples: _examples(labels, examples, (e) => [e.$1, e.$2, e.$3, e.$4]),
    reproduce: reproduce,
    testOn: testOn,
    timeout: timeout,
    skip: skip,
    tags: tags,
    onPlatform: onPlatform,
  );
}

/// Rejects the current case when [condition] is false.
///
/// Use it in a [law1]–[law4] body, which has no [TestCase]. In any other
/// property body it does the same as [TestCase.assume]. A rejected case
/// doesn't count toward [Settings.runs], and it isn't a failure.
///
/// ```dart
/// law1('halving an even number', integers(min: -1000, max: 1000), (n) {
///   assume(n.isEven);
///   return (n ~/ 2) * 2 == n;
/// }, labels: ['n']);
/// ```
///
/// In a law, the `assume` lines also limit which inputs the law claims to
/// hold for. Prefer a bounded generator to rejecting most cases.
///
/// Throws a [StateError] when called outside a property.
void assume(bool condition) {
  final t = Zone.current[currentCase];
  if (t is! TestCase) {
    throw StateError(
      'assume was called outside a property. It rejects the current case, '
      'so call it inside a law or property body:\n'
      "    law1('…', integers(), (n) {\n"
      '      assume(n != 0);\n'
      '      return …;\n'
      '    });',
    );
  }
  t.assume(condition);
}

/// Runs a property inside the test that calls it, and completes when it
/// passes.
///
/// It checks [body] as [property] does, with the same reproduce, generate
/// and shrink phases, the same [settings] and [reproduce], and the same
/// failures: it completes with a [PropertyFailure] or a
/// [HealthCheckFailure]. Use it where [property] can't declare the test,
/// above all in Flutter's `testWidgets`, whose `tester` exists only inside
/// its own body:
///
/// ```dart
/// testWidgets('the label shows the amount', (tester) async {
///   await checkProperty('the label shows the amount', (t) async {
///     final cents = t.draw(integers(min: 0, max: 1000000), label: 'cents');
///     await tester.pumpWidget(AmountLabel(cents: cents));
///     expect(find.text(formatCents(cents)), findsOneWidget);
///   });
/// });
/// ```
///
/// Await it. A widget-bound failure then shrinks like any other. Calling it
/// inside a property body is a misuse error.
Future<void> checkProperty(
  String description,
  FutureOr<void> Function(TestCase t) body, {
  Settings? settings,
  Exhaustive? exhaustive,
  List<Map<String, Object?>>? examples,
  String? reproduce,
}) {
  guardNotNested();
  return runProperty(
    description: description,
    declarer: 'checkProperty',
    body: body,
    settings: settings,
    exhaustive: exhaustive,
    examples: examples,
    reproduce: reproduce,
  );
}

void _declare(
  String declarer,
  String description,
  FutureOr<void> Function(TestCase t) body, {
  Settings? settings,
  Exhaustive? exhaustive,
  List<Map<String, Object?>>? examples,
  String? reproduce,
  String? testOn,
  Timeout? timeout,
  Object? skip,
  Object? tags,
  Map<String, dynamic>? onPlatform,
}) {
  guardNotNested();
  test(
    description,
    () => runProperty(
      description: description,
      declarer: declarer,
      body: body,
      settings: settings,
      exhaustive: exhaustive,
      examples: examples,
      reproduce: reproduce,
    ),
    testOn: testOn,
    timeout: timeout,
    skip: skip,
    tags: tags,
    onPlatform: onPlatform,
  );
}

void _checkLabels(String name, List<String>? labels, int count) {
  if (labels == null) return;
  final shown = [for (var i = 1; i <= count; i++) "'arg$i'"].join(', ');
  if (labels.length != count) {
    final word = labels.length == 1 ? 'label' : 'labels';
    final inputs = count == 1 ? 'input' : 'inputs';
    misuse(
      '$name has $count $inputs, and labels has ${labels.length} $word.',
      'labels: [$shown]',
    );
  }
  if (labels.any((label) => label.isEmpty)) {
    misuse('$name was given an empty label.', 'labels: [$shown]');
  }
}

String _labelAt(List<String>? labels, int index) =>
    labels == null ? 'arg${index + 1}' : labels[index];

/// [examples] of a one-input `forAll1` as maps from label to value.
List<Map<String, Object?>>? _examples1<A>(
  List<String>? labels,
  List<A>? examples,
) =>
    examples == null
        ? null
        : [
            for (final e in examples) {_labelAt(labels, 0): e},
          ];

/// [examples] of `forAll2`–`forAll4`, each split into its [parts], as maps
/// from label to value.
List<Map<String, Object?>>? _examples<E>(
  List<String>? labels,
  List<E>? examples,
  List<Object?> Function(E example) parts,
) =>
    examples == null
        ? null
        : [
            for (final e in examples)
              {
                for (final (i, value) in parts(e).indexed)
                  _labelAt(labels, i): value,
              },
          ];
