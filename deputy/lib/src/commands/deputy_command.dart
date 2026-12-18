import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import '../config.dart';
import '../errors.dart';
import '../host.dart';
import '../output.dart';

/// What every command shares: the host it runs in and the output it writes.
class Session {
  Session(this.host, this.output);

  final Host host;
  final Output output;
}

/// The help text for `--json`, the same on every command.
const jsonHelp = 'Print one JSON document on stdout. Logs go to stderr.';

/// A deputy command: takes `--json`, prints its result through [Output], and
/// shows an example in `--help`.
abstract class DeputyCommand extends Command<int> {
  DeputyCommand(this.session) {
    argParser.addFlag('json', negatable: false, help: jsonHelp);
  }

  final Session session;

  /// Wrapped at 80 columns, like the top-level usage.
  @override
  final ArgParser argParser = ArgParser(usageLineLength: 80);

  Host get host => session.host;
  Output get output => session.output;

  /// What follows `deputy <name>` in the usage line, e.g. `<file|dir>...`.
  String get arguments;

  /// Example invocations, shown at the end of `--help`.
  List<String> get examples;

  @override
  String get invocation => [
    'deputy',
    name,
    if (arguments.isNotEmpty) arguments,
    '[options]',
  ].join(' ');

  @override
  String get usageFooter =>
      '\n${examples.length == 1 ? 'Example' : 'Examples'}:\n'
      '${examples.map((e) => '  $e').join('\n')}';

  @override
  void printUsage() => output.help(usage, command: name);

  @override
  Future<int> run() async {
    final result = await execute();
    output.result(result);
    return result.exitCode;
  }

  /// Does the command's work. Throws [DeputyException] to report an error.
  Future<CommandResult> execute();

  /// The `--rounds` option, or `rounds` from [config] without it.
  int roundsOption(DeputyConfig config) {
    final text = argResults!.option('rounds');
    if (text == null) return config.rounds;
    final rounds = int.tryParse(text);
    if (rounds == null || rounds < 0) {
      throw usageError(
        '--rounds must be a whole number, 0 or more, e.g. `--rounds 3`, but '
        'it is "$text".',
      );
    }
    return rounds;
  }

  /// A `usage.invalid` error for this command.
  DeputyException usageError(String message) => DeputyException(
    ErrorCode.usageInvalid,
    message,
    hint: 'Run `deputy $name --help` to see its options and an example.',
  );
}

/// A command from spec §6.1 that has its flags and help but isn't built yet.
/// It fails with `command.not_implemented`.
abstract class PlannedCommand extends DeputyCommand {
  PlannedCommand(super.session);

  @override
  Future<CommandResult> execute() async => throw notImplemented();

  /// The `command.not_implemented` error for this command.
  DeputyException notImplemented() {
    final working = runner!.commands.values
        .where((c) => c is DeputyCommand && c is! PlannedCommand)
        .map((c) => '`deputy ${c.name}`')
        .join(', ');
    return DeputyException(
      ErrorCode.commandNotImplemented,
      '`deputy $name` is not implemented yet.',
      hint:
          'This version of deputy runs only $working. A newer one may have '
          '`deputy $name`: `dart pub global activate --source git '
          'https://github.com/a-ghazaly3/property-testing.git --git-path '
          'deputy`.',
    );
  }
}
