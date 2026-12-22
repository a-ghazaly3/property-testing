// Copies sheriff's examples into the sheriff-write-properties skill (spec
// §10.1, §10.3): every `example/*.dart` file to
// `skills/sheriff-write-properties/references/examples/`, byte for byte, so
// an agent with only the skill installed reads the same files CI runs.
//
// Usage, from `sheriff/`:
//
//     dart run tool/sync_skill_examples.dart           # write the copies
//     dart run tool/sync_skill_examples.dart --check   # CI: fail on drift
//
// With --check it changes nothing, prints nothing and exits 0 when every copy
// matches its source. Otherwise it prints one line per difference to stderr,
// with the fix, and exits 1. Without --check it writes the copies and deletes
// `.dart` files in the skill that have no source.
import 'dart:io';

/// Where the examples live, relative to `sheriff/`.
const examplesDir = 'example';

/// Where the skill keeps its copies, relative to `sheriff/`.
const copiesDir = 'skills/sheriff-write-properties/references/examples';

void main(List<String> args) {
  final check = args.contains('--check');
  if (!Directory(examplesDir).existsSync()) {
    stderr.writeln('sync_skill_examples: no $examplesDir/ here. Run it from '
        'sheriff/: `dart run tool/sync_skill_examples.dart`.');
    exitCode = 2;
    return;
  }
  if (check) {
    final problems = drift();
    for (final problem in problems) {
      stderr.writeln(problem);
    }
    if (problems.isNotEmpty) exitCode = 1;
    return;
  }
  sync();
}

/// The differences between `example/` and the skill's copies, one line
/// each, with the fix. Empty when they match.
List<String> drift({String root = '.'}) {
  const fix = 'Run `dart run tool/sync_skill_examples.dart` in sheriff/.';
  final sources = _dartFiles('$root/$examplesDir');
  final copies = _dartFiles('$root/$copiesDir');
  return [
    for (final name in sources.keys)
      if (!copies.containsKey(name))
        '$copiesDir/$name is missing. $fix'
      else if (copies[name]!.readAsStringSync() !=
          sources[name]!.readAsStringSync())
        '$copiesDir/$name differs from $examplesDir/$name. Edit the one in '
            '$examplesDir/, then: $fix',
    for (final name in copies.keys)
      if (!sources.containsKey(name))
        '$copiesDir/$name has no source in $examplesDir/. $fix',
  ];
}

/// Writes every example into the skill, and deletes copies without a source.
void sync({String root = '.'}) {
  final sources = _dartFiles('$root/$examplesDir');
  final copies = Directory('$root/$copiesDir')..createSync(recursive: true);
  for (final MapEntry(key: name, value: file) in sources.entries) {
    file.copySync('${copies.path}/$name');
  }
  for (final MapEntry(key: name, value: file)
      in _dartFiles(copies.path).entries) {
    if (!sources.containsKey(name)) file.deleteSync();
  }
}

/// The `.dart` files directly in [path], by name, sorted.
Map<String, File> _dartFiles(String path) {
  final dir = Directory(path);
  if (!dir.existsSync()) return {};
  final files = dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  return {for (final f in files) f.uri.pathSegments.last: f};
}
