import 'deputy_command.dart';

/// `deputy doctor`: reports everything that blocks a run (spec §10.2).
/// Ticket B11 builds it.
class DoctorCommand extends PlannedCommand {
  DoctorCommand(super.session);

  @override
  String get name => 'doctor';

  @override
  String get description =>
      'Check the setup: the Dart and Flutter SDKs, sheriff in the package, a '
      'clean git work tree, the agent CLI, and the skills.\n\n'
      'Each check reports ok, warn or fail, with a hint. Exits with 4 when a '
      'check blocks a run.';

  @override
  String get arguments => '';

  @override
  bool get takesArguments => false;

  @override
  List<String> get examples => ['deputy doctor', 'deputy doctor --json'];
}
