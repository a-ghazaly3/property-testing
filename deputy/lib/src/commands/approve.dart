import '../output.dart';
import 'deputy_command.dart';

/// `deputy approve`: a person approves a change to a failed property
/// (spec §10.2, D28). Ticket B7 builds it.
///
/// It already refuses to run without an interactive terminal, so an agent's
/// shell can't approve its own change.
class ApproveCommand extends PlannedCommand {
  ApproveCommand(super.session);

  @override
  String get name => 'approve';

  @override
  String get description =>
      'Show how a failed property changed since it was locked, and ask a '
      'person to approve the change.\n\n'
      'Runs only in an interactive terminal: an agent cannot approve its own '
      'change.';

  @override
  String get arguments => '<id>';

  @override
  List<String> get examples => [
    'deputy approve <id>    # the id from a property.changed_after_failure '
        'error',
  ];

  @override
  Future<CommandResult> execute() async {
    output.requireTerminal(
      step: '`deputy approve`',
      hint:
          'Ask a person to review the change and run `deputy approve <id>` '
          'in their own terminal.',
    );
    return super.execute();
  }
}
