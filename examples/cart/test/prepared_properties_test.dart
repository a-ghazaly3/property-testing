// Runs each prepared property file in properties/ the way `deputy verify`
// runs tests (spec §6.7): `dart test --reporter json` with
// SHERIFF_REPORT=json. It then reads the one `SHERIFF/1` record each property
// prints (spec §4.2) and checks that every planted bug is reported with the
// expected shrunk counterexample (spec §9).
//
// The properties fail on purpose, so they live outside test/. This test
// passes when they fail the expected way.
@TestOn('vm')
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

const _smallestInt = '-9223372036854775808';

void main() {
  late final Directory package;
  late final Map<String, _Run> runs;

  setUpAll(() async {
    package = await _packageRoot();
    final files = [
      for (final entity in Directory('${package.path}/properties').listSync())
        if (entity is File && entity.path.endsWith('_test.dart'))
          entity.uri.pathSegments.last,
    ]..sort();
    final results = await Future.wait(files.map((f) => _run(package, f)));
    runs = {for (var i = 0; i < files.length; i++) files[i]: results[i]};
  });

  test('there is one prepared property file per file in lib/', () {
    final libraries = [
      for (final entity in Directory('${package.path}/lib').listSync())
        if (entity is File && entity.path.endsWith('.dart'))
          entity.uri.pathSegments.last.replaceFirst('.dart', '_test.dart'),
    ]..sort();
    expect(runs.keys, libraries);
  });

  test('each file reports exactly one failed property, and exits 1', () {
    for (final MapEntry(key: file, value: run) in runs.entries) {
      expect(run.loadErrors, isEmpty, reason: '$file failed to load');
      expect(run.exitCode, 1, reason: '$file\n${run.stderr}');
      expect(run.records, hasLength(1), reason: file);
      final record = run.records.single;
      expect(record.json['schema'], 1, reason: file);
      expect(record.json['status'], 'failed', reason: file);
      expect(record.json['verdict'], isNull, reason: file);
      expect(record.result, 'failure', reason: file);
      // deputy finds the property in the user's file through root_url
      // (spec §4.2): url points inside sheriff.
      expect(record.rootUrl, endsWith('/properties/$file'), reason: file);
    }
  });

  test('the counter shrinks to the shortest step sequence', () {
    final record = runs['counter_test.dart']!.records.single;
    expect(record.testName, 'Counter add and reset match a plain running sum');
    expect(record.json['kind'], 'stateful');
    expect(record.failure['counterexample'], isEmpty);
    expect(record.failure['steps'], [
      'add(by: 1)',
      for (var i = 0; i < 10; i++) 'add(by: 10)',
      'reset()',
    ]);
    expect(
      record.failure['stepFailure'],
      "invariant 'count matches model' failed after step 12",
    );
    expect(record.failure['error'], 'Expected: <0>\n  Actual: <101>');
  });

  // With the pinned seed, the codec and cart cases are already minimal, so
  // these two checks pin the report, not the shrinker.
  test('codec reports [-1]', () {
    final record = runs['codec_test.dart']!.records.single;
    expect(record.testName, 'encode and decode decode undoes encode');
    expect(record.json['kind'], 'forAll');
    expect(record.failure['counterexample'], [
      {'label': 'xs', 'value': '[-1]'},
    ]);
    expect(record.failure['steps'], isNull);
  });

  test('discount overflows at the smallest int', () {
    final record = runs['discount_test.dart']!.records.single;
    expect(
      record.testName,
      'applyDiscount a discount never raises the amount to pay',
    );
    expect(record.json['kind'], 'forAll');
    expect(record.failure['counterexample'], [
      {'label': 'discount', 'value': '1'},
      {'label': 'subtotal', 'value': _smallestInt},
    ]);
  });

  // The cart bug is built for the exhaust phase (A12, stretch), and v0.1
  // doesn't require random cases to find it (spec §9). With the pinned seed
  // they do.
  test('cart charges a free item the minimum', () {
    final record = runs['cart_test.dart']!.records.single;
    expect(
      record.testName,
      'applyPromo a promotion never raises the total above the subtotal',
    );
    expect(record.json['kind'], 'property');
    expect(record.failure['counterexample'], [
      {'label': 'cart', 'value': 'Cart([Item(0, 1)])'},
      {'label': 'promo', 'value': 'Promo.none'},
    ]);
  });
}

