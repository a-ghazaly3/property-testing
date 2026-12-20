import 'dart:io';

import 'package:path/path.dart' as p;

import '../agents/agent.dart';
import '../agents/guarded_run.dart';
import '../agents/print.dart';
import '../config.dart';
import '../deputy_files.dart';
import '../errors.dart';
import '../git.dart';
import '../guard.dart';
import '../output.dart';
import '../package.dart';
import '../scan/targets.dart';
import '../verify/lock.dart';
import '../verify/outcome.dart';
import '../verify/tools.dart';
import '../verify/verifier.dart';
import 'deputy_command.dart';
import 'verify.dart';

/// `deputy generate`: briefs an agent to write sheriff properties for each
/// target, and checks what it changed (spec §6.4–§6.6).
///
/// For each target it writes the brief, takes the guard's snapshot, runs the
/// agent, and undoes any change outside `test/` (exit 3). The `print` agent
/// runs nothing: generate writes the briefs and stops.
///
/// Then it verifies the test files the agents wrote (spec §6.7), sending
/// compile errors back to the agent for at most `rounds` rounds.
class GenerateCommand extends DeputyCommand {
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
      'check what it changed, then verify the tests it wrote.\n\n'
      'Run it from the package root, in a git work tree with no uncommitted '
      'changes outside test/. The agent may write only under test/: deputy '
      'undoes any other change and exits with 3. `--agent print` writes the '
      'briefs and stops.';

  @override
  String get arguments => '<file>...';

  @override
  List<String> get examples => [
    'deputy generate lib/cart.dart --agent claude',
    'deputy generate lib/cart.dart --agent print --json',
  ];

  @override
  Future<CommandResult> execute() async {
    final args = argResults!.rest;
    if (args.isEmpty) {
      throw DeputyException(
        ErrorCode.usageInvalid,
        '`deputy generate` needs at least one Dart file.',
        hint:
            'Name the code to write properties for, e.g. '
            '`deputy generate lib/cart.dart`.',
      );
    }
    // Check everything before running anything.
    final package = DartPackage.read(host.workingDirectory);
    final config = DeputyConfig.read(package.root) ?? const DeputyConfig();
    final rounds = roundsOption(config);
    final targets = [
      for (final path in resolveTargets(package.root, args, command: name))
        p.relative(path, from: package.root).replaceAll(r'\', '/'),
    ];
    final agentName = argResults!.option('agent');
    final agent = agentAdapter(
      agentName == null ? config.agent : AgentName.byName(agentName)!,
      config: config,
      package: package,
      processes: host.processes,
    );
    final rerun = [
      'deputy generate',
      ...targets.map(_quote),
      if (agentName != null) '--agent $agentName',
    ].join(' ');
    // The print agent runs nothing, so there's nothing to guard. Otherwise
    // the tests the agent writes are verified from pubspec.lock.
    final git = agent is PrintAdapter
        ? null
        : await requireCleanWorkTree(
            host.processes,
            package.root,
            rerun: rerun,
          );
    if (git != null) VerifyTools.requireLockfile(package, rerun: rerun);
    // A test file with a locked property is protected (spec §10.2).
    final locked = PropertyLock.read(package.root).files;

    final results = <TargetResult>[];
    for (final target in targets) {
      final brief = briefPath(target);
      final briefFile = File(p.join(package.root, brief));
      writeDeputyFile(
        package.root,
        brief,
        buildBrief(package: package, config: config, target: target),
      );
      output.log('deputy: wrote the brief for $target: $brief');
      if (git == null) {
        results.add(
          TargetResult(
            target: target,
            brief: brief,
            run: await agent.run(
              briefPath: briefFile.path,
              packageRoot: package.root,
            ),
          ),
        );
        continue;
      }

      output.log(
        'deputy: running the ${agent.name} agent on $target. This can take '
        'several minutes.',
      );
      final (:run, :report) = await runGuarded(
        agent: agent,
        git: git,
        policy: GuardPolicy.generation(locked: locked),
        briefPath: briefFile.path,
        target: target,
        rerun: rerun,
        log: output.log,
        interrupts: host.interrupts,
      );
      results.add(
        TargetResult(
          target: target,
          brief: brief,
          run: run,
          changes: report.allowed,
          ignored: report.ignored,
        ),
      );
    }
    final result = GenerateResult(
      package: package,
      agent: agent.name,
      targets: results,
    );
    final files = ({...result.testFiles}.toList()..sort());
    if (git == null || files.isEmpty) return result;

    output.log('deputy: verifying ${files.join(', ')}.');
    final verifyRerun = [
      'deputy verify',
      ...files.map(shellQuote),
      '--agent ${agent.name}',
    ].join(' ');
    final outcome = await Verifier(
      package: package,
      files: files,
      tools: VerifyTools(
        processes: host.processes,
        package: package,
        log: output.log,
        enforceLockfile: true,
      ),
      processes: host.processes,
      rerun: verifyRerun,
      log: output.log,
      agent: agent,
      git: git,
      rounds: rounds,
      locked: locked,
      interrupts: host.interrupts,
    ).verify();
    return GenerateResult(
      package: package,
      agent: agent.name,
      targets: results,
      verify: outcome,
    );
  }
}

/// Where the brief for [target] goes, relative to the package root:
/// `.dart_tool/deputy/briefs/<target>.md` (spec §6.4).
///
/// For B4: two targets with the same basename (`lib/a/cart.dart` and
/// `lib/b/cart.dart`) share a brief path here, and the same test file name in
/// [buildBrief]. The second run overwrites the first one's brief, and its
/// agent is told to write into the first one's test file.
String briefPath(String target) => p.posix.join(
  '.dart_tool',
  'deputy',
  'briefs',
  '${p.posix.basenameWithoutExtension(target)}.md',
);

/// The brief for [target], a path relative to the package root.
///
/// **Placeholder, to be replaced by ticket B4.** This is the one seam where
/// the brief builder (spec §6.4: task, rules, target source, scan result, API
/// sheet, pattern catalogue, conventions, when done) plugs in. It writes
/// only the task, the rules, the target source and the conventions.
String buildBrief({
  required DartPackage package,
  required DeputyConfig config,
  required String target,
}) {
  final source = File(p.join(package.root, target)).readAsStringSync();
  final testFile =
      '${config.tests}/${p.posix.basenameWithoutExtension(target)}_test.dart';
  return '''
# Write sheriff properties for `$target`

## Task

Write sheriff properties for the public declarations in `$target`. Use
behaviours for classes whose methods change their state.

## Rules

- Write only under `test/`. Never touch `lib/` or any other file: deputy
  undoes every change outside `test/` and fails the run.
- Never edit `deputy.lock`.
- Give every draw a label.
- Don't weaken a property to make it pass. When the code looks wrong, leave
  the failing property in place.

## Target source

```dart
$source```

## Conventions

Put the properties in `$testFile`, one `group` per declaration. Check them
with `${package.tool} analyze` and `${package.tool} test`.

## When done

Print a one-paragraph summary.
''';
}

/// What generate did for one target.
class TargetResult {
  TargetResult({
    required this.target,
    required this.brief,
    required this.run,
    this.changes,
    this.ignored,
  });

