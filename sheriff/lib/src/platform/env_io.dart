import 'dart:io';

import 'overrides.dart';

/// The environment overrides for this run (spec §2.3).
///
/// An environment variable wins over a `--dart-define` of the same name.
/// `String.fromEnvironment` is how a `flutter test --dart-define` reaches
/// the test isolate.
SheriffOverrides readEnvironment() {
  final env = Platform.environment;
  return overridesFrom(
    envSeed: env['SHERIFF_SEED'],
    envRuns: env['SHERIFF_RUNS'],
    envReport: env['SHERIFF_REPORT'],
    envDatabase: env['SHERIFF_DB'],
    defineSeed: const String.fromEnvironment('SHERIFF_SEED'),
    defineRuns: const String.fromEnvironment('SHERIFF_RUNS'),
    defineReport: const String.fromEnvironment('SHERIFF_REPORT'),
    defineDatabase: const String.fromEnvironment('SHERIFF_DB'),
    filesAvailable: true,
  );
}