/// The `cart` package's root directory, wherever the test runs from.
Future<Directory> _packageRoot() async {
  final library = await Isolate.resolvePackageUri(
    Uri.parse('package:cart/cart.dart'),
  );
  return File.fromUri(library!).parent.parent;
}

/// One `dart test` run of a file in properties/.
final class _Run {
  _Run(this.exitCode, this.stderr, this.records, this.loadErrors);

  final int exitCode;
  final String stderr;
  final List<_Record> records;

  /// Errors from loading the suite, such as a compile error. They arrive as
  /// `error` events on a test named "loading …", with exit code 1: the same
  /// exit code a failed property gives.
  final List<String> loadErrors;
}

/// A `SHERIFF/1` record, with what the test events say about its test.
final class _Record {
  _Record(this.json, this.testName, this.rootUrl, this.result);

  final Map<String, Object?> json;
  final String testName;
  final String rootUrl;

  /// The `testDone` result: `success`, `failure` or `error`.
  final String? result;

  Map<String, Object?> get failure => json['failure']! as Map<String, Object?>;
}

Future<_Run> _run(Directory package, String file) async {
  // Start from a clean environment for sheriff: a SHERIFF_SEED or
  // SHERIFF_RUNS from outside would override the seed each file pins.
  final environment = {
    for (final MapEntry(:key, :value) in Platform.environment.entries)
      if (!key.startsWith('SHERIFF_')) key: value,
    'SHERIFF_REPORT': 'json',
  };
  final process = await Process.start(
    Platform.resolvedExecutable,
    ['test', '--reporter', 'json', 'properties/$file'],
    workingDirectory: package.path,
    environment: environment,
    includeParentEnvironment: false,
  );
  final stdout = process.stdout.transform(utf8.decoder).join();
  final stderr = process.stderr.transform(utf8.decoder).join();
  // The test's own timeout wouldn't stop a hung child, so kill it here.
  final exitCode = await process.exitCode.timeout(
    const Duration(minutes: 2),
    onTimeout: () {
      process.kill();
      return -1;
    },
  );

  final tests = <int, Map<String, Object?>>{};
  final results = <int, String>{};
  final printed = <(int, String)>[];
  final loadErrors = <String>[];
  for (final line in LineSplitter.split(await stdout)) {
    if (!line.startsWith('{')) continue;
    final event = jsonDecode(line) as Map<String, Object?>;
    switch (event['type']) {
      case 'testStart':
        final test = event['test']! as Map<String, Object?>;
        tests[test['id']! as int] = test;
      case 'print':
        printed.add((event['testID']! as int, event['message']! as String));
      case 'error':
        final name = tests[event['testID']]?['name'] as String? ?? '';
        if (name.startsWith('loading ')) {
          loadErrors.add(event['error']! as String);
        }
      case 'testDone':
        results[event['testID']! as int] = event['result']! as String;
    }
  }

  const prefix = 'SHERIFF/1 ';
  final records = [
    for (final (testId, message) in printed)
      if (message.startsWith(prefix))
        _Record(
          jsonDecode(message.substring(prefix.length)) as Map<String, Object?>,
          tests[testId]!['name']! as String,
          // test_core sends root_url only when the first stack frame isn't
          // already in the suite file. Otherwise url is the suite file.
          (tests[testId]!['root_url'] ?? tests[testId]!['url'])! as String,
          results[testId],
        ),
  ];
  return _Run(exitCode, await stderr, records, loadErrors);
}