  /// The target, relative to the package root.
  final String target;

  /// The brief's path, relative to the package root.
  final String brief;

  final AgentRun run;

  /// The changes the agent made under `test/`, or null when no agent ran.
  final List<FileChange>? changes;

  /// The files git ignores that changed outside `test/` and the watched
  /// code, which deputy kept (tool output such as
  /// `.flutter-plugins-dependencies`), or null when no agent ran.
  final List<FileChange>? ignored;

  Map<String, Object?> toJson() => {
    'target': target,
    'brief': brief,
    'run': run.toJson(),
    'changes': changes == null ? null : [for (final c in changes!) c.toJson()],
    'ignored': ignored == null ? null : [for (final c in ignored!) c.toJson()],
  };
}

/// The result of `deputy generate` (`deputy.generate/1`).
class GenerateResult implements CommandResult {
  GenerateResult({
    required this.package,
    required this.agent,
    required this.targets,
    this.verify,
  });

  final DartPackage package;
  final String agent;
  final List<TargetResult> targets;

  /// What verifying the test files found, or null when nothing was verified:
  /// no agent ran (`print`), or it wrote no test file.
  final VerifyOutcome? verify;

  /// The total cost of the runs that report one, the verify rounds
  /// included, or null when none does.
  num? get costUsd {
    final costs = [
      for (final t in targets)
        if (t.run.costUsd case final num cost) cost,
      if (verify?.costUsd case final num cost) cost,
    ];
    return costs.isEmpty ? null : costs.reduce((a, b) => a + b);
  }

  bool get handedOff => targets.every((t) => !t.run.ranAgent);

  /// The test files the agent added or changed.
  List<String> get testFiles => [
    for (final t in targets)
      for (final c in t.changes ?? const <FileChange>[])
        if (c.kind != ChangeKind.deleted && c.path.endsWith('_test.dart'))
          c.path,
  ];

  /// The command that verifies the test files.
  String get _verifyCommand =>
      ['deputy verify', ...testFiles.map(_quote)].join(' ');

  /// The command to run next, or null when verify ran and every test
  /// passed.
  String? get next =>
      verify?.status == VerifyStatus.passed ? null : _verifyCommand;

  @override
  String get command => 'generate';

  @override
  int get exitCode => verify?.exitCode ?? ExitCodes.ok;

  @override
  Map<String, Object?> toJson() => {
    'package': {
      'name': package.name,
      'root': package.root,
      'flutter': package.isFlutter,
    },
    'agent': agent,
    'targets': [for (final t in targets) t.toJson()],
    'verify': verify?.toJson(),
    'costUsd': costUsd,
    'next': next,
  };

  @override
  List<String> toLines(Style style) {
    final lines = <String>[];
    for (final t in targets) {
      if (!t.run.ranAgent) {
        lines.add('${style.bold(t.target)}: wrote the brief ${t.brief}');
        continue;
      }
      final changes = t.changes ?? const <FileChange>[];
      lines.add(
        '${style.bold(t.target)}: the $agent agent '
        '${style.green('finished')}'
        '${changes.isEmpty ? ', and changed nothing under test/' : ''}',
      );
      for (final c in changes) {
        lines.add('  ${c.kind.name} ${c.path}');
      }
    }
    final verify = this.verify;
    if (verify != null) lines.addAll(verifyLines(verify, style));
    if (costUsd case final num cost) {
      lines.add('Cost: \$${cost.toStringAsFixed(2)}');
    }
    if (verify == null) {
      lines.add(
        handedOff
            ? 'Next: give each brief to your agent. It may write only under '
                  'test/. Then run `$_verifyCommand`.'
            : 'Next: `$_verifyCommand`.',
      );
    } else if (verifyNext(verify, rerun: _verifyCommand)
        case final String line) {
      lines.add(line);
    }
    return lines;
  }
}

String _quote(String arg) => RegExp(r'^[A-Za-z0-9_./:=@+-]+$').hasMatch(arg)
    ? arg
    : "'${arg.replaceAll("'", r"'\''")}'";
