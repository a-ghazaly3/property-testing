import 'dart:convert';

import '../core/choice.dart';
import 'format.dart';

/// The platform this program was compiled for: `vm`, `js`, or `wasm`
/// (spec §4.2).
///
/// `vm` is the Dart VM. `js` is dart2js, where an `int` is a double.
/// `wasm` is dart2wasm.
String get currentPlatform {
  if (const bool.fromEnvironment('dart.library.io')) return 'vm';
  if (intsAreDoubles) return 'js';
  return 'wasm';
}

/// The record's `kind` for a property declared by [declarer].
///
/// `forAll1` to `forAll4` share `forAll`. `law1` to `law4` share `law`.
String recordKind(String declarer) {
  if (declarer.startsWith('forAll')) return 'forAll';
  if (declarer.startsWith('law')) return 'law';
  if (declarer == 'stateful') return 'stateful';
  return 'property';
}

/// One `SHERIFF/1` line (spec §4.2).
///
/// [status] is `passed`, `failed`, or `healthCheck`. [verdict] and [wording]
/// are set only when the property passed. [failure] is set only when it
/// failed, and [healthCheck] only for a health check. [statistics] is what
/// `collect`, `classify` and `cover` recorded, empty when they recorded
/// nothing. [exhaustive] is `evidence.exhaustive`, set when the exhaust
/// phase ran.
String sheriffRecord({
  required String property,
  required String kind,
  required String status,
  String? verdict,
  String? wording,
  required int cases,
  required int invalid,
  required int seed,
  required String platform,
  Map<String, Object?>? failure,
  Map<String, Object?>? healthCheck,
  Map<String, Object?>? statistics,
  Map<String, Object?>? exhaustive,
}) {
  return 'SHERIFF/1 ${jsonEncode(<String, Object?>{
        'schema': 1,
        'property': property,
        'kind': kind,
        'status': status,
        'verdict': verdict,
        'wording': wording,
        'evidence': <String, Object?>{
          'cases': cases,
          'invalid': invalid,
          'seed': seedText(seed),
          'platform': platform,
          'exhaustive': exhaustive,
        },
        'failure': failure,
        'statistics': statistics ??
            <String, Object?>{
              'collect': <String, Object?>{},
              'classify': <String, Object?>{},
              'cover': <Object?>[],
            },
        'healthCheck': healthCheck,
      })}';
}

/// The `failure` object (spec §4.2).
///
/// [cases] is the count in `Falsified after N cases`. [draws] contribute
/// only their depth-0 values, as in the human report. A stateful property
/// gives [steps], the step texts, and [stepFailure], how the last step
/// failed, and no draws. [notes] are the case's notes, in full.
Map<String, Object?> failureRecord({
  required Object error,
  required List<({String label, String value, int depth})> draws,
  required int cases,
  required int shrinks,
  required String? reproduce,
  List<String>? steps,
  String? stepFailure,
  List<String> notes = const [],
}) {
  return <String, Object?>{
    'error': error.toString().trimRight(),
    'errorType': '${error.runtimeType}',
    'counterexample': [
      for (final draw in draws)
        if (draw.depth == 0)
          <String, Object?>{'label': draw.label, 'value': draw.value},
    ],
    'steps': steps,
    'stepFailure': stepFailure,
    'notes': notes,
    'casesBeforeFailure': cases,
    'shrinks': shrinks,
    'reproduce': reproduce,
  };
}

/// The `healthCheck` object (spec §4.2). [message] is the health-check text.
Map<String, Object?> healthRecord(String message) => <String, Object?>{
      'message': message,
    };
