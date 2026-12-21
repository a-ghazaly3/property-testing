// deputy's end-to-end test on examples/cart (ticket B8, spec §9).
//
// It builds deputy with `dart compile exe`, as the agent trial does
// (spec §10.4), and runs it as a separate process on a scratch copy of
// examples/cart: a fresh one-commit git repository with only `lib/`,
// `pubspec.yaml`, `analysis_options.yaml`, the lock file and `deputy.yaml`,
// whose sheriff is a path dependency on an export of this checkout's
// `sheriff/`. In place of a live agent, a `custom` agent (a shell script)
// copies the prepared property for each target from
// examples/cart/properties/ into test/sheriff/.
//
// The tests run in order and share the copy: each step starts from the state
// the one before it left.
@TestOn('vm && !windows')
@Tags(['e2e'])
@Timeout(Duration(minutes: 6))
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

/// The repository root: tests run from `deputy/`.
final _repo = p.normalize(p.absolute('..'));

const _smallestInt = '-9223372036854775808';

const _targets = [
  'lib/cart.dart',
  'lib/codec.dart',
  'lib/counter.dart',
  'lib/discount.dart',
];

const _counterName = 'Counter add and reset match a plain running sum';
const _codecName = 'encode and decode decode undoes encode';
const _discountName = 'applyDiscount a discount never raises the amount to pay';
const _cartName =
    'applyPromo a promotion never raises the total above the subtotal';

/// Each planted bug the engine can check in v0.1 (spec §9), as the prepared
/// property reports it: the counterexample, or a stateful property's steps
/// and step failure. `examples/cart/properties/README.md` has the same table.
final _expected = <String, Map<String, Object?>>{
  _counterName: {
    'counterexample': <Object?>[],
    'steps': [
      'add(by: 1)',
      for (var i = 0; i < 10; i++) 'add(by: 10)',
      'reset()',
    ],
    'stepFailure': "invariant 'count matches model' failed after step 12",
  },
  _codecName: {
    'counterexample': [
      {'label': 'xs', 'value': '[-1]'},
    ],
    'steps': null,
    'stepFailure': null,
  },
  _discountName: {
    'counterexample': [
      {'label': 'discount', 'value': '1'},
      {'label': 'subtotal', 'value': _smallestInt},
    ],
    'steps': null,
    'stepFailure': null,
  },
  // Built for the exhaust phase (A12, stretch); random cases find it with the
  // prepared property's bounds and seed.
  _cartName: {
    'counterexample': [
      {'label': 'cart', 'value': 'Cart([Item(0, 1)])'},
      {'label': 'promo', 'value': 'Promo.none'},
    ],
    'steps': null,
    'stepFailure': null,
  },
};

