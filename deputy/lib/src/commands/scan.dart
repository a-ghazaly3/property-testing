import 'deputy_command.dart';

/// `deputy scan`: static analysis of the targets, no AI (spec §6.3).
/// Ticket B2 builds it.
class ScanCommand extends PlannedCommand {
  ScanCommand(super.session);

  @override
  String get name => 'scan';

  @override
  String get description =>
      'Find the declarations in the given files and directories, and suggest '
      'a property pattern and the strongest verdict each could reach. No AI '
      'is involved.\n\n'
      'Writes .dart_tool/deputy/scan.json.';

  @override
  String get arguments => '<file|dir>...';

  @override
  List<String> get examples => [
    'deputy scan lib/cart.dart',
    'deputy scan lib/ --json',
  ];
}
