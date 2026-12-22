import 'dart:io';

import 'package:path/path.dart' as p;

import '../config.dart';
import '../errors.dart';
import '../host.dart';
import '../output.dart';
import '../package.dart';
import '../skills.dart';
import 'deputy_command.dart';

/// `deputy init`: writes `deputy.yaml`, adds sheriff as a git
/// dev-dependency, and with `--skills` installs sheriff's agent skills
/// (spec §6.1, §10.3). Running it again changes nothing that's already set
/// up.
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
            'Also install the sheriff skills for coding agents into '
            '.claude/skills/ and .agents/skills/, with `skills get`. Needs '
            'the network, or the skills CLI activated '
            '(`dart pub global activate skills`).',
      );
  }

  @override
  String get name => 'init';

  @override
  String get description =>
      'Set up a package for deputy: write deputy.yaml, add sheriff as a git '
      'dev-dependency and, with --skills, install the sheriff skills.\n\n'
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
    'deputy init --skills',
    'deputy init --agent print --ref main --json',
  ];

  static final _refPattern = RegExp(r'^[A-Za-z0-9._/@+-]+$');

  @override
  Future<CommandResult> execute() async {
    final results = argResults!;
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

    // Last: `skills get` installs from the sheriff pub just resolved.
    final skills = results.flag('skills')
        ? await _SkillsInstaller(this, package).install()
        : null;

    return InitResult(
      package: package,
      configCreated: existingConfig == null,
      agent: configAgent,
      sheriff: sheriff,
      sheriffCommand: command,
      tests: (existingConfig ?? const DeputyConfig()).tests,
      skills: skills,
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

/// Installs sheriff's skills for each [SkillsAgent] with `skills get`
/// (spec §10.3), skipping an agent whose skills already match the resolved
/// sheriff's, so a second `init --skills` runs nothing.
class _SkillsInstaller {
  _SkillsInstaller(this._command, this._package);

  final InitCommand _command;
  final DartPackage _package;

  /// How long one `skills get` may run. `dart run skills@` fetches the CLI
  /// from pub.dev first.
  static const timeout = Duration(minutes: 5);

  /// Runs the skills CLI from pub.dev, with no install (newer Dart SDKs).
  static const _dartRun = ['dart', 'run', 'skills@'];

  /// Runs the globally activated skills CLI, for SDKs whose `dart run` can't
  /// run a package from pub.dev (Dart 3.11, in Flutter 3.41).
  static const _globalRun = ['dart', 'pub', 'global', 'run', 'skills'];

  /// The prefix that ran the skills CLI, once one has.
  List<String>? _cli;

  Future<SkillsResult> install() async {
    final source = resolvedSheriffSkills(_package.root);
    final steps = <SkillsStep>[];
    for (final agent in SkillsAgent.values) {
      final before = checkSkills(_package.root, agent, source: source);
      if (before.isCurrent) {
        steps.add(SkillsStep(before, SkillsStepStatus.unchanged, null));
        continue;
      }
      if (before.status == SkillsStatus.differs) {
        _command.output.log(
          'deputy: ${before.differing.join(', ')} in ${agent.directory}/ '
          "differ from the resolved sheriff's skills; reinstalling them "
          'overwrites any local edits.',
        );
      }
      final (command, result) = await _get(agent);
      final after = checkSkills(_package.root, agent, source: source);
      if (!after.isCurrent) throw _notInstalled(after, command, result);
      steps.add(
        SkillsStep(
          after,
          before.status == SkillsStatus.missing
              ? SkillsStepStatus.installed
              : SkillsStepStatus.updated,
          command,
        ),
      );
    }
    return SkillsResult(source: source, agents: steps);
  }

  /// Runs `skills get` for [agent], and returns the command that ran and
  /// what it printed. Throws when it couldn't run or exited with an error.
  Future<(List<String>, ProcessOutput)> _get(SkillsAgent agent) async {
    final arguments = [
      'get',
      '-p',
      'sheriff',
      '--all',
      '--agent',
      agent.cliName,
    ];
    if (_cli case final cli?) {
      final command = [...cli, ...arguments];
      return (command, _checked(command, await _run(command)));
    }
    var command = [..._dartRun, ...arguments];
    var result = await _run(command);
    if (result.exitCode != 0 &&
        _text(result).contains(RegExp(r'Could not find package .skills@'))) {
      _command.output.log(
        'deputy: this Dart SDK has no `dart run <package>@`, so deputy runs '
        'the activated skills CLI.',
      );
      command = [..._globalRun, ...arguments];
      result = await _run(command);
      if (result.exitCode != 0 &&
          _text(result).contains('No active package skills')) {
        throw DeputyException(
          ErrorCode.toolNotFound,
          'The skills CLI is not activated, and this Dart SDK has no '
          '`dart run skills@` to fetch it (that needs a newer Dart than '
          'the one in Flutter 3.41).',
          hint:
              'Run `dart pub global activate skills`, then '
              '`deputy init --skills` again.',
        );
      }
    }
    _cli = command.sublist(0, command.length - arguments.length);
    return (command, _checked(command, result));
  }

  Future<ProcessOutput> _run(List<String> command) async {
    _command.output.log('deputy: installing skills: ${_display(command)}');
    try {
      // stdin closed, so `skills get` can never wait for an answer.
      return await _command.host.processes.run(
        command.first,
        command.sublist(1),
        workingDirectory: _package.root,
        stdin: '',
        timeout: timeout,
      );
    } on ProcessException catch (e) {
      throw DeputyException(
        ErrorCode.toolNotFound,
        '`${command.first}` could not be started: ${e.message}.',
        hint:
            'Install the Dart SDK (Flutter ships it) and put `dart` on PATH, '
            'then run `deputy init --skills` again.',
      );
    }
  }

  ProcessOutput _checked(List<String> command, ProcessOutput result) {
    if (result.timedOut) {
      throw DeputyException(
        ErrorCode.toolTimedOut,
        '`${_display(command)}` did not finish within '
        '${timeout.inMinutes} minutes, so deputy stopped it.',
        hint:
            'Check the network (`dart run skills@` fetches the skills CLI '
            'from pub.dev), or run `dart pub global activate skills` once. '
            'Then run `deputy init --skills` again.',
      );
    }
    if (result.exitCode != 0) {
      final details = _head(_text(result));
      throw DeputyException(
        ErrorCode.toolFailed,
        '`${_display(command)}` failed with exit code ${result.exitCode}'
        '${details.isEmpty ? '.' : ':\n$details'}',
        hint:
            'Fix what `skills get` reports, then run `deputy init --skills` '
            'again. `dart run skills@` needs the network, to fetch the '
            'skills CLI from pub.dev.',
      );
    }
    return result;
  }

  DeputyException _notInstalled(
    SkillsCheck check,
    List<String> command,
    ProcessOutput result,
  ) {
    final directory = '${check.agent.directory}/';
    final said = _head(_text(result), lines: 4);
    return DeputyException(
      ErrorCode.skillsNotInstalled,
      '`${_display(command)}` exited 0, but '
      '${check.missing.isNotEmpty ? '$directory is missing ${check.missing.join(', ')}' : '${check.differing.join(', ')} in $directory '
                "don't match the resolved sheriff's skills (${check.source})"}.'
      '${said.isEmpty ? '' : ' It printed:\n$said'}',
      hint:
          '`skills get` installs only from a resolved sheriff that ships '
          'skills/ (an older ref may have none). Run '
          '`${_package.tool} pub get`, then `deputy init --skills` again. If '
          'that installs nothing either, run `${_display(command)}` yourself '
          'and read its output.',
    );
  }
}

/// Everything [result] printed, stdout first.
String _text(ProcessOutput result) =>
    [result.stdout, result.stderr].where((t) => t.trim().isNotEmpty).join('\n');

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
    this.skills,
  });

  final DartPackage package;
  final bool configCreated;
  final AgentName agent;
  final SheriffDependency sheriff;

  /// The `pub add` command init ran, or null when sheriff was already there.
  final List<String>? sheriffCommand;

  /// Where generated tests go, from `deputy.yaml`.
  final String tests;

  /// What `--skills` did, or null without it.
  final SkillsResult? skills;

  bool get sheriffAdded => sheriffCommand != null;
  bool get changed =>
      configCreated || sheriffAdded || (skills?.changed ?? false);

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
    'skills': skills?.toJson(),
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
    ...?skills?.toLines(style),
    changed
        ? 'Next: write sheriff properties under $tests/ and run them with '
              '`${package.tool} test`.'
        : 'Already set up: nothing changed.',
  ];
}

