import 'package:args/command_runner.dart';

import 'commands/approve.dart';
import 'commands/brief.dart';
import 'commands/deputy_command.dart';
import 'commands/doctor.dart';
import 'commands/generate.dart';
import 'commands/init.dart';
import 'commands/prove.dart';
import 'commands/scan.dart';
import 'commands/verify.dart';
import 'errors.dart';
import 'host.dart';
import 'output.dart';

/// Runs deputy with [args] in [host] and returns the exit code.
///
/// Every outcome goes through [Output]: with `--json`, stdout gets exactly one
/// JSON document, a result, an error or help, whatever happens.
Future<int> runDeputy(List<String> args, Host host) async {
  final output = Output(host, json: wantsJson(args));
  final runner = DeputyRunner(Session(host, output));
  final command = runner.commandName(args);
  try {
    final code = await runner.run(args) ?? ExitCodes.ok;
    if (output.json && !output.documentWritten) {
      throw StateError('deputy ${command ?? ''} wrote no JSON document.');
    }
    return code;
  } on UsageException catch (e) {
    output.error(
      DeputyException(
        ErrorCode.usageInvalid,
        e.message,
        hint: command == null || command == 'help'
            ? 'Run `deputy --help` to see the commands.'
            : 'Run `deputy $command --help` to see its options and an '
                  'example.',
      ),
      command: command,
    );
    return ExitCodes.usage;
  } on DeputyException catch (e) {
    output.error(e, command: command);
    return e.exitCode;
  } catch (e, stack) {
    output.log('deputy: unexpected error: $e\n$stack');
    final error = DeputyException(
      ErrorCode.internalError,
      'deputy hit an unexpected error: $e',
      hint:
          'This is a bug in deputy. Report it at '
          'https://github.com/a-ghazaly3/property-testing/issues with the '
          'command you ran and its output.',
    );
    if (output.documentWritten) {
      output.log(error.toString());
    } else {
      output.error(error, command: command);
    }
    return ExitCodes.internal;
  }
}

/// Whether [args] ask for JSON output. Read before parsing, so a usage error
/// is reported as JSON too.
bool wantsJson(List<String> args) =>
    args.takeWhile((a) => a != '--').contains('--json');

/// deputy's commands (spec §6.1).
class DeputyRunner extends CommandRunner<int> {
  DeputyRunner(this.session)
    : super(
        'deputy',
        'deputy hands property-test work on a Dart package to an AI agent, '
            'then checks the agent\'s output with sheriff.',
        usageLineLength: 80,
      ) {
    argParser.addFlag('json', negatable: false, help: jsonHelp);
    // `deputy help <command> --json` must parse too.
    commands['help']!.argParser.addFlag('json', negatable: false, hide: true);
    for (final command in [
      InitCommand(session),
      DoctorCommand(session),
      ScanCommand(session),
      BriefCommand(session),
      GenerateCommand(session),
      VerifyCommand(session),
      ApproveCommand(session),
      ProveCommand(session),
    ]) {
      addCommand(command);
    }
  }

  final Session session;

  @override
  String get usageFooter => '''

Every command takes --json: one JSON document on stdout, logs on stderr.
Exit codes:
  0   everything ran and passed
  1   a test failed (a property found a counterexample, or a plain test)
  2   the tests don't compile or load (with --agent: after `rounds` rounds)
  3   a guard or property-lock violation
  4   a blocking problem in the setup (no package, a missing SDK, a failed tool)
  64  a usage error: fix the command line or deputy.yaml
  70  a bug in deputy

Example:
  deputy init''';

  @override
  void printUsage() => session.output.help(usage);

  /// The command [args] name, or null when there's none, or it's unknown.
  String? commandName(List<String> args) {
    for (final arg in args) {
      if (arg == '--') return null;
      if (arg.startsWith('-')) continue;
      return commands.containsKey(arg) ? arg : null;
    }
    return null;
  }
}
