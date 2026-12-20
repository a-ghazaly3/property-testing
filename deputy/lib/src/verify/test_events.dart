import 'dart:convert';

import 'package:path/path.dart' as p;

import 'paths.dart';
import 'record.dart';

/// How one test ended, as `verify` reports it.
enum TestStatus {
  /// The test passed. For a property: every case held.
  passed('passed'),

  /// The test failed. For a property: sheriff found a counterexample.
  failed('failed'),

  /// A property's health check failed (spec §3.4): too many cases were
  /// filtered out, or a case was too large. The property needs rework.
  healthCheck('healthCheck'),

  /// The test was skipped.
  skipped('skipped'),

  /// The test started but never finished: the run stopped (a timeout or a
  /// crash) while it ran.
  didNotFinish('didNotFinish');

  const TestStatus(this.json);

  final String json;

  /// Whether this status fails the run.
  bool get fails =>
      this == failed || this == healthCheck || this == didNotFinish;
}

/// One test from a `dart test --reporter json` run (or `flutter test`).
class TestOutcome {
  TestOutcome({
    required this.id,
    required this.name,
    required this.file,
    required this.line,
    required this.status,
    this.record,
    this.errors = const [],
  });

  /// The test's id in the event stream (`testID`). It holds for one run.
  final int id;

  /// The full name: the groups' names and the test's description, joined
  /// with spaces.
  final String name;

  /// The file that declares the test, relative to the package root with `/`
  /// separators, or null when the events don't say.
  final String? file;

  /// The line of the declaration in [file], or null.
  final int? line;

  final TestStatus status;

  /// The test's `SHERIFF/1` record, or null when it isn't a sheriff property
  /// (a plain `test`), or printed none.
  final SheriffRecord? record;

  /// The errors the test reported, in order.
  final List<String> errors;

  /// Whether this is a sheriff property.
  bool get isProperty => record != null;
}

/// A test file that failed to load: it doesn't compile, its `main` threw
/// while declaring tests, or it doesn't exist.
class LoadError {
  LoadError(this.file, this.message);

  /// Relative to the package root, with `/` separators.
  final String file;

  /// What the test runner said, e.g. `Failed to load "…": …`.
  final String message;

  Map<String, Object?> toJson() => {'file': file, 'message': message};
}

/// What one test run reported, read from its JSON event stream.
class TestRunReport {
  TestRunReport({
    required this.tests,
    required this.loadErrors,
    required this.finished,
    required this.success,
  });

  /// The tests that ran or were skipped, in the order they started. Hidden
  /// tests that passed (`loading …`, `(setUpAll)`, `(tearDownAll)`) aren't
  /// listed.
  final List<TestOutcome> tests;

  /// The files that failed to load. Their tests aren't in [tests].
  final List<LoadError> loadErrors;

  /// Whether the stream ended with a `done` event. It doesn't when the run
  /// crashed or was killed.
  final bool finished;

  /// The `done` event's `success`, or null when there was none.
  final bool? success;

  /// The tests that started but never finished.
  List<TestOutcome> get unfinished => [
    for (final t in tests)
      if (t.status == TestStatus.didNotFinish) t,
  ];
}

