import 'package:path/path.dart' as p;

import '../package.dart';
import 'diagnostics.dart';
import 'test_events.dart';

/// Where the brief for compile-fix round [round] goes, relative to the
/// package root: `.dart_tool/deputy/briefs/verify-round-<round>.md`.
String fixBriefPath(int round) =>
    p.posix.join('.dart_tool', 'deputy', 'briefs', 'verify-round-$round.md');

/// The brief that sends compile or load errors in [files] back to the agent
/// (spec §6.7), for round [round] of at most [rounds].
///
/// [locked] lists the test files that hold a locked property (spec §10.2):
/// the agent may not change them.
String buildFixBrief({
  required DartPackage package,
  required List<String> files,
  required int round,
  required int rounds,
  List<Diagnostic> diagnostics = const [],
  List<LoadError> loadErrors = const [],
  Iterable<String> locked = const [],
}) {
  final tool = package.tool;
  final what = diagnostics.isNotEmpty
      ? 'The analyzer reports errors in the property tests'
      : 'The property tests fail to load when they run';
  final errors = StringBuffer();
  for (final d in diagnostics) {
    errors.writeln(
      '- `${d.file}:${d.line}:${d.column}`: ${d.message} '
      '(`${d.code}`)',
    );
  }
  for (final e in loadErrors) {
    errors
      ..writeln('- `${e.file}` failed to load:')
      ..writeln()
      ..writeln('  ```')
      ..writeln(e.message.trimRight().split('\n').map((l) => '  $l').join('\n'))
      ..writeln('  ```');
  }
  final lockedFiles = locked.toList()..sort();
  return '''
# Fix the property tests: round $round of $rounds

## Task

$what. Fix them so that `${_analyze(tool, files)}` reports no errors and
`$tool test ${files.join(' ')}` loads every file.

## Rules

- Change only files under `test/`. Never touch `lib/` or any other file:
  deputy undoes every change outside `test/` and fails the run.
- Never edit `deputy.lock`, and never delete a test file.${lockedFiles.isEmpty ? '' : '''
- Don't change these files: each holds a property that failed, and only a
  person may change it (`deputy approve`):
${lockedFiles.map((f) => '  - `$f`').join('\n')}'''}
- Fix only what stops the tests from compiling or loading. Don't change what
  a property checks, and don't weaken or delete a property to make it pass.
  A property that fails is a result, not an error to fix.
- Give every draw a label.

## Errors

${errors.toString().trimRight()}

## Test files

${files.map((f) => '- `$f`').join('\n')}

## When done

Print a one-paragraph summary of what you changed.
''';
}

String _analyze(String tool, List<String> files) =>
    '$tool analyze ${files.join(' ')}';
