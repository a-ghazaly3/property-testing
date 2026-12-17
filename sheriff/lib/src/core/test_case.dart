import '../api/property.dart';
import '../api/settings.dart';
import '../gen/generator.dart';

/// One run of a property's body: the source of every value the body draws.
///
/// sheriff hands a `TestCase` to the body of a [property] (usually named
/// `t`). Every random decision goes through it as a recorded choice, so a
/// failing case can be shrunk to a simpler one and replayed exactly from its
/// reproduce string.
///
/// ```dart
/// property('reverse twice is identity', (t) {
///   final xs = t.draw(lists(integers()), label: 'xs');
///   expect(xs.reversed.toList().reversed.toList(), xs);
/// });
/// ```
///
/// sheriff creates test cases. Code outside sheriff only calls them.
abstract interface class TestCase {
  /// Draws a value from [generator], recording the choices it makes.
  ///
  /// [label] names the value in the failure report, as in `xs = [0, -1]`.
  /// Unlabelled draws show up as `draw 1`, `draw 2`, and so on, so give every
  /// draw a label.
  ///
  /// ```dart
  /// final n = t.draw(integers(min: 0, max: 9), label: 'n');
  /// ```
  ///
  /// Await everything inside the property body: a draw after the case has
  /// ended throws a [StateError].
  T draw<T>(Generator<T> generator, {String? label});

  /// Rejects this case when [condition] is false.
  ///
  /// A rejected case doesn't count toward [Settings.runs], and it isn't a
  /// failure. Prefer a bounded generator, such as `integers(min: 1)`, to
  /// rejecting most cases: a property that rejects too many fails its health
  /// check.
  ///
  /// ```dart
  /// final xs = t.draw(lists(integers()), label: 'xs');
  /// t.assume(xs.isNotEmpty);
  /// ```
  ///
  /// The top-level [assume] does the same in a [law1]–[law4] body, which has
  /// no test case.
  void assume(bool condition);

  /// Adds [message] to the failure report if this case fails.
  void note(String message);

  /// Counts how often each [value] occurs, under [label].
  ///
  /// The counts appear in the property's statistics. They help to check that
  /// the generators produce the inputs the property needs.
  ///
  /// ```dart
  /// t.collect(xs.length, label: 'length');
  /// ```
  void collect(Object? value, {String label = 'collect'});

  /// Counts how often [condition] holds, under [label].
  ///
  /// ```dart
  /// t.classify(xs.isEmpty, 'empty');
  /// ```
  void classify(bool condition, String label);

  /// Fails the property if [condition] holds in fewer than [percent] percent
  /// of its cases.
  ///
  /// [percent] runs from 0 to 100. Use it to make sure an important kind of
  /// input is generated often enough.
  ///
  /// ```dart
  /// t.cover(10, xs.length > 5, 'long lists');
  /// ```
  void cover(double percent, bool condition, String label);
}
