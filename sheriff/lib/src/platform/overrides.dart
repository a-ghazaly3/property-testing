/// Values taken from `SHERIFF_SEED`, `SHERIFF_RUNS` and `SHERIFF_REPORT`
/// (spec §2.3).
///
/// A null [seed] or [runs] means that setting was not overridden.
final class SheriffOverrides {
  /// Overrides parsed from the environment, or none.
  const SheriffOverrides({this.seed, this.runs, this.reportJson = false});

  /// The seed from `SHERIFF_SEED`, when it was set.
  final int? seed;

  /// The run count from `SHERIFF_RUNS`, when it was set.
  final int? runs;

  /// Whether `SHERIFF_REPORT` is `json`.
  final bool reportJson;
}

/// The overrides from an environment map and any `--dart-define` values.
///
/// A set environment variable wins over the define of the same name. An
/// empty string counts as unset. [defineSeed], [defineRuns] and
/// [defineReport] are the `String.fromEnvironment` results, `''` when unset.
SheriffOverrides overridesFrom({
  String? envSeed,
  String? envRuns,
  String? envReport,
  String defineSeed = '',
  String defineRuns = '',
  String defineReport = '',
}) {
  return parseOverrides(
    seed: _first(envSeed, defineSeed),
    runs: _first(envRuns, defineRuns),
    report: _first(envReport, defineReport),
  );
}

String? _first(String? fromEnv, String fromDefine) {
  if (fromEnv != null && fromEnv.trim().isNotEmpty) return fromEnv;
  if (fromDefine.trim().isNotEmpty) return fromDefine;
  return null;
}

/// Parses the override strings.
///
/// A null or empty string means the variable was unset. [seed] is hex,
/// with an optional `0x`. [runs] is a positive decimal integer.
/// [report], when set, is `json`.
///
/// Throws an [ArgumentError] naming the variable and a value that works.
SheriffOverrides parseOverrides({String? seed, String? runs, String? report}) {
  return SheriffOverrides(
    seed: _parseSeed(seed),
    runs: _parseRuns(runs),
    reportJson: _parseReport(report),
  );
}

int? _parseSeed(String? raw) {
  final text = _blank(raw);
  if (text == null) return null;
  final hex =
      text.startsWith('0x') || text.startsWith('0X') ? text.substring(2) : text;
  final value = int.tryParse(hex, radix: 16);
  if (value == null || hex.isEmpty) {
    throw ArgumentError(
      "SHERIFF_SEED is '$text', and a seed is hex.\n"
      '    SHERIFF_SEED=1a2b3c4d',
    );
  }
  return value;
}

int? _parseRuns(String? raw) {
  final text = _blank(raw);
  if (text == null) return null;
  final value = int.tryParse(text);
  if (value == null || value < 1) {
    throw ArgumentError(
      "SHERIFF_RUNS is '$text', and a run count is a positive integer.\n"
      '    SHERIFF_RUNS=100',
    );
  }
  return value;
}

bool _parseReport(String? raw) {
  final text = _blank(raw);
  if (text == null) return false;
  if (text == 'json') return true;
  throw ArgumentError(
    "SHERIFF_REPORT is '$text'. Leave it unset, or set it to json.\n"
    '    SHERIFF_REPORT=json',
  );
}

String? _blank(String? raw) {
  if (raw == null) return null;
  final text = raw.trim();
  return text.isEmpty ? null : text;
}
