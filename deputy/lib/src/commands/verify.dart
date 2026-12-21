import '../agents/agent.dart';
import '../agents/print.dart';
import '../config.dart';
import '../git.dart';
import '../output.dart';
import '../package.dart';
import '../verify/outcome.dart';
import '../verify/test_events.dart';
import '../verify/test_files.dart';
import '../verify/tools.dart';
import '../verify/verifier.dart';
import 'deputy_command.dart';

/// `deputy verify`: formats, analyzes and runs the property tests, checks the
/// property lock, and reports (spec §6.7).
///
/// Ticket B6 built the tool runs, the test-event parsing and the rounds.
/// Ticket B7 adds the property lock, triage and the report, in
/// [Verifier.verify].
class VerifyCommand extends DeputyCommand {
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
      'deputy.yaml. Exits with 1 when a property fails, and with 2 when the '
      'tests don\'t compile (with --agent: still, after `rounds` rounds).';

  @override
  String get arguments => '[<test file>...]';

  @override
  List<String> get examples => [
    'deputy verify --json',
    'deputy verify test/sheriff/cart_test.dart --agent claude --rounds 2',
  ];

  @override
  Future<CommandResult> execute() async {
    // Check everything before running anything.
    final package = DartPackage.read(host.workingDirectory);
    final config = DeputyConfig.read(package.root) ?? const DeputyConfig();
    final rounds = roundsOption(config);
    final agentName = argResults!.option('agent');
    final files = resolveTestFiles(
      package.root,
      argResults!.rest,
      tests: config.tests,
      underTest: agentName != null,
    );
    final agent = agentName == null
        ? null
        : agentAdapter(
            AgentName.byName(agentName)!,
            config: config,
            package: package,
            processes: host.processes,
          );
    // The print agent runs nothing, so there's nothing to guard. It hands
    // the fix to someone, who then checks it with a plain `deputy verify`.
    final runsAgent = agent != null && agent is! PrintAdapter;
    final rerun = [
      'deputy verify',
      ...argResults!.rest.map(shellQuote),
      if (runsAgent) ...[
        '--agent $agentName',
        if (argResults!.option('rounds') case final String n) '--rounds $n',
      ],
    ].join(' ');
    final git = runsAgent
        ? await requireCleanWorkTree(host.processes, package.root, rerun: rerun)
        : null;
    if (runsAgent) VerifyTools.requireLockfile(package, rerun: rerun);

    final outcome = await Verifier(
      package: package,
      files: files,
      tools: VerifyTools(
        processes: host.processes,
        package: package,
        log: output.log,
        enforceLockfile: runsAgent,
      ),
      processes: host.processes,
      rerun: rerun,
      log: output.log,
      agent: agent,
      git: git,
      rounds: rounds,
      triage: argResults!.flag('triage'),
      interrupts: host.interrupts,
    ).verify();
    return VerifyResult(package: package, outcome: outcome, rerun: rerun);
  }
}

/// The result of `deputy verify` (`deputy.verify/1`).
class VerifyResult implements CommandResult {
  VerifyResult({
    required this.package,
    required this.outcome,
    required this.rerun,
  });

  final DartPackage package;
  final VerifyOutcome outcome;

  /// The command that runs this verification again.
  final String rerun;

  @override
  String get command => 'verify';

  @override
  int get exitCode => outcome.exitCode;

  /// The command to run next, or null when every test passed.
  String? get next => outcome.status == VerifyStatus.passed ? null : rerun;

  @override
  Map<String, Object?> toJson() => {
    'package': {
      'name': package.name,
      'root': package.root,
      'flutter': package.isFlutter,
    },
    ...outcome.toJson(),
    'next': next,
  };

  @override
  List<String> toLines(Style style) => [
    ...verifyLines(outcome, style),
    if (outcome.costUsd case final num cost)
      'Cost: \$${cost.toStringAsFixed(2)}',
    if (verifyNext(outcome, rerun: rerun) case final String line) line,
  ];
}