void main() {
  late Directory scratch;
  late String deputyExe;
  late Directory cart;

  /// Runs the compiled deputy in the copy, with `--json`, and checks its
  /// output against its schema.
  Future<_DeputyRun> run(List<String> args) async {
    final process = await Process.start(
      deputyExe,
      [...args, '--json'],
      workingDirectory: cart.path,
      environment: _environment(),
      includeParentEnvironment: false,
    );
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.transform(utf8.decoder).join();
    // The test's own timeout wouldn't stop a hung deputy, so kill it here.
    final exitCode = await process.exitCode.timeout(
      const Duration(minutes: 3),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    final run = _DeputyRun(args, exitCode, await stdout, await stderr);
    if (exitCode == -1) fail('deputy timed out.\n${run.describe()}');
    expectMatchesSchema(run.json);
    return run;
  }

  String gitIn(List<String> args) => git(cart, args);

  setUpAll(() async {
    scratch = Directory.systemTemp.createTempSync('deputy_e2e_');
    addTearDown(() => scratch.deleteSync(recursive: true));

    deputyExe = p.join(scratch.path, 'bin', 'deputy');
    Directory(p.dirname(deputyExe)).createSync();
    await _dart([
      'compile',
      'exe',
      p.join(_repo, 'deputy', 'bin', 'deputy.dart'),
      '-o',
      deputyExe,
    ], _repo);

    // The sheriff export (spec §10.4): only what a package needs, outside
    // the workspace.
    final sheriff = Directory(p.join(scratch.path, 'sheriff'))..createSync();
    for (final entry in ['pubspec.yaml', 'lib', 'README.md', 'CHANGELOG.md']) {
      _copy(p.join(_repo, 'sheriff', entry), p.join(sheriff.path, entry));
    }
    final skills = p.join(_repo, 'sheriff', 'skills');
    if (Directory(skills).existsSync()) {
      _copy(skills, p.join(sheriff.path, 'skills'));
    }
    _edit(File(p.join(sheriff.path, 'pubspec.yaml')), _dropWorkspace);

    // The copy of examples/cart (spec §9): no test/, properties/ or history.
    cart = Directory(p.join(scratch.path, 'cart'))..createSync();
    for (final entry in ['lib', 'pubspec.yaml', 'analysis_options.yaml']) {
      _copy(p.join(_repo, 'examples', 'cart', entry), p.join(cart.path, entry));
    }
    _edit(File(p.join(cart.path, 'pubspec.yaml')), (pubspec) {
      final edited = _dropWorkspace(
        pubspec,
      ).replaceFirst('path: ../../sheriff', 'path: ${sheriff.path}');
      expect(edited, contains('path: ${sheriff.path}'));
      return edited;
    });
    // The workspace's lock file, so the versions don't float and pub can
    // resolve from the cache CI's `dart pub get` filled.
    File(
      p.join(_repo, 'pubspec.lock'),
    ).copySync(p.join(cart.path, 'pubspec.lock'));
    await _dart(['pub', 'get', '--offline'], cart.path);

    // The agents, as `custom` commands (spec §6.5).
    File(p.join(scratch.path, 'copy_properties.sh')).writeAsStringSync('''
#!/bin/sh
# Writes the prepared property for the brief's target, as an agent would.
set -e
name=\$(basename "\$1" .md)
mkdir -p test/sheriff
cp "${p.join(_repo, 'examples', 'cart', 'properties')}/\${name}_test.dart" \\
  "test/sheriff/\${name}_test.dart"
echo "wrote test/sheriff/\${name}_test.dart"
''');
    File(p.join(scratch.path, 'edit_lib.sh')).writeAsStringSync('''
#!/bin/sh
# An agent that edits lib/, which deputy must undo.
set -e
echo 'const minimumChargeForTests = 0;' >> lib/cart.dart
echo "edited lib/cart.dart"
''');
  });

  test(
    'init writes deputy.yaml and keeps the sheriff path dependency',
    () async {
      final init = await run(['init', '--agent', 'custom']);
      expect(init.exitCode, 0, reason: init.describe());
      expect(init.json['config'], containsPair('status', 'created'));
      expect(init.json['sheriff'], containsPair('status', 'unchanged'));
      _setAgent(cart, p.join(scratch.path, 'copy_properties.sh'));

      // One commit, holding no tests: the agent writes them.
      gitIn(['init', '-q']);
      gitIn([
        'add',
        'lib',
        'pubspec.yaml',
        'pubspec.lock',
        'analysis_options.yaml',
        'deputy.yaml',
      ]);
      gitIn(['commit', '-q', '-m', 'cart']);
    },
  );

  test('scan finds a candidate in each file', () async {
    final scan = await run(['scan', 'lib']);
    expect(scan.exitCode, 0, reason: scan.describe());
    final files = scan.json['files']! as List<Object?>;
    expect(
      [for (final f in files.cast<Map<String, Object?>>()) f['path']],
      [..._targets],
    );
    final patterns = {
      for (final f in files.cast<Map<String, Object?>>())
        f['path']: [
          for (final c
              in (f['candidates']! as List).cast<Map<String, Object?>>())
            c['pattern'],
        ],
    };
    expect(patterns['lib/codec.dart'], contains('round-trip'));
    expect(patterns['lib/counter.dart'], contains('model-based'));
    expect(
      File(p.join(cart.path, '.dart_tool/deputy/scan.json')).existsSync(),
      isTrue,
    );
  });

  test(
    'generate runs the agent per target and reports every planted bug',
    () async {
      final generate = await run([
        'generate',
        ..._targets,
        '--agent',
        'custom',
      ]);
      expect(generate.exitCode, 1, reason: generate.describe());
      final targets = (generate.json['targets']! as List)
          .cast<Map<String, Object?>>();
      expect(targets, hasLength(4));
      for (final target in targets) {
        final name = p.basenameWithoutExtension(target['target']! as String);
        expect(target['run'], containsPair('status', 'succeeded'));
        expect(
          [for (final c in (target['changes']! as List).cast<Map>()) c['path']],
          ['test/sheriff/${name}_test.dart'],
        );
      }
      final verify = generate.json['verify']! as Map<String, Object?>;
      _expectPlantedBugs(verify);
      final lock = verify['lock']! as Map<String, Object?>;
      expect(lock['added'], hasLength(4));
      expect(lock['locked'], hasLength(4));
    },
  );

  test(
    'verify --json reports every planted bug, locks and writes the report',
    () async {
      final verify = await run(['verify']);
      expect(verify.exitCode, 1, reason: verify.describe());
      _expectPlantedBugs(verify.json);
      final lock = verify.json['lock']! as Map<String, Object?>;
      expect(lock['locked'], hasLength(4));
      expect(lock['added'], isEmpty);
      expect(lock['cleared'], isEmpty);
      expect(lock['changed'], isEmpty);

      final deputyLock = _readLock(cart);
      expect(deputyLock['properties'], hasLength(4));

      final report = readReport(cart);
      expect(report['status'], 'failed');
      expect(report['error'], isNull);
      expect(report['guard'], isEmpty);
      final bugs = (report['bugs']! as List).cast<Map<String, Object?>>();
      expect({for (final b in bugs) b['name']}, _expected.keys.toSet());
      for (final bug in bugs) {
        _expectFailure(bug['name']! as String, bug['failure']);
        expect(bug['lockId'], isIn((deputyLock['properties']! as Map).keys));
      }

      final markdown = readFile(cart, '.dart_tool/deputy/report.md')!;
      for (final line in [
        'xs = [-1]',
        'discount = 1',
        'subtotal = $_smallestInt',
        'cart = Cart([Item(0, 1)])',
        'promo = Promo.none',
        '12. reset()',
        "invariant 'count matches model' failed after step 12",
      ]) {
        expect(markdown, contains(line));
      }
      for (final bug in bugs) {
        final failure = bug['failure']! as Map<String, Object?>;
        expect(markdown, contains(failure['reproduce']! as String));
      }
    },
  );

  test(
    'weakening a locked property is property.changed_after_failure',
    () async {
      final file = File(p.join(cart.path, 'test/sheriff/codec_test.dart'));
      final original = file.readAsStringSync();
      const strong = 'expect(decode(encode(xs)), xs);';
      expect(original, contains(strong));
      file.writeAsStringSync(
        original.replaceFirst(
          strong,
          'expect(decode(encode(xs)), hasLength(xs.length));',
        ),
      );
      final verify = await run(['verify']);
      expect(verify.exitCode, 3, reason: verify.describe());
      expect(verify.error['code'], 'property.changed_after_failure');
      expect(_readLock(cart)['properties'], hasLength(4));

      file.writeAsStringSync(original);
    },
  );

  test('fixing one planted bug clears its entry, and the rest stay', () async {
    final codec = File(p.join(cart.path, 'lib/codec.dart'));
    const bug = 'values.add(n >>> 1);';
    expect(codec.readAsStringSync(), contains(bug));
    _edit(
      codec,
      (s) => s.replaceFirst(bug, 'values.add((n >>> 1) ^ -(n & 1));'),
    );

    final verify = await run(['verify']);
    expect(verify.exitCode, 1, reason: verify.describe());
    final tests = _testsByName(verify.json);
    expect(tests[_codecName]!['status'], 'passed');
    for (final name in [_counterName, _discountName, _cartName]) {
      expect(tests[name]!['status'], 'failed', reason: name);
      _expectFailure(
        name,
        (tests[name]!['property']! as Map<String, Object?>)['failure'],
      );
    }
    final lock = verify.json['lock']! as Map<String, Object?>;
    expect(
      [for (final c in (lock['cleared']! as List).cast<Map>()) c['name']],
      [_codecName],
    );
    expect(lock['locked'], hasLength(3));
    expect([
      for (final e in (lock['locked']! as List).cast<Map>()) e['name'],
    ], isNot(contains(_codecName)));
    expect(_readLock(cart)['properties'], hasLength(3));
    expect(readReport(cart)['bugs'], hasLength(3));

    // The user commits the fix, so the next agent run starts from a clean
    // work tree.
    gitIn(['commit', '-q', '-m', 'Fix decode', '--', 'lib/codec.dart']);
  });

  test('an agent that edits lib/ is undone, with exit 3', () async {
    _setAgent(cart, p.join(scratch.path, 'edit_lib.sh'));
    gitIn(['commit', '-q', '-m', 'Another agent', '--', 'deputy.yaml']);
    final lockBefore = readFile(cart, 'deputy.lock');
    final cartBefore = readFile(cart, 'lib/cart.dart');

    final generate = await run([
      'generate',
      'lib/cart.dart',
      '--agent',
      'custom',
    ]);
    expect(generate.exitCode, 3, reason: generate.describe());
    expect(generate.error['code'], 'guard.outside_test');
    expect(readFile(cart, 'lib/cart.dart'), cartBefore);
    expect(readFile(cart, 'deputy.lock'), lockBefore);
    expect(gitIn(['status', '--porcelain', '--', 'lib']), isEmpty);
  });
}

/// One run of the compiled deputy.
class _DeputyRun {
  _DeputyRun(this.args, this.exitCode, this.stdout, this.stderr);

  final List<String> args;
  final int exitCode;
  final String stdout;
  final String stderr;

  Map<String, Object?> get json {
    final lines = stdout.trimRight().split('\n');
    expect(lines, hasLength(1), reason: 'stdout must be one JSON document');
    return jsonDecode(lines.single) as Map<String, Object?>;
  }

  Map<String, Object?> get error {
    expect(json['schema'], 'deputy.error/1', reason: describe());
    return json['error']! as Map<String, Object?>;
  }

  String describe() =>
      'deputy ${args.join(' ')} exited with $exitCode\n'
      'stdout: $stdout\nstderr: $stderr';
}

/// The tests of a `deputy.verify/1` document (or `verify` in
/// `deputy.generate/1`), by name.
Map<String, Map<String, Object?>> _testsByName(Map<String, Object?> verify) => {
  for (final t in (verify['tests']! as List).cast<Map<String, Object?>>())
    t['name']! as String: t,
};

/// Checks that [verify] failed with exactly the planted bugs, each with its
/// expected counterexample and a reproduce string, and no load or analysis
/// error.
void _expectPlantedBugs(Map<String, Object?> verify) {
  expect(verify['status'], 'failed');
  expect(verify['loadErrors'], isEmpty);
  expect(verify['diagnostics'], isEmpty);
  final tests = _testsByName(verify);
  expect(tests.keys.toSet(), _expected.keys.toSet());
  for (final MapEntry(key: name, value: test) in tests.entries) {
    expect(test['status'], 'failed', reason: name);
    final property = test['property']! as Map<String, Object?>;
    expect(property['seed'], '00000396', reason: name);
    _expectFailure(name, property['failure']);
  }
  // The tests compiled, so no compile-fix round ran an agent.
  expect(verify['agentRounds'], isEmpty);
}

/// Checks a property's failure against the planted bug's expected
/// counterexample.
void _expectFailure(String name, Object? failure) {
  expect(failure, isA<Map<String, Object?>>(), reason: name);
  final f = failure! as Map<String, Object?>;
  final expected = _expected[name]!;
  expect(f['counterexample'], expected['counterexample'], reason: name);
  expect(f['steps'], expected['steps'], reason: name);
  expect(f['stepFailure'], expected['stepFailure'], reason: name);
  expect(f['reproduce'], startsWith('sheriff1:'), reason: name);
}

Map<String, Object?> _readLock(Directory cart) {
  final lock =
      jsonDecode(readFile(cart, 'deputy.lock')!) as Map<String, Object?>;
  expect(lock['schema'], 'deputy.lock/1');
  return lock;
}

/// Sets `command` in the copy's deputy.yaml to run [script].
void _setAgent(Directory cart, String script) {
  _edit(File(p.join(cart.path, 'deputy.yaml')), (yaml) {
    final edited = yaml.replaceFirst(
      RegExp(r'^command: .*$', multiLine: true),
      'command: sh $script {brief}',
    );
    expect(edited, contains(script));
    return edited;
  });
}

/// The environment for deputy and the tools it runs: this one, without
/// sheriff's variables, so the seed each prepared property pins holds
/// (spec §9).
Map<String, String> _environment() => {
  for (final MapEntry(:key, :value) in Platform.environment.entries)
    if (!key.startsWith('SHERIFF_')) key: value,
};

Future<void> _dart(List<String> args, String directory) async {
  final result = await Process.run(
    Platform.resolvedExecutable,
    args,
    workingDirectory: directory,
    environment: _environment(),
    includeParentEnvironment: false,
  );
  if (result.exitCode != 0) {
    fail(
      'dart ${args.join(' ')} failed (${result.exitCode}):\n'
      '${result.stdout}\n${result.stderr}',
    );
  }
}

String _dropWorkspace(String pubspec) {
  final edited = pubspec.replaceFirst(
    RegExp(r'^resolution: workspace\n', multiLine: true),
    '',
  );
  expect(edited, isNot(contains('resolution:')));
  return edited;
}

void _edit(File file, String Function(String) change) =>
    file.writeAsStringSync(change(file.readAsStringSync()));

/// Copies the file or directory at [from] to [to].
void _copy(String from, String to) {
  if (FileSystemEntity.isDirectorySync(from)) {
    Directory(to).createSync(recursive: true);
    for (final entity in Directory(from).listSync()) {
      _copy(entity.path, p.join(to, p.basename(entity.path)));
    }
  } else {
    File(from).copySync(to);
  }
}
