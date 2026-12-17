import '../config.dart';
import 'deputy_command.dart';

/// `deputy generate`: briefs an agent, then verifies what it wrote
/// (spec §6.4, §6.5). Tickets B4 and B5 build it.
class GenerateCommand extends PlannedCommand {
  GenerateCommand(super.session) {
    argParser
      ..addOption(
        'agent',
        help: 'The agent to run (default: `agent` in deputy.yaml).',
        allowed: [for (final agent in AgentName.values) agent.name],
      )
      ..addOption(
        'rounds',
        help:
            'How many times compile errors go back to the agent (default: '
            '`rounds` in deputy.yaml, 3).',
        valueHelp: 'n',
      );
  }

  @override
  String get name => 'generate';

  @override
  String get description =>
      'Brief an agent to write sheriff properties for the given files, then '
      'verify its tests.\n\n'
      'The agent may write only under test/. deputy undoes any other change '
      'and exits with 3.';

  @override
  String get arguments => '<file>...';

  @override
  List<String> get examples => ['deputy generate lib/cart.dart --agent claude'];
}