/// What to do after [outcome], for a person, or null when every test
/// passed. [rerun] runs the verification again.
String? verifyNext(VerifyOutcome outcome, {required String rerun}) {
  final handedOff = switch (outcome.agentRounds.lastOrNull) {
    AgentRound(:final brief, run: AgentRun(ranAgent: false)) => brief,
    _ => null,
  };
  return switch (outcome.status) {
    VerifyStatus.passed => null,
    VerifyStatus.compileErrors when handedOff != null =>
      'Next: give your agent the brief at $handedOff, or fix the errors '
          'yourself, then check the tests with `$rerun`.',
    VerifyStatus.compileErrors => 'Next: fix the errors, then `$rerun`.',
    VerifyStatus.failed when outcome.failures.any((t) => t.isProperty) =>
      'Each failed property is a bug in the code under test or a wrong '
          'property. Don\'t change a failed property to make it pass. Fix '
          'the code, then `$rerun`.',
    VerifyStatus.failed => 'Next: fix what failed, then `$rerun`.',
  };
}

/// What `verify` found, for a person: one line per test, with a failed
/// property's counterexample and reproduce string, then the totals.
List<String> verifyLines(VerifyOutcome outcome, Style style) {
  final lines = <String>[];
  for (final d in outcome.diagnostics) {
    lines.add('${style.red('error')} $d');
  }
  for (final e in outcome.loadErrors) {
    lines.add('${style.red('load error')} ${e.file}:');
    lines.addAll(_indented(e.message, 2));
  }
  for (final t in outcome.tests) {
    final where = t.file == null
        ? ''
        : ' (${t.file}${t.line == null ? '' : ':${t.line}'})';
    final label = switch (t.status) {
      TestStatus.passed => style.green('passed'),
      TestStatus.skipped => style.dim('skipped'),
      TestStatus.healthCheck => style.yellow('health check failed'),
      TestStatus.failed => style.red('FAILED'),
      TestStatus.didNotFinish => style.red('did not finish'),
    };
    lines.add('$label ${style.bold(t.name)}$where');
    final record = t.record;
    if (record == null || record.failure == null) {
      if (t.status.fails) lines.addAll(_indented(t.errors.join('\n'), 2));
    }
    if (record == null) continue;
    if (t.status == TestStatus.passed && record.wording != null) {
      lines.add('  ${record.wording}');
    }
    if (record.healthCheck case final String message) {
      lines.addAll(_indented(message, 2));
    }
    if (record.failure case final failure?) {
      for (final c in failure.counterexample) {
        lines.add('  ${c.label} = ${c.value}');
      }
      final steps = failure.steps ?? const [];
      for (var i = 0; i < steps.length; i++) {
        lines.add('  ${i + 1}. ${steps[i]}');
      }
      if (failure.stepFailure case final String line) lines.add('  $line');
      if (failure.error case final String error) {
        lines.addAll(_indented(error, 2));
      }
      if (failure.reproduce case final String reproduce) {
        lines.add('  Reproduce: $reproduce');
      }
    }
  }

  final failed = outcome.failures.length;
  if (outcome.status == VerifyStatus.compileErrors) {
    final agent = outcome.agent;
    lines.add(
      agent == null || agent == 'print'
          ? 'The tests don\'t compile or load.'
          : 'The tests still don\'t compile or load after '
                '${outcome.roundsUsed} of ${outcome.roundLimit} rounds with '
                'the $agent agent.',
    );
  } else {
    // A skipped test has no record, so it's never a property.
    final skipped = outcome.tests
        .where((t) => t.status == TestStatus.skipped)
        .length;
    final properties = outcome.properties.length;
    final others = outcome.tests.length - properties - skipped;
    final ran = [
      if (properties > 0 || others == 0)
        _count(properties, 'property', 'properties'),
      if (others > 0 && properties > 0)
        _count(others, 'other test', 'other tests')
      else if (others > 0)
        _count(others, 'test', 'tests'),
    ].join(' and ');
    final result = failed == 0
        ? style.green('all passed')
        : style.red('$failed failed');
    final skips = skipped == 0
        ? ''
        : ' (${_count(skipped, 'test', 'tests')} skipped)';
    lines.add(
      properties + others == 0 ? 'No tests ran$skips.' : '$ran: $result$skips.',
    );
  }
  if (outcome.roundsUsed > 0) {
    lines.add(
      'Compile-fix rounds: ${outcome.roundsUsed} of ${outcome.roundLimit}.',
    );
  }
  return lines;
}

Iterable<String> _indented(String text, int spaces) => [
  for (final line in text.trimRight().split('\n')) '${' ' * spaces}$line',
];

String _count(int n, String one, String many) => '$n ${n == 1 ? one : many}';
