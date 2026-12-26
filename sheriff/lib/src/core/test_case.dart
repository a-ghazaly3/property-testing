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
///
/// [assume], [note], [collect], [classify] and [cover] in one example,
/// from `example/insight.dart`:
///
/// {@example /example/insight.dart}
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
  ///
  /// A property that draws several values and compares two calls, from
  /// `example/monotonic.dart`:
  ///
  /// {@example /example/monotonic.dart}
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
  void assume(bool condition);

  /// Adds [message] to the failure report, if this case is the one
  /// reported.
  ///
  /// Use it for values the report doesn't show by itself, such as an
  /// intermediate result. A passing property prints nothing, notes included.
  /// The report lists each note after the drawn values:
  ///
  /// ```text
  /// Falsified after 3 cases, shrunk 5 times.
  ///   xs = [0, -1]
  ///   note: sorted = [-1, 0]
  /// ```
  ///
  /// ```dart
  /// final sorted = [...xs]..sort();
  /// t.note('sorted = $sorted');
  /// ```
  void note(String message);

  /// Counts [value] under [label], to show how the generated cases are
  /// spread.
  ///
  /// sheriff counts each distinct value, by its `toString()`, over the
  /// valid cases. A passing property prints the counts only with
  /// `Verbosity.verbose`, and the `SHERIFF/1` record carries them in
  /// `statistics.collect`. Counting doesn't change which cases are drawn.
  ///
  /// ```dart
  /// final xs = t.draw(lists(integers()), label: 'xs');
  /// t.collect(xs.length, label: 'length');
  /// ```
  void collect(Object? value, {String label = 'collect'});

  /// Counts the valid cases in which [condition] held, under [label].
  ///
  /// Like [collect], it shows how the generated cases are spread, and it
  /// doesn't change which cases are drawn. The `SHERIFF/1` record carries
  /// the counts in `statistics.classify`.
  ///
  /// ```dart
  /// t.classify(xs.isEmpty, 'empty');
  /// ```
  void classify(bool condition, String label);

  /// Asks that [condition] holds in at least [percent] percent of the valid
  /// cases, under [label].
  ///
  /// When a run ends with fewer, the property fails with a
  /// `HealthCheckFailure`: the generated cases didn't cover what the
  /// property needs, whatever the code under test does. Ask for well below
  /// what the generators usually give, since the count varies with the
  /// seed. [percent] is from 0 to 100.
  ///
  /// ```dart
  /// t.cover(10, xs.length > 5, 'long lists');
  /// ```
  void cover(double percent, bool condition, String label);

  /// Records [score] for this case, for sheriff to maximise under [label].
  ///
  /// After the random cases, the target phase changes the best-scoring case
  /// a little at a time, keeping changes that raise the score, to reach
  /// inputs random cases rarely do: the longest queue, the largest total.
  /// Calling it twice with one [label] keeps the higher score.
  ///
  /// ```dart
  /// final orders = t.draw(lists(integers(min: 1, max: 100)), label: 'orders');
  /// t.target(orders.fold(0, (a, b) => a + b).toDouble(), label: 'total');
  /// ```
  ///
  /// [score] must be finite: NaN or an infinity is a misuse error.
  void target(double score, {String label = 'target'});
}
