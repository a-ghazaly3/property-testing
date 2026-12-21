import 'dart:convert';

import '../deputy_files.dart';
import '../errors.dart';
import '../guard.dart';
import 'lock.dart';
import 'outcome.dart';
import 'test_events.dart';

/// Where `verify` writes its report, relative to the package root
/// (spec §6.7).
const reportMarkdown = '.dart_tool/deputy/report.md';
const reportJson = '.dart_tool/deputy/report.json';

/// `.dart_tool/deputy/report.md` and `report.json` (spec §6.7): every
/// property with its verdict, the failed properties with their
/// counterexamples and reproduce strings, the lock, guard violations, rounds
/// and cost.
///
/// Triage is deferred past v0.1, so each failed property is listed as it
/// failed: a bug in the code under test or a wrong property, for a person to
/// check.
class VerifyReport {
  VerifyReport({
    required this.files,
    required this.agentRounds,
    this.outcome,
    this.error,
  });

  final List<String> files;

  /// What verify found, or null when an error ended the run first.
  final VerifyOutcome? outcome;

  /// Every compile-fix round, also when an error ended the run.
  final List<AgentRound> agentRounds;

  /// The error that ended the run, or null.
  final DeputyException? error;

  LockSummary get _lock => outcome?.lock ?? const LockSummary();

  String get _status =>
      error != null ? 'error' : (outcome?.status.json ?? 'error');

  List<TestOutcome> get _bugs => [
    for (final t in outcome?.tests ?? const <TestOutcome>[])
      if (t.status == TestStatus.failed && t.record?.failure != null) t,
  ];

  List<TestOutcome> get _otherFailures => [
    for (final t in outcome?.failures ?? const <TestOutcome>[])
      if (!_bugs.contains(t)) t,
  ];

  List<GuardViolation> get _violations => [
    for (final r in agentRounds) ...?r.report?.violations,
  ];

  num? get _cost {
    final costs = [
      for (final r in agentRounds)
        if (r.run?.costUsd case final num cost) cost,
    ];
    return costs.isEmpty ? null : costs.reduce((a, b) => a + b);
  }

  /// Writes both files under `.dart_tool/deputy/` in [root].
  void write(String root) {
    writeDeputyFile(
      root,
      reportJson,
      '${const JsonEncoder.withIndent('  ').convert(toJson())}\n',
    );
    writeDeputyFile(root, reportMarkdown, toMarkdown());
  }

  Map<String, Object?> toJson() {
    final byFile = <String, List<TestOutcome>>{};
    for (final t in outcome?.properties ?? const <TestOutcome>[]) {
      byFile.putIfAbsent(t.file ?? '(unknown file)', () => []).add(t);
    }
    String? lockId(TestOutcome t) =>
        t.file == null ? null : LockEntry.idFor(t.file!, t.name);
    return {
      'schema': 'deputy.report/1',
      'status': _status,
      'error': error == null
          ? null
          : {
              'code': error!.code.code,
              'message': error!.message,
              'hint': error!.hint,
            },
      'files': files,
      'targets': [
        for (final MapEntry(key: file, value: tests) in byFile.entries)
          {
            'file': file,
            'properties': [
              for (final t in tests)
                {
                  'name': t.name,
                  'line': t.line,
                  'pattern': t.record?.kind,
                  'status': t.status.json,
                  'verdict': t.record?.verdict,
                  'wording': t.record?.wording,
                },
            ],
          },
      ],
      'bugs': [
        for (final t in _bugs)
          {
            'name': t.name,
            'file': t.file,
            'line': t.line,
            'lockId': lockId(t),
            'seed': t.record!.seed,
            'failure': t.record!.failure!.toJson(),
          },
      ],
      'otherFailures': [
        for (final t in _otherFailures)
          {
            'name': t.name,
            'file': t.file,
            'line': t.line,
            'status': t.status.json,
            'error': t.record?.healthCheck ?? _firstLine(t.errors),
          },
      ],
      'loadErrors': [
        for (final e in outcome?.loadErrors ?? const []) e.toJson(),
      ],
      'diagnostics': [
        for (final d in outcome?.diagnostics ?? const []) d.toJson(),
      ],
      'lock': _lock.toJson(),
      'guard': [
        for (final r in agentRounds)
          if (r.report case final report?)
            {
              'round': r.round,
              'phase': report.policy.phase,
              'violations': [for (final v in report.violations) v.toJson()],
            },
      ],
      'agent': outcome?.agent,
      'rounds': {
        'used': outcome?.roundsUsed ?? agentRounds.length,
        'limit': outcome?.roundLimit,
      },
      'costUsd': _cost,
    };
  }

