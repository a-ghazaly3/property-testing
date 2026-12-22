import 'dart:io';

import 'package:path/path.dart' as p;

import '../config.dart';
import '../package.dart';
import '../scan/model.dart';
import '../scan/scanner.dart';
import '../scan/sdk.dart';
import 'rules.dart';
import 'skill_references.dart';

/// The headings of the brief's sections, in order (spec §6.4).
const briefSections = [
  '1. Task',
  '2. Rules',
  '3. Target source',
  '4. Scan result',
  '5. sheriff API sheet',
  '6. Pattern catalogue',
  '7. Conventions',
  '8. When done',
];

/// The brief that asks an agent to write sheriff properties for [target], a
/// path relative to the package root with `/` separators (spec §6.4).
///
/// It scans [target] for its scan result. It shows only the target's own
/// source and scan result, never other files in the package.
///
/// [environment] and [warn] are passed to [findDartSdk], the same way
/// `deputy scan` does, so a deputy built with `dart compile exe` still finds
/// the SDK (spec §6.3).
Future<String> buildBrief({
  required DartPackage package,
  required DeputyConfig config,
  required String target,
  Map<String, String>? environment,
  void Function(String message)? warn,
}) async {
  final root = p.normalize(p.absolute(package.root));
  final absolute = p.join(root, target);
  final sdk = findDartSdk(
    environment: environment ?? Platform.environment,
    packageRoot: package.root,
    windows: Platform.isWindows,
    warn: warn,
  );
  final scans = await Scanner(
    root,
    sdkPath: sdk,
  ).scan([p.normalize(absolute)], tool: package.tool);
  return renderBrief(
    package: package,
    config: config,
    target: target,
    source: File(absolute).readAsStringSync(),
    scan: scans.single,
  );
}

/// The test file the brief for [target] asks the agent to write:
/// `<tests>/<target>_test.dart`, `tests` from `deputy.yaml` (spec §6.4).
String briefTestFile(DeputyConfig config, String target) =>
    '${config.tests}/${p.posix.basenameWithoutExtension(target)}_test.dart';

/// The brief for [target], given its [source] and its [scan].
String renderBrief({
  required DartPackage package,
  required DeputyConfig config,
  required String target,
  required String source,
  required FileScan scan,
}) {
  final tool = package.tool;
  final testFile = briefTestFile(config, target);
  final modelBased = [
    for (final c in scan.candidates)
      if (c.pattern == Pattern.modelBased) ...c.declarations,
  ];
  final testImport = package.isFlutter
      ? 'package:flutter_test/flutter_test.dart'
      : 'package:test/test.dart';
  final imports = [
    if (p.posix.isWithin('lib', target))
      'package:${package.name}/${p.posix.relative(target, from: 'lib')}',
    'package:sheriff/sheriff.dart',
    testImport,
  ];
  final example = scan.declarations.isEmpty
      ? ''
      : ' (`${scan.declarations.last.name}`)';
  String section(int n) => '## ${briefSections[n - 1]}';

  return '''
# Write sheriff properties for `$target`

${section(1)}

Write sheriff properties for the public declarations in `$target`, guided by
the scan result below. Pick a pattern from the catalogue for each candidate.
${modelBased.isEmpty ? 'Use behaviours for classes whose methods change their state.' : 'Use behaviours (the model-based pattern) for ${_list(modelBased)}.'}

${section(2)}

$onlyTestRule
$labelRule
- Never weaken a property to make it pass: don't loosen an `expect`, narrow a
  generator, add an `assume` or `where`, lower `runs`, add `skip:`, or delete
  it.
- When the code looks wrong, leave the failing property in place and say so
  in your summary. A property that fails is a result, not an error to fix.
- If the package has a `deputy.lock`, read it. Don't change a locked property
  or anything it uses in its file (generators, behaviours, helpers,
  imports): only a person may change it, with `deputy approve`. Never edit
  `deputy.lock`.
- Use only names from the API sheet below. Never use `Random`,
  `DateTime.now()` or anything else nondeterministic: every value comes from
  a generator through `t.draw`.

${section(3)}

${_fenced(source)}

${section(4)}

${_scanResult(scan, tool)}

${section(5)}

The sheriff-write-properties skill's `references/api.md`:

$apiSheet
${section(6)}

The sheriff-write-properties skill's `references/patterns.md`:

$patternCatalogue
${section(7)}

- Put the properties in `$testFile`, the one test file for `$target`.
- Write one `group` per declaration, named after it$example.
- Pass `labels:` to every `forAll`, and label every draw.
- Import ${imports.map((i) => '`$i`').join(', ')}.
- Check the file with `$tool analyze` and `$tool test`.

${section(8)}

Print a one-paragraph summary: the properties you wrote, and for each one
that fails, its counterexample and why you think the code is wrong.
''';
}

/// The scan result for one file, in Markdown.
String _scanResult(FileScan scan, String tool) {
  final out = StringBuffer(
    '`deputy scan ${scan.path}` found these public declarations, and these '
    'candidate properties.',
  );
  if (scan.analysisErrors > 0) {
    out.write(
      ' The file has ${scan.analysisErrors} analysis '
      'error${scan.analysisErrors == 1 ? '' : 's'} (see `$tool analyze '
      '${scan.path}`), so some types may be unresolved.',
    );
  }
  out
    ..writeln()
    ..writeln()
    ..writeln('Declarations:')
    ..writeln();
  if (scan.declarations.isEmpty) out.writeln('- none');
  for (final d in scan.declarations) {
    final purity = switch (d.purity) {
      null => '',
      Purity.likely => ', likely pure',
      Purity.unlikely => ', impure: ${d.impurities.join('; ')}',
    };
    out.writeln(
      '- `${d.name}` (${d.kind.json}, line ${d.line}$purity): '
      '`${d.signature}`',
    );
  }
  out
    ..writeln()
    ..writeln(
      'Candidates (the pattern, what it is about, and the strongest verdict '
      'the property could reach):',
    )
    ..writeln();
  if (scan.candidates.isEmpty) out.writeln('- none');
  for (final c in scan.candidates) {
    out.writeln(
      '- ${c.pattern.json} on ${_list(c.declarations)}: ${c.reach.json}. '
      '${c.why}',
    );
  }
  return out.toString().trimRight();
}

/// [source] in a Dart code fence longer than any run of backticks in it.
String _fenced(String source) {
  final longest = RegExp('`+')
      .allMatches(source)
      .fold(0, (n, m) => m.group(0)!.length > n ? m.group(0)!.length : n);
  final fence = '`' * (longest < 3 ? 3 : longest + 1);
  return '${fence}dart\n${source.endsWith('\n') ? source : '$source\n'}$fence';
}

String _list(List<String> names) => names.map((n) => '`$n`').join(', ');
