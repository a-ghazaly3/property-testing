import 'overrides.dart';

/// The environment overrides for this run.
///
/// On the web this is empty: settings come only from code (spec §2.3).
/// The VM library reads the environment variables and `--dart-define`s.
SheriffOverrides readEnvironment() => const SheriffOverrides();
