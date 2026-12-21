import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../errors.dart';
import '../output.dart';
import '../package.dart';
import '../scan/model.dart';
import '../scan/scanner.dart';
import '../scan/sdk.dart';
import '../scan/targets.dart';
import 'deputy_command.dart';

/// `deputy scan`: static analysis of the targets, no AI (spec §6.3).
///
/// Writes `.dart_tool/deputy/scan.json` in the package, and prints a summary,
/// or with `--json` the same `deputy.scan/1` document.
class ScanCommand extends DeputyCommand {
  ScanCommand(super.session);

  /// Where the scan result goes, relative to the package root.
  static final outputPath = p.posix.join('.dart_tool', 'deputy', 'scan.json');

  @override
  String get name => 'scan';

  @override
  String get description =>
      'Find the public functions and classes in the given Dart files and '
      'directories, and suggest property patterns for them, each with the '
      'strongest verdict it could reach. No AI is involved.\n\n'
      'Run it from the package root. Directories are scanned recursively, '
      'skipping hidden directories, build/, nested packages and generated '
      'files (${generatedSuffixes.join(', ')}). Writes $outputPath.';

  @override
  String get arguments => '<file|dir>...';

  @override
  List<String> get examples => [
    'deputy scan lib/cart.dart',
    'deputy scan lib/ --json',
  ];

  @override
  Future<CommandResult> execute() async {
    final targets = argResults!.rest;
    if (targets.isEmpty) {
      throw DeputyException(
        ErrorCode.usageInvalid,
        '`deputy scan` needs at least one file or directory.',
        hint:
            'Name what to scan, e.g. `deputy scan lib/` or '
            '`deputy scan lib/cart.dart`.',
      );
    }
    final package = DartPackage.read(host.workingDirectory);
    final files = resolveTargets(package.root, targets);
    final sdk = findDartSdk(
      environment: host.environment,
      packageRoot: package.root,
      windows: Platform.isWindows,
      warn: output.log,
    );
    final scans = await Scanner(
      package.root,
      sdkPath: sdk,
    ).scan(files, tool: package.tool);
    for (final scan in scans.where((s) => s.analysisErrors > 0)) {
      output.log(
        'deputy: warning: ${scan.path} has ${scan.analysisErrors} analysis '
        'error${scan.analysisErrors == 1 ? '' : 's'}, so some types may be '
        'unresolved and its results less reliable. Run '
        '`${package.tool} analyze ${scan.path}`.',
      );
    }
    final result = ScanResult(package: package, files: scans);
    final file = File(p.join(package.root, outputPath));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({'schema': schemaId(result.command), ...result.toJson()})}\n',
    );
    return result;
  }
}

/// The result of `deputy scan` (`deputy.scan/1`).
class ScanResult implements CommandResult {
  ScanResult({required this.package, required this.files});

  final DartPackage package;
  final List<FileScan> files;

  int get declarationCount =>
      files.fold(0, (sum, f) => sum + f.declarations.length);
  int get candidateCount =>
      files.fold(0, (sum, f) => sum + f.candidates.length);

  @override
  String get command => 'scan';

  @override
  int get exitCode => ExitCodes.ok;

  @override
  Map<String, Object?> toJson() => {
    'package': {'name': package.name, 'root': package.root},
    'output': ScanCommand.outputPath,
    'files': [for (final f in files) f.toJson()],
    'totals': {
      'files': files.length,
      'declarations': declarationCount,
      'candidates': candidateCount,
    },
  };

  @override
  List<String> toLines(Style style) {
    String plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
    final lines = [
      'Scanned ${plural(files.length, 'file')} in ${package.name}: '
          '${plural(declarationCount, 'declaration')}, '
          '${plural(candidateCount, 'candidate')}.',
    ];
    for (final file in files) {
      lines
        ..add('')
        ..add(style.bold(file.path));
      if (file.analysisErrors > 0) {
        lines.add(
          '  ${style.yellow('warning')}: ${plural(file.analysisErrors, 'analysis error')}; '
          'results may be less reliable. Run `${package.tool} analyze '
          '${file.path}`.',
        );
      }
      if (file.declarations.isEmpty) {
        lines.add('  ${style.dim('no public declarations')}');
      }
      final byFirst = <String, List<Candidate>>{};
      for (final c in file.candidates) {
        (byFirst[c.declarations.first] ??= []).add(c);
      }
      for (final d in file.declarations) {
        final purity = switch (d.purity) {
          null => '',
          Purity.likely => ', likely pure',
          Purity.unlikely =>
            ', ${style.yellow('impure')}: ${d.impurities.first}',
        };
        lines.add('  ${d.name} (${d.kind.json}, line ${d.line})$purity');
        for (final c in byFirst[d.name] ?? const <Candidate>[]) {
          final reach = c.reach.json.padRight(18);
          lines.add(
            '    ${c.pattern.json.padRight(14)}'
            '${c.reach == Reach.testedOnly ? style.yellow(reach) : style.green(reach)}'
            '${c.why}',
          );
        }
      }
    }
    lines
      ..add('')
      ..add('Wrote ${ScanCommand.outputPath}.')
      ..add(
        candidateCount == 0
            ? 'No candidates: nothing public and pure, and no pattern fits.'
            : 'Next: write a sheriff property for each candidate, under test/.',
      );
    return lines;
  }
}