  String toMarkdown() {
    final out = StringBuffer('# deputy verify report\n\n');
    out.writeln('Status: **$_status**. Test files: ${files.join(', ')}.\n');
    if (error case final e?) {
      out
        ..writeln('## Error\n')
        ..writeln('`${e.code.code}`: ${e.message}\n')
        ..writeln('Next: ${e.hint}\n');
    }

    final bugs = _bugs;
    out.writeln('## Failed properties\n');
    if (bugs.isNotEmpty) {
      out.writeln(
        'Each property below found a counterexample. Each one is a bug in '
        'the code under test or a wrong property: a person checks which. Fix '
        'the code, not the property: a failed property is locked.\n',
      );
    }
    if (bugs.isEmpty) {
      out.writeln(
        outcome == null
            ? 'No tests ran.\n'
            : 'No property found a counterexample.\n',
      );
    }
    for (final t in bugs) {
      final failure = t.record!.failure!;
      out.writeln('### ${t.name}\n');
      out.writeln('${_where(t)}, seed ${t.record!.seed ?? 'unknown'}.');
      if (t.file != null) {
        out.writeln('Locked as `${LockEntry.idFor(t.file!, t.name)}`.');
      }
      out.writeln('\n```');
      for (final c in failure.counterexample) {
        out.writeln('${c.label} = ${c.value}');
      }
      final steps = failure.steps ?? const [];
      for (var i = 0; i < steps.length; i++) {
        out.writeln('${i + 1}. ${steps[i]}');
      }
      if (failure.stepFailure case final String line) out.writeln(line);
      if (failure.error case final String error) out.writeln(error);
      out.writeln('```\n');
      if (failure.reproduce case final String reproduce) {
        // Adding `reproduce:` to the property itself would change a locked
        // property, and the next verify would exit 3.
        final seed = t.record!.seed;
        out.writeln(
          'Reproduce string: `$reproduce`. The property is locked, so leave '
          'it as it is: replay the case in a copy of the property with '
          '`reproduce: \'$reproduce\'`'
          '${seed == null ? '' : ', or run its file with `SHERIFF_SEED=$seed`'}'
          '.\n',
        );
      }
    }

    final others = _otherFailures;
    if (others.isNotEmpty) {
      out.writeln('## Other failures\n');
      for (final t in others) {
        out.writeln(
          '- ${t.name} (${_where(t)}): ${t.status.json}. '
          '${t.record?.healthCheck ?? _firstLine(t.errors) ?? ''}',
        );
      }
      out.writeln();
    }
    final loadErrors = outcome?.loadErrors ?? const [];
    final diagnostics = outcome?.diagnostics ?? const [];
    if (loadErrors.isNotEmpty || diagnostics.isNotEmpty) {
      out.writeln('## Compile and load errors\n');
      for (final d in diagnostics) {
        out.writeln('- $d');
      }
      for (final e in loadErrors) {
        out.writeln('- ${e.file}: ${e.message.split('\n').first}');
      }
      out.writeln();
    }

    out.writeln('## Properties\n');
    final properties = outcome?.properties ?? const <TestOutcome>[];
    if (properties.isEmpty) out.writeln('None ran.\n');
    String? file;
    var first = true;
    for (final t in properties) {
      if (first || t.file != file) {
        file = t.file;
        out.writeln('${first ? '' : '\n'}### ${file ?? '(unknown file)'}\n');
        first = false;
      }
      final verdict = t.record?.verdict;
      final wording = t.record?.wording;
      out.writeln(
        '- ${t.name} (line ${t.line ?? '?'}, ${t.record?.kind ?? 'property'})'
        ': ${verdict ?? t.status.json}'
        '${wording == null ? '' : '. $wording'}',
      );
    }
    out.writeln();

    final lock = _lock;
    if (lock.locked.isNotEmpty ||
        lock.cleared.isNotEmpty ||
        lock.changed.isNotEmpty) {
      out.writeln('## Property lock\n');
      for (final v in lock.changed) {
        out.writeln(
          '- `${v.entry.id}` ${v.entry.name}: '
          '${v.removed ? 'removed or renamed' : 'changed'} since it failed. '
          'A person must run `deputy approve ${v.entry.id}`.',
        );
      }
      for (final e in lock.cleared) {
        out.writeln(
          '- `${e.id}` ${e.name}: passed unchanged, also with seed '
          '${e.seed}. Removed from the lock.',
        );
      }
      final added = {for (final e in lock.added) e.id};
      for (final e in lock.locked) {
        out.writeln(
          '- `${e.id}` ${e.name}: locked'
          '${added.contains(e.id) ? ' in this run' : ''}.',
        );
      }
      out.writeln();
    }

    final violations = _violations;
    out.writeln('## Guard\n');
    if (agentRounds.every((r) => r.report == null)) {
      out.writeln('No agent ran under the guard.\n');
    } else if (violations.isEmpty) {
      out.writeln('No agent changed anything it may not.\n');
    } else {
      for (final v in violations) {
        out.writeln(
          '- ${v.change} (${v.rule.name}): '
          '${v.undone ? 'undone' : 'NOT undone: ${v.notUndone}'}',
        );
      }
      out.writeln();
    }

    out.writeln('## Rounds and cost\n');
    final used = outcome?.roundsUsed ?? agentRounds.length;
    out.writeln(
      'Compile-fix rounds: $used'
      '${outcome == null ? '' : ' of ${outcome!.roundLimit}'}'
      '${outcome?.agent == null ? '' : ', with the ${outcome!.agent} agent'}.',
    );
    out.writeln(
      _cost == null
          ? 'Cost: not reported.'
          : 'Cost: \$${_cost!.toStringAsFixed(2)}.',
    );
    return out.toString();
  }
}

String _where(TestOutcome t) =>
    '${t.file ?? '(unknown file)'}${t.line == null ? '' : ':${t.line}'}';

String? _firstLine(List<String> errors) =>
    errors.isEmpty ? null : errors.first.split('\n').first;
