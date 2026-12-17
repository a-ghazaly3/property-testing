import '../config.dart';
import 'deputy_command.dart';

/// `deputy verify`: formats, analyzes and runs the property tests, checks the
/// property lock, and reports (spec §6.7). Tickets B6 and B7 build it.
class VerifyCommand extends PlannedCommand {
  VerifyCommand(super.session) {
    argParser
      ..addOption(
        'agent',
        help:
            'Send compile errors and failures to this agent. Without it, '
            'verify calls no agent.',
        allowed: [for (final agent in AgentName.values) agent.name],
      )
      ..addOption(
        'rounds',
        help:
            'How many times compile errors go back to the agent (default: '
            '`rounds` in deputy.yaml, 3).',
        valueHelp: 'n',
      )
      ..addFlag(
        'triage',
        defaultsTo: true,
        help: 'Ask the agent to classify each failed property.',
      );
  }

  @override
  String get name => 'verify';

  @override
  String get description =>
      'Format, analyze and run the property tests, check the property lock, '
      'and report.\n\n'
      'Without test files, verify runs every test under `tests` from '
      'deputy.yaml. Exits with 1 when a property fails.';

  @override
  String get arguments => '[<test file>...]';

  @override
  List<String> get examples => [
    'deputy verify --json',
    'deputy verify test/sheriff/cart_test.dart --agent claude --rounds 2',
  ];
}
