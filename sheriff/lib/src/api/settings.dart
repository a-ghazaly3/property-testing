import '../core/test_case.dart';
import '../gen/generator.dart';
import '../stateful/stateful.dart';
import 'property.dart';

/// How sheriff runs one property: how many cases, which seed, how hard to
/// shrink, and how much to print.
///
/// Pass it to [property], [forAll1]–[forAll4] or [stateful]:
///
/// ```dart
/// property('sorting twice changes nothing', (t) {
///   final xs = t.draw(lists(integers()), label: 'xs');
///   final once = [...xs]..sort();
///   expect([...once]..sort(), once);
/// }, settings: const Settings(runs: 500));
/// ```
///
/// On the VM, the environment variables `SHERIFF_SEED` (hex) and
/// `SHERIFF_RUNS` override [seed] and [runs], and `SHERIFF_REPORT=json`
/// makes every property print one `SHERIFF/1` JSON record. Under
/// `flutter test`, the same names also work as `--dart-define` values. When
/// both are set, the environment variable wins. On the web, settings come
/// only from code.
final class Settings {
  /// Settings for a property. Every argument has a default, so
  /// `const Settings()` is the same as passing no settings.
  const Settings({
    this.runs = 100,
    this.seed,
    this.maxShrinks = 500,
    this.maxSteps = 50,
    this.phases = Phase.values,
    this.verbosity = Verbosity.normal,
    this.deadline,
    this.database,
  });

  /// How many valid cases the generate phase runs, unless one fails first.
  ///
  /// Cases rejected by [TestCase.assume] or [Generator.where] don't count.
  final int runs;

  /// The seed for the random source, or `null` for a fresh seed on each run.
  ///
  /// A seed gives the same random sequence on the VM, on JS and on wasm. The
  /// report gives the seed each run used.
  final int? seed;

  /// The most shrink steps sheriff accepts on a failing case before it
  /// reports the simplest case found so far.
  final int maxShrinks;

  /// In a [stateful] property, the most steps one case runs.
  ///
  /// Each case runs a random sequence of up to this many actions. A failing
  /// sequence is shrunk to a shorter one. At least 1: below that, [stateful]
  /// throws an [ArgumentError] that gives the fix. Other properties ignore
  /// it.
  final int maxSteps;

  /// The longest one case's body may take, or `null` for no limit.
  ///
  /// A case that takes longer fails with a deadline error, which is shrunk
  /// like any other failure.
  final Duration? deadline;

  /// Whether failures are saved and replayed first on the next run (the
  /// failure database), or `null` to leave it to the environment: on on the
  /// VM unless `SHERIFF_DB=off`, and off on the web.
  final bool? database;

  /// Which phases run, in their fixed order. See [Phase].
  final List<Phase> phases;

  /// How much a property prints. See [Verbosity].
  final Verbosity verbosity;
}

/// One phase of running a property. They always run in this order.
enum Phase {
  /// Replays the case in the property's `reproduce:` string. When one is
  /// given, nothing else runs.
  reproduce,

  /// Runs each of the property's `examples:`.
  explicit,

  /// Replays the failures the failure database saved for this property.
  reuse,

  /// Checks every input within the generators' bounds, up to the budget of
  /// the property's `exhaustive:` argument. It runs only when that argument
  /// is given.
  exhaust,

  /// Draws random cases until [Settings.runs] valid ones pass, or one fails.
  generate,

  /// Hill-climbs on the scores cases gave `TestCase.target`, when any did.
  target,

  /// Shrinks a failing case to a simpler one that still fails the same way.
  shrink,
}

/// How much a property prints.
enum Verbosity {
  /// In v0.1, the same as [normal].
  quiet,

  /// The default. A passing property prints nothing. A failing one reports
  /// its counterexample and how to reproduce it.
  normal,

  /// Also reports on properties that pass: the verdict's wording, and the
  /// counts from `TestCase.collect`, `TestCase.classify` and
  /// `TestCase.cover`.
  verbose,
}

/// Turns on the exhaust phase: sheriff checks every input within the
/// generators' bounds, up to a [budget] of cases.
///
/// If the whole space fits in the budget and every case passes, the property
/// gets the exhaustive verdict: it held for every input within those bounds,
/// and the report names the bounds for each label. If the budget runs out
/// first, the verdict stays tested, and the report says how much of the
/// space was covered.
///
/// ```dart
/// forAll2('merging sorted lists keeps them sorted',
///     lists(integers(min: 0, max: 9), maxLength: 3),
///     lists(integers(min: 0, max: 9), maxLength: 3),
///     (a, b) {
///   final merged = merge(a..sort(), b..sort());
///   expect(isSorted(merged), isTrue);
/// }, exhaustive: const Exhaustive(budget: 2000000));
/// ```
///
/// Every draw must be bounded, for example `integers(min: 0, max: 9)` or
/// `lists(..., maxLength: 3)`. An unbounded draw fails with a message that
/// names its label and the bound to add. An integer draw with more than 64
/// values is checked at its representative values (its bounds, the values
/// next to them, and -1, 0 and 1 when in range), and the verdict names them.
///
/// [maxSteps] and [mergeStates] are for stateful exhaustive search, which
/// `stateful` doesn't take yet.
final class Exhaustive {
  /// Exhaustive settings. Every argument has a default.
  const Exhaustive({
    this.budget = 100000,
    this.maxSteps = 5,
    this.mergeStates = true,
  });

  /// The most cases the exhaust phase runs. A case pruned by an `assume` or
  /// a `where` counts as explored.
  final int budget;

  /// In a `stateful` test, the longest action sequence checked. Every
  /// sequence up to this many steps is checked.
  final int maxSteps;

  /// In a `stateful` test, whether a model state already reached in the same
  /// or fewer steps is explored again. When `true`, it isn't, and the report
  /// says the states were merged by model.
  final bool mergeStates;
}
