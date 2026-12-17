import 'deputy_command.dart';

/// `deputy prove`: proves the laws in a test file with Lean (design §8).
/// A stretch goal: stream C builds it.
class ProveCommand extends PlannedCommand {
  ProveCommand(super.session);

  @override
  String get name => 'prove';

  @override
  String get summary => 'Not yet available: prove the laws in test files.';

  @override
  String get description =>
      'Not yet available. Prove the laws in the given test files with Lean, '
      'and check that the proven model matches the Dart code.';

  @override
  String get arguments => '<test file>...';

  @override
  List<String> get examples => ['deputy prove test/sheriff/discount_test.dart'];
}