/// What `init --skills` did for one agent.
enum SkillsStepStatus {
  /// The skills weren't there, and `skills get` installed them.
  installed,

  /// The skills were there but didn't match the resolved sheriff's, and
  /// `skills get` installed them again.
  updated,

  /// The skills already matched, and init ran nothing.
  unchanged,
}

/// What `init --skills` did for one [SkillsAgent].
class SkillsStep {
  SkillsStep(this.check, this.status, this.command);

  /// The skills on disk once init was done.
  final SkillsCheck check;
  final SkillsStepStatus status;

  /// The `skills get` command init ran, or null when it ran none.
  final List<String>? command;

  Map<String, Object?> toJson() => {
    'agent': check.agent.cliName,
    'directory': check.agent.directory,
    'status': status.name,
    'skills': check.skills,
    'command': command,
  };
}

/// What `init --skills` did.
class SkillsResult {
  SkillsResult({required this.source, required this.agents});

  /// The resolved sheriff's `skills/` directory, or null when it couldn't be
  /// found.
  final String? source;
  final List<SkillsStep> agents;

  bool get changed => agents.any((a) => a.status != SkillsStepStatus.unchanged);

  Map<String, Object?> toJson() => {
    'source': source,
    'agents': [for (final agent in agents) agent.toJson()],
  };

  List<String> toLines(Style style) => [
    for (final agent in agents)
      switch (agent.status) {
        SkillsStepStatus.installed =>
          'skills: ${style.green('installed')} in ${agent.check.agent.directory}/ '
              '(${agent.check.skills.join(', ')})',
        SkillsStepStatus.updated =>
          'skills: ${style.green('updated')} in ${agent.check.agent.directory}/ '
              '(${agent.check.skills.join(', ')})',
        SkillsStepStatus.unchanged =>
          'skills: already in ${agent.check.agent.directory}/, '
              '${style.dim('unchanged')}',
      },
  ];
}
