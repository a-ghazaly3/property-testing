import 'deputy_command.dart';

/// `deputy brief`: prints the brief for one target (spec §6.4, §10.2).
/// Ticket B11 builds it.
class BriefCommand extends PlannedCommand {
  BriefCommand(super.session);

  @override
  String get name => 'brief';

  @override
  String get description =>
      'Print the brief for one file: the task, the rules, the source, the '
      'scan result and the sheriff API sheet.\n\n'
      'For an agent already in a session: read the brief, write the tests, '
      'then run `deputy verify`.';

  @override
  String get arguments => '<file>';

  @override
  List<String> get examples => ['deputy brief lib/cart.dart'];
}
