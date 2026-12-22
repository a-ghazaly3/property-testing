import 'dart:io';

import 'package:path/path.dart' as p;

import '../brief/brief.dart';
import '../config.dart';
import '../errors.dart';
import '../output.dart';
import '../package.dart';
import '../scan/targets.dart';
import 'deputy_command.dart';

/// `deputy brief`: prints the brief for one target, for an agent already in
/// a session (spec §6.4, §10.2).
///
/// It is the brief `generate` writes, built the same way, but printed on
/// stdout instead of written to a file. It changes nothing in the package.
class BriefCommand extends DeputyCommand {
  BriefCommand(super.session);

  @override
  String get name => 'brief';

  @override
  String get description =>
      'Print the brief for one file: the task, the rules, the source, the '
      'scan result and the sheriff API sheet.\n\n'
      'For an agent already in a session: read the brief, write the tests, '
      'then run `deputy verify`. Run it from the package root. It changes '
      'nothing; `deputy generate --agent print` writes the same brief to a '
      'file.';

  @override
  String get arguments => '<file>';

  @override
  List<String> get examples => [
    'deputy brief lib/cart.dart',
    'deputy brief lib/cart.dart --json',
  ];

  @override
  Future<CommandResult> execute() async {
    final args = argResults!.rest;
    if (args.length != 1) {
      throw DeputyException(
        ErrorCode.usageInvalid,
        args.isEmpty
            ? '`deputy brief` needs one Dart file.'
            : '`deputy brief` takes one Dart file, and it was given '
                  '${args.length}: ${args.map((a) => '`$a`').join(', ')}.',
        hint: args.isEmpty
            ? 'Name the code to brief, e.g. `deputy brief lib/cart.dart`.'
            : 'Run it once per file, e.g. `deputy brief ${shellQuote(args.first)}`.',
      );
    }
    final package = DartPackage.read(host.workingDirectory);
    final config = DeputyConfig.read(package.root) ?? const DeputyConfig();
    final argument = args.single;
    if (FileSystemEntity.isDirectorySync(p.join(package.root, argument))) {
      throw DeputyException(
        ErrorCode.usageInvalid,
        '`deputy brief` takes one Dart file, and `$argument` is a directory.',
        hint:
            'Name one file in it, e.g. `deputy brief lib/cart.dart`. To see '
            'what a directory holds, run `deputy scan ${shellQuote(argument)}`.',
      );
    }
    final path = resolveTargets(package.root, [argument], command: name).single;
    final target = p.relative(path, from: package.root).replaceAll(r'\', '/');
    final brief = await buildBrief(
      package: package,
      config: config,
      target: target,
      environment: host.environment,
      warn: output.log,
    );
    final result = BriefResult(
      package: package,
      target: target,
      testFile: briefTestFile(config, target),
      brief: brief,
    );
    if (!output.json) {
      output.log(
        'deputy: write the tests in ${result.testFile}, then run '
        '`${result.next}`.',
      );
    }
    return result;
  }
}

/// The result of `deputy brief` (`deputy.brief/1`).
class BriefResult implements CommandResult {
  BriefResult({
    required this.package,
    required this.target,
    required this.testFile,
    required this.brief,
  });

  final DartPackage package;

  /// The target, relative to the package root, with `/` separators.
  final String target;

  /// The test file the brief asks for, relative to the package root.
  final String testFile;

  /// The brief, in Markdown.
  final String brief;

  /// The command that checks the tests the agent writes.
  String get next => 'deputy verify ${shellQuote(testFile)}';

  @override
  String get command => 'brief';

  @override
  int get exitCode => ExitCodes.ok;

  @override
  Map<String, Object?> toJson() => {
    'package': {
      'name': package.name,
      'root': package.root,
      'flutter': package.isFlutter,
    },
    'target': target,
    'testFile': testFile,
    'brief': brief,
    'next': next,
  };

  /// The brief itself, so `deputy brief lib/cart.dart > brief.md` saves it.
  /// The next step goes to stderr.
  @override
  List<String> toLines(Style style) => brief.trimRight().split('\n');
}