/// Reads the JSON reporter's events (one JSON object per line) from a test
/// run in [packageRoot].
///
/// Lines that aren't a JSON object (Flutter prints some), unknown event
/// types and unknown keys are skipped. Load and compile errors arrive as
/// `error` events on a `loading <file>` test, with the same exit code as a
/// failed test, so they're told apart here and listed in
/// [TestRunReport.loadErrors], never as failed tests.
///
/// A test's file and line come from `root_url` and `root_line` when the
/// event has them (a sheriff property: `url` then points inside sheriff),
/// and otherwise from `url` and `line` (a plain `test`, whose first stack
/// frame is in the suite file). When neither is a file in the package, the
/// suite's path is used.
TestRunReport parseTestEvents(String stdout, {required String packageRoot}) {
  final suites = <int, String>{};
  final tests = <int, _Test>{};
  final order = <int>[];
  var finished = false;
  bool? success;

  _Test test(int id) => tests.putIfAbsent(id, () {
    order.add(id);
    return _Test(id);
  });

  for (final line in LineSplitter.split(stdout)) {
    final text = line.trim();
    if (!text.startsWith('{')) continue;
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      continue;
    }
    if (decoded is! Map<String, Object?>) continue;
    final event = decoded;
    switch (event['type']) {
      case 'suite':
        if (event['suite'] case {
          'id': final int id,
          'path': final String path,
        }) {
          suites[id] = _relative(path, packageRoot);
        }
      case 'testStart':
        if (event['test'] case final Map<String, Object?> json) {
          if (json['id'] case final int id) test(id).start(json);
        }
      case 'print':
        if ((event['testID'], event['message']) case (
          final int id,
          final String message,
        )) {
          final t = test(id);
          t.record ??= SheriffRecord.tryParse(message);
        }
      case 'error':
        if ((event['testID'], event['error']) case (
          final int id,
          final String error,
        )) {
          test(id).errors.add(error);
        }
      case 'testDone':
        if (event['testID'] case final int id) {
          final t = test(id)
            ..result = event['result'] is String
                ? event['result']! as String
                : 'error'
            ..skipped = event['skipped'] == true
            ..hidden = event['hidden'] == true;
          t.done = true;
        }
      case 'done':
        finished = true;
        success = event['success'] is bool ? event['success']! as bool : null;
    }
  }

  final outcomes = <TestOutcome>[];
  final loadErrors = <LoadError>[];
  for (final id in order) {
    final t = tests[id]!;
    final suite = suites[t.suiteId];
    if (t.isLoad) {
      if (t.errors.isNotEmpty || (t.done && t.result != 'success')) {
        final file = suite ?? _loadingFile(t.name, packageRoot);
        loadErrors.add(
          LoadError(
            file,
            t.errors.isEmpty ? 'Failed to load "$file".' : t.errors.join('\n'),
          ),
        );
      }
      continue;
    }
    if (!t.started) continue;
    if (t.hidden && t.result == 'success' && t.errors.isEmpty) continue;

    final root = _fileIn(t.rootUrl, packageRoot);
    final own = _fileIn(t.url, packageRoot);
    outcomes.add(
      TestOutcome(
        id: id,
        name: t.name,
        file: root ?? own ?? suite,
        line: root != null
            ? t.rootLine
            : own != null
            ? t.line
            : null,
        status: _status(t),
        record: t.record,
        errors: t.errors,
      ),
    );
  }
  return TestRunReport(
    tests: outcomes,
    loadErrors: loadErrors,
    finished: finished,
    success: success,
  );
}

TestStatus _status(_Test t) {
  if (!t.done) return TestStatus.didNotFinish;
  if (t.skipped && t.errors.isEmpty) return TestStatus.skipped;
  // Any error fails the test, even one that arrived after `testDone` said
  // success ("This test failed after it had already completed"): the runner
  // reports those as later `error` events, and the run as unsuccessful.
  final failedRun = t.result != 'success' || t.errors.isNotEmpty;
  return switch (t.record?.status) {
    'failed' => TestStatus.failed,
    'healthCheck' => TestStatus.healthCheck,
    // A property that held, in a test that still failed (a tearDown threw,
    // or an error came after it completed), failed.
    _ => failedRun ? TestStatus.failed : TestStatus.passed,
  };
}

/// [path] relative to [root], with `/` separators. Flutter names suites by
/// absolute path, `dart test` by relative path.
String _relative(String path, String root) =>
    packageRelative(path, root) ?? path.replaceAll(r'\', '/');

/// The file a `file:` [url] names, relative to [root], or null when it
/// isn't a file in the package.
String? _fileIn(String? url, String root) {
  if (url == null) return null;
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'file') return null;
  final path = p.fromUri(uri);
  return p.isAbsolute(path) ? packageRelative(path, root) : null;
}

/// The file in a `loading <file>` test's name.
String _loadingFile(String name, String root) =>
    _relative(name.substring(_Test.loading.length), root);

/// What the events said about one test, as they arrived.
class _Test {
  _Test(this.id);

  static const loading = 'loading ';

  final int id;
  var started = false;
  var name = '';
  int? suiteId;
  var groupIds = const <Object?>[];
  String? url;
  int? line;
  String? rootUrl;
  int? rootLine;
  SheriffRecord? record;
  final errors = <String>[];
  var done = false;
  String? result;
  var skipped = false;
  var hidden = false;

  /// The runner's `loading <file>` test: it has no group, while every
  /// declared test is in at least the suite's root group.
  bool get isLoad => groupIds.isEmpty && name.startsWith(loading);

  void start(Map<String, Object?> json) {
    started = true;
    name = json['name'] is String ? json['name']! as String : '';
    suiteId = json['suiteID'] is int ? json['suiteID']! as int : null;
    groupIds = json['groupIDs'] is List
        ? json['groupIDs']! as List<Object?>
        : const [];
    url = json['url'] is String ? json['url']! as String : null;
    line = json['line'] is int ? json['line']! as int : null;
    rootUrl = json['root_url'] is String ? json['root_url']! as String : null;
    rootLine = json['root_line'] is int ? json['root_line']! as int : null;
  }
}
