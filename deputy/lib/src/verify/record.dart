import 'dart:convert';

/// One `SHERIFF/1` record: what a property printed about its run when
/// `SHERIFF_REPORT=json` (spec §4.2).
///
/// Read tolerantly: unknown keys are ignored, and a missing field, or one of
/// the wrong type, reads as null. [json] keeps the record as printed.
class SheriffRecord {
  SheriffRecord(this.json);

  /// What starts every record line.
  static const prefix = 'SHERIFF/1 ';

  /// The record [line] holds, or null when it isn't one: it doesn't start
  /// with [prefix], or what follows isn't a JSON object.
  static SheriffRecord? tryParse(String line) {
    final text = line.trim();
    if (!text.startsWith(prefix)) return null;
    try {
      final json = jsonDecode(text.substring(prefix.length));
      return json is Map<String, Object?> ? SheriffRecord(json) : null;
    } on FormatException {
      return null;
    }
  }

  /// The record as sheriff printed it, unknown keys included.
  final Map<String, Object?> json;

  /// The property's own description, without its groups' names.
  String? get property => _string(json, 'property');

  /// `property`, `forAll`, `law` or `stateful`.
  String? get kind => _string(json, 'kind');

  /// `passed`, `failed` or `healthCheck`.
  String? get status => _string(json, 'status');

  /// `tested` or `exhaustive` when the property passed, otherwise null.
  String? get verdict => _string(json, 'verdict');

  /// The verdict sentence (spec §4.3), or null.
  String? get wording => _string(json, 'wording');

  Map<String, Object?>? get _evidence => _map(json, 'evidence');

  /// The valid cases that passed.
  int? get cases => _int(_evidence, 'cases');

  /// The seed, as 8 lowercase hex digits.
  String? get seed => _string(_evidence, 'seed');

  /// `vm`, `js` or `wasm`.
  String? get platform => _string(_evidence, 'platform');

  /// How the property failed, or null unless [status] is `failed`.
  SheriffFailure? get failure {
    final failure = _map(json, 'failure');
    return failure == null ? null : SheriffFailure(failure);
  }

  /// The health check's message, or null unless [status] is `healthCheck`.
  String? get healthCheck => _string(_map(json, 'healthCheck'), 'message');
}

/// The `failure` object of a [SheriffRecord].
class SheriffFailure {
  SheriffFailure(this.json);

  final Map<String, Object?> json;

  /// The thrown value's `toString()`.
  String? get error => _string(json, 'error');

  /// The thrown value's type, e.g. `TestFailure`.
  String? get errorType => _string(json, 'errorType');

  /// The shrunk inputs, in draw order, as `toString()` text. Empty for a
  /// stateful property, whose case is in [steps].
  List<({String label, String value})> get counterexample => [
    for (final entry in _list(json, 'counterexample'))
      if (entry case {'label': final String label, 'value': final String value})
        (label: label, value: value),
  ];

  /// A stateful property's steps, in order and in full (never cut), or null
  /// for every other kind. deputy treats each one as opaque text.
  List<String>? get steps => json['steps'] is List
      ? _list(json, 'steps').whereType<String>().toList()
      : null;

  /// The line that says how a stateful case failed, e.g. `invariant 'count
  /// matches model' failed after step 12`, or null.
  String? get stepFailure => _string(json, 'stepFailure');

  /// What the property recorded with `note`.
  List<String> get notes => _list(json, 'notes').whereType<String>().toList();

  /// The `N` in `Falsified after N cases`.
  int? get casesBeforeFailure => _int(json, 'casesBeforeFailure');

  /// The `M` in `shrunk M times`.
  int? get shrinks => _int(json, 'shrinks');

  /// The `sheriff1:` string that replays the failing case.
  String? get reproduce => _string(json, 'reproduce');

  Map<String, Object?> toJson() => {
    'error': error,
    'errorType': errorType,
    'counterexample': [
      for (final c in counterexample) {'label': c.label, 'value': c.value},
    ],
    'steps': steps,
    'stepFailure': stepFailure,
    'notes': notes,
    'casesBeforeFailure': casesBeforeFailure,
    'shrinks': shrinks,
    'reproduce': reproduce,
  };
}

String? _string(Map<String, Object?>? json, String key) =>
    json?[key] is String ? json![key]! as String : null;

int? _int(Map<String, Object?>? json, String key) =>
    json?[key] is int ? json![key]! as int : null;

Map<String, Object?>? _map(Map<String, Object?>? json, String key) =>
    json?[key] is Map<String, Object?>
    ? json![key]! as Map<String, Object?>
    : null;

List<Object?> _list(Map<String, Object?>? json, String key) =>
    json?[key] is List ? json![key]! as List<Object?> : const [];
