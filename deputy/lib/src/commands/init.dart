import 'dart:io';

import 'package:path/path.dart' as p;

import '../config.dart';
import '../errors.dart';
import '../host.dart';
import '../output.dart';
import '../package.dart';
import 'deputy_command.dart';

/// `deputy init`: writes `deputy.yaml` and adds sheriff as a git
/// dev-dependency (spec §6.1). Running it again changes nothing that's
/// already set up.
class InitCommand extends DeputyCommand {
  InitCommand(super.session) {
    argParser
      ..addOption(
        'agent',
        help:
            'The agent to write into a new deputy.yaml (default: claude). '
            'An existing deputy.yaml is never changed.',
        allowed: [for (final agent in AgentName.values) agent.name],
        allowedHelp: {
          'claude': 'Claude Code, run headless.',
          'print': 'Write the brief and stop, for any agent.',
          'custom': 'Run `command` from deputy.yaml.',
        },
      )
      ..addOption(
        'ref',
        help: 'The git ref (tag, branch or commit) of sheriff to depend on.',
        valueHelp: 'ref',
        defaultsTo: SheriffSource.defaultRef,
      )
      ..addFlag(
        'skills',
        negatable: false,
        help:
            'Also install the sheriff skills for coding agents. Not '
            'implemented yet.',
      );
  }

  @override
  String get name => 'init';

  @override
  String get description =>
      'Set up a package for deputy: write deputy.yaml and add sheriff as a '
      'git dev-dependency.\n\n'
      'Run it from the package root. Running it again changes nothing that '
      'is already set up. A Flutter package (one that depends on the flutter '
      'SDK) gets `flutter pub add` in place of `dart pub add`.';

  @override
  String get arguments => '';

  @override
  bool get takesArguments => false;

  @override
  List<String> get examples => [
    'deputy init',
    'deputy init --agent print --ref main --json',
  ];

  static final _refPattern = RegExp(r'^[A-Za-z0-9._/@+-]+$');

  @override
  Future<CommandResult> execute() async {
    final results = argResults!;
    if (results.flag('skills')) {
      throw DeputyException(
        ErrorCode.commandNotImplemented,
        '`deputy init --skills` is not implemented yet.',
        hint: 'Run `deputy init` without `--skills`.',
      );
    }
    final ref = results.option('ref')!;
    if (!_refPattern.hasMatch(ref)) {
      throw usageError(
        '--ref must be a git tag, branch or commit, e.g. `--ref main`, but '
        'it is "$ref".',
      );
    }
    final agentName = results.option('agent');
    final agent = agentName == null ? null : AgentName.byName(agentName);

    // Check everything before changing anything, so a refusal leaves the
    // package as it was.
    final package = DartPackage.read(host.workingDirectory);
    final existingConfig = DeputyConfig.read(package.root);
    if (existingConfig != null &&
        agent != null &&
        existingConfig.agent != agent) {
      throw DeputyException(
        ErrorCode.initAgentDiffers,
        '${DeputyConfig.fileName} already sets `agent: '
        '${existingConfig.agent.name}`, and init never changes an existing '
        '${DeputyConfig.fileName}.',
        hint:
            'Edit ${DeputyConfig.fileName} to say `agent: ${agent.name}`, or '
            'run `deputy init` without --agent.',
      );
    }
    final existingSheriff = package.sheriff;
    if (existingSheriff != null &&
        results.wasParsed('ref') &&
        !existingSheriff.isGitAt(ref)) {
      throw DeputyException(
        ErrorCode.initSheriffDiffers,
        'The package already depends on sheriff '
        '(${existingSheriff.describe()}), not on git ref $ref, and init '
        'never changes an existing dependency.',
        hint:
            'To switch, run `${_display(_pubAdd(package, ref))}`. To keep '
            'it, run `deputy init` without --ref.',
      );
    }

    // sheriff first: if pub fails, nothing has been written.
    final SheriffDependency sheriff;
    List<String>? command;
    if (existingSheriff == null) {
      command = _pubAdd(package, ref);
      await _run(package, command);
      final added = DartPackage.read(package.root).sheriff;
      if (added == null) {
        throw DeputyException(
          ErrorCode.toolFailed,
          '`${_display(command)}` succeeded, but pubspec.yaml still has no '
          'sheriff dependency.',
          hint: 'Run `${_display(command)}` yourself and check pubspec.yaml.',
        );
      }
      sheriff = added;
    } else {
      sheriff = existingSheriff;
    }

    final configPath = p.join(package.root, DeputyConfig.fileName);
    final AgentName configAgent;
    if (existingConfig == null) {
      configAgent = agent ?? AgentName.claude;
      File(
        configPath,
      ).writeAsStringSync(DeputyConfig.template(agent: configAgent));
      if (configAgent == AgentName.custom) {
        output.log(
          'deputy: set `command` in ${DeputyConfig.fileName} to the command '
          'that runs your agent, e.g. `command: "my-agent --prompt-file '
          '{brief}"`.',
        );
      }
    } else {
      configAgent = existingConfig.agent;
    }

    return InitResult(
      package: package,
      configCreated: existingConfig == null,
      agent: configAgent,
      sheriff: sheriff,
      sheriffCommand: command,
      tests: (existingConfig ?? const DeputyConfig()).tests,
    );
  }

