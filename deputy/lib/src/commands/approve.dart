import '../errors.dart';
import '../git.dart' show lockFile;
import '../output.dart';
import '../package.dart';
import '../verify/line_diff.dart';
import '../verify/lock.dart';
import 'deputy_command.dart';

/// `deputy approve <id>`: a person approves a change to a locked property
/// (spec §10.2, D28).
///
/// It shows the property's diff since it was locked and asks for
/// confirmation. It refuses to run without an interactive terminal, so an
/// agent's shell can't approve its own change, and so does `--json`, since
/// deputy never prompts then.
///
/// On yes, a changed property is locked again as it is now: its fingerprint
/// and source are replaced, and the seed and reproduce string of its
/// failure stay. The approval says the change is right, not that the bug is
/// fixed, so the entry is removed only once `verify` sees the property pass,
/// also with that seed. A removed or renamed property loses its entry.
class ApproveCommand extends DeputyCommand {
  ApproveCommand(super.session);

  @override
  String get name => 'approve';

  @override
  String get description =>
      'Show how a failed property changed since it was locked, and ask a '
      'person to approve the change.\n\n'
      'Runs only in an interactive terminal: an agent cannot approve its own '
      'change.';

  @override
  String get arguments => '<id>';

  @override
  List<String> get examples => [
    'deputy approve <id>    # the id from a property.changed_after_failure '
        'error',
  ];

  @override
  Future<CommandResult> execute() async {
    // Before anything else: an agent's shell gets no further.
    output.requireTerminal(
      step: '`deputy approve`',
      hint:
          'Ask a person to review the change and run `deputy approve <id>` '
          'in their own terminal.',
    );
    final rest = argResults!.rest;
    if (rest.length != 1) {
      throw usageError(
        '`deputy approve` takes one id, from a '
        'property.changed_after_failure error: `deputy approve <id>`.',
      );
    }
    final id = rest.single;
    final package = DartPackage.read(host.workingDirectory);
    final lock = PropertyLock.read(package.root);
    final entry = lock.entries[id];
    if (entry == null) {
      final ids = lock.entries.keys.toList()..sort();
      throw DeputyException(
        ErrorCode.lockUnknownId,
        'There is no property with id $id in $lockFile.',
        hint: ids.isEmpty
            ? '$lockFile locks no property, so there\'s nothing to approve.'
            : 'The locked ids are ${ids.join(', ')}. Run `deputy approve '
                  '<id>` with the id from the error.',
      );
    }

    final current = currentSource(package.root, entry);
    if (current != null && current.fingerprint == entry.fingerprint) {
      return ApproveResult(entry, ApproveChange.unchanged, approved: false);
    }
    final style = output.style;
    final out = host.stdout
      ..writeln(
        '${style.bold(entry.name)} (${entry.file}, id ${entry.id}) failed'
        '${entry.reproduce == null ? '' : ' (reproduce: ${entry.reproduce})'}'
        ', and was locked. ${current == null ? 'It is gone: removed or renamed.' : 'Since then it changed:'}',
      )
      ..writeln(style.dim('--- as locked'))
      ..writeln(style.dim('+++ now'));
    for (final line in lineDiff(entry.source, current?.source ?? '')) {
      out.writeln(switch (line[0]) {
        '-' => style.red(line),
        '+' => style.green(line),
        _ => line,
      });
    }
    out
      ..writeln(
        'A failed property is the spec. Approve only a change that makes it '
        'state the intended behaviour, never one that hides the bug.',
      )
      ..write(
        current == null
            ? 'Approve removing it, and drop its lock entry? [y/N] '
            : 'Approve this change to the property? [y/N] ',
      );
    final answer = host.readLine()?.trim().toLowerCase();
    final yes = answer == 'y' || answer == 'yes';
    if (!yes) {
      return ApproveResult(
        entry,
        current == null ? ApproveChange.removed : ApproveChange.changed,
        approved: false,
      );
    }
    if (current == null) {
      lock.entries.remove(id);
    } else {
      lock.entries[id] = entry.withSource(current);
    }
    lock.write(package.root);
    return ApproveResult(
      entry,
      current == null ? ApproveChange.removed : ApproveChange.changed,
      approved: true,
    );
  }
}

/// How a locked property differs from the lock.
enum ApproveChange { unchanged, changed, removed }

/// The result of `deputy approve`.
class ApproveResult implements CommandResult {
  ApproveResult(this.entry, this.change, {required this.approved});

  final LockEntry entry;
  final ApproveChange change;
  final bool approved;

  @override
  String get command => 'approve';

  @override
  int get exitCode => ExitCodes.ok;

  @override
  Map<String, Object?> toJson() => {
    'id': entry.id,
    'file': entry.file,
    'name': entry.name,
    'change': change.name,
    'approved': approved,
  };

  @override
  List<String> toLines(Style style) => [
    switch ((change, approved)) {
      (ApproveChange.unchanged, _) =>
        '"${entry.name}" is unchanged since it was locked: nothing to '
            'approve.',
      (_, false) => 'Not approved. $lockFile is unchanged.',
      (ApproveChange.removed, true) =>
        'Approved. "${entry.name}" is no longer in $lockFile. Commit '
            '$lockFile with the change.',
      (ApproveChange.changed, true) =>
        'Approved. "${entry.name}" is locked as it is now, until it passes '
            'with the seed of its failure (${entry.seed ?? 'none'}). Run '
            '`deputy verify`, then commit $lockFile with the change.',
    },
  ];
}
