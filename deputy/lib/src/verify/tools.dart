import 'dart:io';

import 'package:path/path.dart' as p;

import '../errors.dart';
import '../host.dart';
import '../package.dart';
import 'diagnostics.dart';
import 'test_events.dart';

/// How long each tool `verify` runs may take before deputy stops it.
class ToolTimeouts {
  const ToolTimeouts({
    this.format = const Duration(minutes: 2),
    this.analyze = const Duration(minutes: 5),
    this.pub = const Duration(minutes: 5),
    this.test = const Duration(minutes: 30),
  });

  final Duration format;
  final Duration analyze;
  final Duration pub;
  final Duration test;
}

/// The tools `verify` runs on the test files (spec §6.7): format, analyze,
/// a clean `pub get`, and the tests.
///
/// Each one runs with a timeout and is killed when it runs past it
/// (`tool.timed_out`, exit 4). A Flutter package gets `flutter analyze` and
/// `flutter test` (spec §6.1). Formatting always uses `dart format`, which
/// the Flutter SDK ships.
class VerifyTools {
  VerifyTools({
    required this.processes,
    required this.package,
    required this.log,
    this.timeouts = const ToolTimeouts(),
  });

  final ProcessRunner processes;
  final DartPackage package;
  final void Function(String line) log;
  final ToolTimeouts timeouts;

  /// The caches under `.dart_tool/` that `verify` deletes before it runs the
  /// tests. An agent could plant code there: `pub/bin/` holds the snapshot
  /// `dart test` itself runs from, and `test/` holds compiled tests.
  static const caches = ['.dart_tool/pub', '.dart_tool/test'];

  /// Formats [files] in place with `dart format`. A file that doesn't parse
  /// stays as it is: the analyzer reports why.
  Future<void> format(List<String> files) async {
    final result = await _run('dart', [
      'format',
      ...files,
    ], timeout: timeouts.format);
    if (result.exitCode != 0) {
      log(
        'deputy: `dart format` could not format every test file (exit code '
        '${result.exitCode}). The analyzer says why.',
      );
    }
  }

  /// The analyzer's errors in [files]. Warnings and infos don't stop a run,
  /// and aren't returned.
  Future<List<Diagnostic>> analyze(List<String> files) async {
    if (package.isFlutter) {
      // flutter analyze has no machine format.
      final arguments = [
        'analyze',
        '--no-pub',
        '--no-fatal-infos',
        '--no-fatal-warnings',
        ...files,
      ];
      final result = await _run(
        'flutter',
        arguments,
        timeout: timeouts.analyze,
      );
      final errors = [
        for (final d in parseFlutterDiagnostics(
          '${result.stdout}\n${result.stderr}',
          packageRoot: package.root,
        ))
          if (d.isError) d,
      ];
      if (result.exitCode != 0 && errors.isEmpty) {
        throw _failed('flutter', arguments, result);
      }
      return errors;
    }
    final arguments = ['analyze', '--format=machine', ...files];
    final result = await _run('dart', arguments, timeout: timeouts.analyze);
    final errors = [
      for (final d in parseMachineDiagnostics(
        '${result.stdout}\n${result.stderr}',
        packageRoot: package.root,
      ))
        if (d.isError) d,
    ];
    // 1, 2 and 3 mean infos, warnings and errors were found.
    if (result.exitCode > 3 ||
        result.exitCode < 0 ||
        (result.exitCode == 3 && errors.isEmpty)) {
      throw _failed('dart', arguments, result);
    }
    return errors;
  }

  /// Rebuilds what tests run from, so nothing an agent left in `.dart_tool/`
  /// runs: deletes [caches], then runs `<tool> pub get --enforce-lockfile`,
  /// which writes `.dart_tool/package_config.json` again from
  /// `pubspec.lock`, and fails when the lock file doesn't match.
  Future<void> prepare() async {
    for (final cache in caches) {
      final directory = Directory(
        p.joinAll([package.root, ...cache.split('/')]),
      );
      try {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      } on FileSystemException catch (e) {
        throw DeputyException(
          ErrorCode.toolFailed,
          'deputy could not delete $cache before running the tests: '
          '${e.message}.',
          hint: 'Delete it yourself (`rm -rf $cache`), then run deputy again.',
        );
      }
    }
    final arguments = ['pub', 'get', '--enforce-lockfile'];
    final result = await _run(package.tool, arguments, timeout: timeouts.pub);
    if (result.exitCode != 0) {
      throw DeputyException(
        ErrorCode.toolFailed,
        '`${package.tool} ${arguments.join(' ')}` failed with exit code '
        '${result.exitCode}: ${_firstLines(result.stderr, result.stdout)}',
        hint:
            'deputy resolves the package from pubspec.lock before it runs the '
            'tests. Run `${package.tool} pub get`, review and commit '
            'pubspec.lock, then run deputy again.',
      );
    }
  }