  List<String> _pubAdd(DartPackage package, String ref) => [
    package.tool,
    'pub',
    'add',
    SheriffSource.pubAddArgument(ref),
  ];

  Future<void> _run(DartPackage package, List<String> command) async {
    output.log('deputy: adding sheriff: ${_display(command)}');
    final ProcessOutput result;
    try {
      result = await host.processes.run(
        command.first,
        command.sublist(1),
        workingDirectory: package.root,
      );
    } on ProcessException catch (e) {
      final sdk = package.isFlutter ? 'Flutter' : 'Dart';
      throw DeputyException(
        ErrorCode.toolNotFound,
        '`${command.first}` could not be started: ${e.message}.'
        '${package.isFlutter ? ' This is a Flutter package, so deputy runs '
                  '`flutter pub`, not `dart pub`.' : ''}',
        hint:
            'Install the $sdk SDK and put `${command.first}` on PATH, then '
            'run `deputy init` again.',
      );
    }
    if (result.exitCode != 0) {
      final details = _head(
        result.stderr.trim().isNotEmpty ? result.stderr : result.stdout,
      );
      throw DeputyException(
        ErrorCode.toolFailed,
        '`${_display(command)}` failed with exit code ${result.exitCode}'
        '${details.isEmpty ? '.' : ':\n$details'}',
        hint:
            'Fix what pub reports, then run `deputy init` again. pub needs '
            'the network once, to fetch sheriff from GitHub.',
      );
    }
  }
}

/// The first few non-empty lines of a tool's output, where pub puts the
/// reason it failed.
String _head(String text, {int lines = 8}) {
  final all = text
      .split('\n')
      .map((l) => l.trimRight())
      .where((l) => l.isNotEmpty)
      .toList();
  return [
    ...all.take(lines),
    if (all.length > lines) '… (${all.length - lines} more lines)',
  ].join('\n');
}

/// [command] as it would be typed in a POSIX shell.
String _display(List<String> command) => command.map(_quote).join(' ');

String _quote(String arg) => RegExp(r'^[A-Za-z0-9_./:=@+-]+$').hasMatch(arg)
    ? arg
    : "'${arg.replaceAll("'", r"'\''")}'";

/// The result of `deputy init` (`deputy.init/1`).
class InitResult implements CommandResult {
  InitResult({
    required this.package,
    required this.configCreated,
    required this.agent,
    required this.sheriff,
    required this.sheriffCommand,
    required this.tests,
  });

  final DartPackage package;
  final bool configCreated;
  final AgentName agent;
  final SheriffDependency sheriff;

  /// The `pub add` command init ran, or null when sheriff was already there.
  final List<String>? sheriffCommand;

  /// Where generated tests go, from `deputy.yaml`.
  final String tests;

  bool get sheriffAdded => sheriffCommand != null;
  bool get changed => configCreated || sheriffAdded;

  @override
  String get command => 'init';

  @override
  int get exitCode => ExitCodes.ok;

  @override
  Map<String, Object?> toJson() => {
    'package': {
      'name': package.name,
      'root': package.root,
      'flutter': package.isFlutter,
    },
    'config': {
      'path': DeputyConfig.fileName,
      'status': configCreated ? 'created' : 'unchanged',
      'agent': agent.name,
    },
    'sheriff': {
      'status': sheriffAdded ? 'added' : 'unchanged',
      'dependency': sheriff.toJson(),
      'command': sheriffCommand,
    },
    'changed': changed,
  };

  @override
  List<String> toLines(Style style) => [
    configCreated
        ? '${DeputyConfig.fileName}: ${style.green('created')} '
              '(agent: ${agent.name})'
        : '${DeputyConfig.fileName}: already there (agent: ${agent.name}), '
              '${style.dim('unchanged')}',
    sheriffAdded
        ? 'sheriff: ${style.green('added')} (${sheriff.describe()}) with '
              '`${package.tool} pub add`'
        : 'sheriff: already a dependency (${sheriff.describe()}), '
              '${style.dim('unchanged')}',
    changed
        ? 'Next: write sheriff properties under $tests/ and run them with '
              '`${package.tool} test`.'
        : 'Already set up: nothing changed.',
  ];
}
