import '../core/case.dart';

/// What `collect` recorded over a run's valid cases (spec §4.2).
///
/// Only valid cases count: rejected cases, cases that overran, and the
/// failing case don't.
final class Statistics {
  int _cases = 0;
  final Map<String, Map<String, int>> _collect = {};

  /// How many valid cases were added.
  int get cases => _cases;

  /// Adds what the valid case [t] recorded.
  void add(ConcreteTestCase t) {
    _cases++;
    for (final (:label, :value) in t.collected) {
      final counts = _collect.putIfAbsent(label, () => {});
      final key = '$value';
      counts[key] = (counts[key] ?? 0) + 1;
    }
  }

  /// The record's `statistics` object: for each `collect` label, how many
  /// times each value was collected, as `{"length": {"0": 12, "1": 30}}`.
  Map<String, Object?> toJson() => <String, Object?>{
        'collect': <String, Object?>{
          for (final MapEntry(key: label, value: counts) in _collect.entries)
            label: <String, Object?>{...counts},
        },
        'classify': <String, Object?>{},
        'cover': <Object?>[],
      };

  /// The lines a verbose passing run prints after its wording, one per
  /// label, such as `  length: 0 (12), 1 (30)`. Values are listed from
  /// most to least collected.
  List<String> lines() => [
        for (final MapEntry(key: label, value: counts) in _collect.entries)
          '  $label: ${_byCount(counts)}',
      ];
}

String _byCount(Map<String, int> counts) {
  // Ties keep the order values were first collected in.
  final entries = counts.entries.indexed.toList()
    ..sort((a, b) {
      final byCount = b.$2.value.compareTo(a.$2.value);
      return byCount != 0 ? byCount : a.$1.compareTo(b.$1);
    });
  return entries.map((e) => '${e.$2.key} (${e.$2.value})').join(', ');
}
