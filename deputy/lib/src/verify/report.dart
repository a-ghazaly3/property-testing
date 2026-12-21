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

/// What triage said about one failed property (spec §6.7).
class TriageNote {
  TriageNote({
    required this.classification,
    required this.reason,
    this.proposedEdit,
    this.applied = false,
  });

  /// `bug` or `wrong-property`.
  final String classification;
  final String reason;

  /// A unified diff to the property, for a wrong property, or null.
  final String? proposedEdit;

  /// Whether a person applied [proposedEdit].
  final bool applied;

  /// Whether the proposal waits for a person.
  bool get pending =>
      classification == 'wrong-property' && proposedEdit != null && !applied;

  Map<String, Object?> toJson() => {
    'classification': classification,
    'reason': reason,
    'proposedEdit': proposedEdit,
    'applied': applied,
  };
}

/// How triage went: `skipped` (no agent, `--no-triage`, or nothing
/// failed), `done`, or `failed` (the agent failed or wrote no valid
/// triage file, so the failures are reported as they are).
class TriageSummary {
  const TriageSummary.skipped(this.reason)
    : status = 'skipped',
      notes = const {};
  const TriageSummary.failed(this.reason) : status = 'failed', notes = const {};
  const TriageSummary.done(this.notes) : status = 'done', reason = null;

  final String status;

  /// Why triage was skipped or failed.
  final String? reason;

  /// By test name.
  final Map<String, TriageNote> notes;

  Map<String, Object?> toJson() => {'status': status, 'reason': reason};
}

/// `.dart_tool/deputy/report.md` and `report.json` (spec §6.7): every
/// property with its verdict, the bugs with their counterexamples and
/// reproduce strings, pending proposals, guard violations, rounds and cost.
class VerifyReport {
  VerifyReport({
    required this.files,
    required this.agentRounds,
    this.outcome,
    this.error,
    this.triage = const TriageSummary.skipped('no agent'),
  });

  final List<String> files;

  /// What verify found, or null when an error ended the run first.
  final VerifyOutcome? outcome;

  /// Every compile-fix round, also when an error ended the run.
  final List<AgentRound> agentRounds;

  /// The error that ended the run, or null.
  final DeputyException? error;

  final TriageSummary triage;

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
            'triage': triage.notes[t.name]?.toJson(),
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
      'proposals': [
        for (final MapEntry(key: name, value: note) in triage.notes.entries)
          if (note.pending)
            {
              'name': name,
              'file': _fileOf(name),
              'reason': note.reason,
              'diff': note.proposedEdit,
            },
      ],
      'triage': triage.toJson(),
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

  String? _fileOf(String name) =>
      outcome?.tests.where((t) => t.name == name).firstOrNull?.file;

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
    out.writeln('## Bugs\n');
    if (bugs.isEmpty) {
      out.writeln(
        outcome == null
            ? 'No tests ran.\n'
            : 'No property found a counterexample.\n',
      );
    }
    for (final t in bugs) {
      final failure = t.record!.failure!;
      final note = triage.notes[t.name];
      out.writeln('### ${t.name}\n');
      out.writeln('${_where(t)}, seed ${t.record!.seed ?? 'unknown'}.');
      if (t.file != null) {
        out.writeln('Locked as `${LockEntry.idFor(t.file!, t.name)}`.');
      }
      if (note != null) {
        out.writeln('Triage: **${note.classification}**. ${note.reason}');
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
        out.writeln(
          'Reproduce: add `reproduce: \'$reproduce\'` to the property.\n',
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

    final proposals = [
      for (final MapEntry(key: name, value: note) in triage.notes.entries)
        if (note.pending) (name, note),
    ];
    out.writeln('## Pending proposals\n');
    if (proposals.isEmpty) out.writeln('None.\n');
    for (final (name, note) in proposals) {
      out
        ..writeln('### $name\n')
        ..writeln('The triage agent says the property is wrong: ${note.reason}')
        ..writeln(
          'A person decides. Apply it with `git apply`, then run `deputy '
          'approve <id>`, since the property is locked.\n',
        )
        ..writeln('```diff\n${note.proposedEdit!.trimRight()}\n```\n');
    }
    if (triage.status == 'failed') {
      out.writeln(
        'Triage failed (${triage.reason}), so the failures above are as the '
        'tests reported them.\n',
      );
    }

    out.writeln('## Properties\n');
    final properties = outcome?.properties ?? const <TestOutcome>[];
    if (properties.isEmpty) out.writeln('None ran.\n');
    String? file;
    for (final t in properties) {
      if (t.file != file) {
        file = t.file;
        out.writeln('\n### ${file ?? '(unknown file)'}\n');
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