  /// Runs [files] with the JSON reporter and `SHERIFF_REPORT=json`, and
  /// reads the events.
  ///
  /// Throws `tool.timed_out` when the run takes too long, naming the tests
  /// still running; `verify.no_tests` when the files declare no tests; and
  /// `tool.failed` when the runner stopped without finishing.
  Future<TestRunReport> test(
    List<String> files, {
    required String rerun,
  }) async {
    final arguments = [
      'test',
      if (package.isFlutter) ...[
        '--no-pub',
        '--reporter',
        'json',
        '--dart-define=SHERIFF_REPORT=json',
      ] else ...[
        '--reporter',
        'json',
      ],
      ...files,
    ];
    final result = await _run(
      package.tool,
      arguments,
      timeout: timeouts.test,
      environment: const {'SHERIFF_REPORT': 'json'},
    );
    final report = parseTestEvents(result.stdout, packageRoot: package.root);
    final command = '${package.tool} test ${files.join(' ')}';
    if (result.timedOut) {
      final running = report.unfinished.map((t) => '"${t.name}"').toList();
      throw DeputyException(
        ErrorCode.toolTimedOut,
        '`$command` did not finish within ${_duration(timeouts.test)}, so '
        'deputy stopped it.'
        '${running.isEmpty ? '' : ' Still running: ${running.join(', ')}.'}',
        hint:
            'Run `$command` yourself to find the test that hangs or runs '
            'long, and fix it. Then run `$rerun` again.',
      );
    }
    // `dart test` exits with 79 when it found no tests.
    if (result.exitCode == 79 ||
        (report.finished &&
            report.tests.isEmpty &&
            report.loadErrors.isEmpty)) {
      throw DeputyException(
        ErrorCode.verifyNoTests,
        'The test files declare no tests: ${files.join(', ')}.',
        hint:
            'Write properties in them, or let an agent write them: '
            '`deputy generate lib/<file>.dart`.',
      );
    }
    if (!report.finished || (result.exitCode != 0 && result.exitCode != 1)) {
      throw _failed(package.tool, arguments, result);
    }
    // The runner says the run failed, but no test or file deputy can name
    // did: never report that as a pass.
    if ((report.success == false || result.exitCode == 1) &&
        report.loadErrors.isEmpty &&
        !report.tests.any((t) => t.status.fails)) {
      throw DeputyException(
        ErrorCode.toolFailed,
        '`$command` reported a failure (exit code ${result.exitCode}), but '
        'no test or test file it ran failed: '
        '${_firstLines(result.stderr, result.stdout)}',
        hint:
            'Run `$command` yourself to see which test failed, fix it, then '
            'run `$rerun` again.',
      );
    }
    return report;
  }

  Future<ProcessOutput> _run(
    String tool,
    List<String> arguments, {
    required Duration timeout,
    Map<String, String>? environment,
  }) async {
    final ProcessOutput result;
    try {
      result = await processes.run(
        tool,
        arguments,
        workingDirectory: package.root,
        environment: environment,
        timeout: timeout,
      );
    } on ProcessException catch (e) {
      throw DeputyException(
        ErrorCode.toolNotFound,
        '`$tool` could not be started: ${e.message}.',
        hint:
            'Install the ${tool == 'flutter' ? 'Flutter' : 'Dart'} SDK and put '
            '`$tool` on PATH, then run deputy again. `deputy doctor` checks '
            'the setup.',
      );
    }
    if (result.timedOut && arguments.first != 'test') {
      throw DeputyException(
        ErrorCode.toolTimedOut,
        '`$tool ${arguments.join(' ')}` did not finish within '
        '${_duration(timeout)}, so deputy stopped it.',
        hint:
            'Run it yourself in ${package.root} to see where it stalls (pub '
            'may be waiting for the network), then run deputy again.',
      );
    }
    return result;
  }

  DeputyException _failed(
    String tool,
    List<String> arguments,
    ProcessOutput result,
  ) => DeputyException(
    ErrorCode.toolFailed,
    '`$tool ${arguments.join(' ')}` failed with exit code '
    '${result.exitCode}: ${_firstLines(result.stderr, result.stdout)}',
    hint:
        'Run it yourself in ${package.root} to see the whole output, fix what '
        'it reports, then run deputy again.',
  );
}

/// The first lines of [text], or of [fallback] when [text] is empty.
String _firstLines(String text, String fallback) {
  final lines = [
    for (final line in (text.trim().isEmpty ? fallback : text).split('\n'))
      if (line.trim().isNotEmpty && !line.trimLeft().startsWith('{'))
        line.trim(),
  ];
  if (lines.isEmpty) return '(no output)';
  return [
    ...lines.take(5),
    if (lines.length > 5) '… (${lines.length - 5} more lines)',
  ].join('\n');
}

String _duration(Duration d) => d.inMinutes >= 1
    ? '${d.inMinutes} minute${d.inMinutes == 1 ? '' : 's'}'
    : '${d.inSeconds} second${d.inSeconds == 1 ? '' : 's'}';
