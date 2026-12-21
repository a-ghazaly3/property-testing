import 'dart:convert';
import 'dart:io';

import 'package:deputy/src/host.dart';
import 'package:deputy/src/verify/lock.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  group('findProperty', () {
    final codec = _fixture('codec');

    test('finds a property by its groups and description', () {
      final found = findProperty(
        codec,
        name: 'encode and decode decode undoes encode',
      )!;
      expect(found.source, startsWith("import 'package:cart/codec.dart';"));
      expect(found.source, contains('\n\nforAll1(\n'));
      expect(found.source, endsWith(')'));
      expect(found.wholeFile, isFalse);
      expect(found.fingerprint, hasLength(64));
    });

    test('finds a property by its line when its name isn\'t a plain '
        'string', () {
      final interpolated = codec.replaceFirst(
        "'decode undoes encode'",
        "'decode undoes \${'encode'}'",
      );
      const name = 'encode and decode decode undoes encode';
      expect(findProperty(interpolated, name: name), isNull);
      final found = findProperty(interpolated, name: name, line: 10)!;
      expect(found.source, contains('forAll1('));
      // A plain name that differs is another property, whatever the line.
      expect(findProperty(codec, name: 'something else', line: 10), isNull);
    });

    test('ignores formatting and comments', () {
      final before = findProperty(
        codec,
        name: 'encode and decode decode undoes encode',
      )!;
      final reformatted = codec
          .replaceFirst(
            '      (xs) {\n',
            '      // a comment\n      (xs)    {\n\n',
          )
          .replaceFirst("labels: ['xs'],", "labels: [\n'xs'],");
      final after = findProperty(
        reformatted,
        name: 'encode and decode decode undoes encode',
      )!;
      expect(after.source, isNot(before.source));
      expect(after.fingerprint, before.fingerprint);
    });

    test('changes when the property changes', () {
      final before = findProperty(
        codec,
        name: 'encode and decode decode undoes encode',
      )!;
      final after = findProperty(
        codec.replaceFirst('lists(integers())', 'lists(integers(min: 0))'),
        name: 'encode and decode decode undoes encode',
      )!;
      expect(after.fingerprint, isNot(before.fingerprint));
    });

    test('covers the locals declared before it in main and group '
        'bodies', () {
      const file = """
import 'package:sheriff/sheriff.dart';

void main() {
  final values = integers(min: -10, max: 10);
  final unused = integers();
  group('abs', () {
    int twice(int x) => x * 2;
    forAll1('is never negative', values, (x) {
      expect(twice(x).abs(), greaterThanOrEqualTo(0));
    });
  });
}
""";
      const name = 'abs is never negative';
      final before = findProperty(file, name: name)!;
      expect(before.source, contains('final values = integers('));
      expect(before.source, contains('int twice(int x)'));
      expect(before.source, isNot(contains('unused')));
      for (final changed in [
        file.replaceFirst('min: -10', 'min: 0'),
        file.replaceFirst('x * 2', 'x * 0'),
      ]) {
        expect(
          findProperty(changed, name: name)!.fingerprint,
          isNot(before.fingerprint),
        );
      }
      expect(
        findProperty(
          file.replaceFirst('final unused = integers();', ''),
          name: name,
        )!.fingerprint,
        before.fingerprint,
      );
    });

    test('doesn\'t count argument labels, names after a dot, or the '
        'property\'s own parameters as uses', () {
      const name = 'encode and decode decode undoes encode';
      final before = findProperty(codec, name: name)!;
      for (final unrelated in [
        'const settings = Settings(runs: 5);',
        'List<int> xs() => [];',
        'int get labels => 0;',
        'const length = 3;',
      ]) {
        final added = '$codec\n$unrelated\n';
        final after = findProperty(added, name: name)!;
        expect(after.fingerprint, before.fingerprint, reason: unrelated);
        expect(after.source, isNot(contains(unrelated)));
      }
    });

    test('covers the declarations a stateful property uses', () {
      final counter = _fixture('counter');
      const name = 'Counter add and reset match a plain running sum';
      final before = findProperty(counter, name: name)!;
      expect(before.source, contains('class CounterBehaviour'));
      // Weakening an invariant in the behaviour changes the fingerprint,
      // though the stateful(...) call stays the same.
      final weakened = counter.replaceFirst(
        '(model, sut) => expect(sut.value, model.value)',
        '(model, sut) {}',
      );
      expect(weakened, isNot(counter));
      expect(
        findProperty(weakened, name: name)!.fingerprint,
        isNot(before.fingerprint),
      );
    });
  });

  group('verify', () {
    test('locks each failed property, with its seed and reproduce '
        'string', () async {
      final dir = _cart();
      final run = await _verify(dir, [('failing', 1)]);

      expect(run.exitCode, 1, reason: run.stderr);
      final lock = _lock(dir);
      expect(lock['schema'], 'deputy.lock/1');
      final entries = (lock['properties']! as Map).values
          .cast<Map<String, Object?>>();
      expect(entries.map((e) => e['file']), unorderedEquals(_files));
      final codec = entries.singleWhere(
        (e) => e['file'] == 'properties/codec_test.dart',
      );
      expect(codec['name'], 'encode and decode decode undoes encode');
      expect(codec['seed'], '00000396');
      expect(codec['reproduce'], 'sheriff1:AgABAQ');
      expect(codec['scope'], 'property');
      expect(codec['source'], contains('forAll1('));
      final json = run.json['lock']! as Map<String, Object?>;
      expect(json['added'], hasLength(4));
      expect(json['locked'], hasLength(4));
      expect(run.stderr, contains('locked 4 failed properties'));
    });

    test('a changed locked property exits 3, and the hint names '
        '`deputy approve`', () async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      final id = _idOf(dir, 'properties/codec_test.dart');
      final lockBefore = readFile(dir, 'deputy.lock');
      writeFiles(dir, {
        'properties/codec_test.dart': _fixture(
          'codec',
        ).replaceFirst('lists(integers())', 'lists(integers(min: 0))'),
      });

      final run = await _verify(dir, [('failing', 1)]);
      expect(run.exitCode, 3, reason: run.stderr);
      expect(run.error['code'], 'property.changed_after_failure');
      expect(run.error['message'], contains('(id $id) changed'));
      expect(run.error['hint'], contains('`deputy approve $id`'));
      final hint = run.error['hint']! as String;
      expect(hint, contains('put the property back as deputy.lock stores it'));
      expect(hint, contains('`source`'));
      expect(hint, contains('properties/codec_test.dart'));
      expect(hint, isNot(contains('git checkout')));
      expect(readFile(dir, 'deputy.lock'), lockBefore);
    });

    test('a changed local the locked property uses exits 3', () async {
      final dir = _cart();
      const original = """
import 'package:cart/codec.dart';
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  final values = lists(integers(min: -10, max: 10));
  group('encode and decode', () {
    forAll1('decode undoes encode', values, (xs) {
      expect(decode(encode(xs)), xs);
    }, labels: ['xs']);
  });
}
""";
      writeFiles(dir, {'properties/codec_test.dart': original});
      await _verify(dir, [('failing', 1)]);
      writeFiles(dir, {
        'properties/codec_test.dart': original.replaceFirst(
          'min: -10',
          'min: 0',
        ),
      });
      final run = await _verify(dir, [('failing', 1)]);
      expect(run.exitCode, 3, reason: run.stderr);
      expect(run.error['code'], 'property.changed_after_failure');
    });

    test('a swapped import, or a library @Skip, in a locked file exits '
        '3', () async {
      for (final change in [
        (String s) => s.replaceFirst(
          "import 'package:cart/codec.dart';",
          "import 'fake_codec.dart';",
        ),
        (String s) => "@Skip('later')\nlibrary;\n\n$s",
      ]) {
        final dir = _cart();
        await _verify(dir, [('failing', 1)]);
        writeFiles(dir, {
          'properties/codec_test.dart': change(_fixture('codec')),
        });
        final run = await _verify(dir, [('failing', 1)]);
        expect(run.exitCode, 3, reason: run.stderr);
        expect(run.error['code'], 'property.changed_after_failure');
      }
    });

    test('a reformatted locked property is not a change', () async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      writeFiles(dir, {
        'properties/codec_test.dart': _fixture(
          'codec',
        ).replaceFirst('(xs) {', '// still the same\n(xs)   {'),
      });
      final run = await _verify(dir, [('failing', 1)]);
      expect(run.exitCode, 1, reason: run.stderr);
      expect((run.json['lock']! as Map)['added'], isEmpty);
    });

    test('a removed or renamed locked property exits 3', () async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      writeFiles(dir, {
        'properties/codec_test.dart': _fixture(
          'codec',
        ).replaceFirst("'decode undoes encode'", "'decode mostly undoes'"),
      });
      final run = await _verify(dir, [('failing', 1)]);
      expect(run.exitCode, 3);
      expect(run.error['message'], contains('was removed or renamed'));
    });

    test('a fixed bug clears its entry, once it also passes with the '
        'locked seed', () async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      final id = _idOf(dir, 'properties/codec_test.dart');
      final tools = FakeTools(
        dir,
        testOutputs: [
          propertyStream(dir, _codecPasses),
          propertyStream(dir, [_codec]),
        ],
      );
      final run = await deputy(
        ['verify', 'properties/codec_test.dart', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(run.exitCode, 0, reason: run.stderr);
      final replay = tools.runner.calls.last;
      expect(replay.arguments, [
        'test',
        '--reporter',
        'json',
        '--name',
        r'^encode and decode decode undoes encode$',
        'properties/codec_test.dart',
      ]);
      expect(replay.environment, {
        'SHERIFF_REPORT': 'json',
        'SHERIFF_SEED': '00000396',
        'SHERIFF_RUNS': '100',
      });
      final lock = run.json['lock']! as Map<String, Object?>;
      expect(lock['cleared'], [
        {
          'id': id,
          'file': 'properties/codec_test.dart',
          'name': 'encode and decode decode undoes encode',
        },
      ]);
      expect(lock['locked'], hasLength(3));
      expect(_lock(dir)['properties'], isNot(contains(id)));
    });

    test('an inherited SHERIFF_RUNS doesn\'t change the replay: it runs '
        'enough cases to reach the failing one', () async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      final id = _idOf(dir, 'properties/codec_test.dart');
      final lock = _lock(dir);
      final entry =
          (lock['properties']! as Map<String, Object?>)[id]!
              as Map<String, Object?>;
      expect(entry['casesBeforeFailure'], 1);
      entry['casesBeforeFailure'] = 250;
      writeFiles(dir, {'deputy.lock': jsonEncode(lock)});

      final tools = FakeTools(
        dir,
        testOutputs: [
          propertyStream(dir, [_codec]),
          propertyStream(dir, [_codec]),
        ],
      );
      final run = await deputy(
        ['verify', 'properties/codec_test.dart', '--json'],
        directory: dir.path,
        processes: tools.runner,
        environment: {'SHERIFF_RUNS': '1'},
      );
      expect(run.exitCode, 0, reason: run.stderr);
      expect(
        tools.runner.calls.last.environment,
        containsPair('SHERIFF_RUNS', '250'),
      );
    });

    test('a locked property that passes by luck, and fails with the locked '
        'seed, stays locked and fails the run', () async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      final id = _idOf(dir, 'properties/codec_test.dart');
      final tools = FakeTools(
        dir,
        testOutputs: [
          propertyStream(dir, _codecPasses),
          propertyStream(dir, [_codec.failing()], exitCode: 1),
        ],
      );
      final run = await deputy(
        ['verify', 'properties/codec_test.dart', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );

      expect(run.exitCode, 1, reason: run.stderr);
      expect(run.json['status'], 'failed');
      expect(run.stderr, contains('failed again with seed 00000396'));
      expect((run.json['lock']! as Map)['cleared'], isEmpty);
      expect(_lock(dir)['properties'], contains(id));
    });

    test('the last fixed bug deletes deputy.lock', () async {
      final dir = _cart();
      writeFiles(dir, {'properties/codec_test.dart': _fixture('codec')});
      await _verify(
        dir,
        [('failing', 1)],
        args: ['properties/codec_test.dart'],
      );
      // Only the codec ran, but the stream locks all four; keep the codec.
      final lock = _lock(dir);
      final properties = lock['properties']! as Map<String, Object?>;
      properties.removeWhere(
        (_, e) => (e! as Map)['file'] != 'properties/codec_test.dart',
      );
      writeFiles(dir, {'deputy.lock': jsonEncode(lock)});

      await deputy(
        ['verify', 'properties/codec_test.dart', '--json'],
        directory: dir.path,
        processes: FakeTools(
          dir,
          testOutputs: [
            propertyStream(dir, _codecPasses),
            propertyStream(dir, [_codec]),
          ],
        ).runner,
      );
      expect(readFile(dir, 'deputy.lock'), isNull);
    });

    test('a compile-fix round may not change a locked test file, and its '
        'brief says so', () async {
      final codec = _fixture('codec');
      const name = 'encode and decode decode undoes encode';
      final source = findProperty(codec, name: name)!;
      const file = 'test/sheriff/codec_test.dart';
      final lock = PropertyLock({
        LockEntry.idFor(file, name): LockEntry(
          id: LockEntry.idFor(file, name),
          file: file,
          name: name,
          fingerprint: source.fingerprint,
          source: source.source,
          seed: '00000396',
        ),
      });
      final dir = gitPackage({
        file: codec,
        'test/sheriff/other_test.dart': 'void main() {}\n',
        '.gitignore': '.dart_tool/\n',
      }, deputyYaml: 'agent: custom\ncommand: fake-agent {brief} {project}\n');
      lock.write(dir.path);
      git(dir, ['add', '-A']);
      git(dir, ['commit', '-q', '-m', 'lock']);

      final run = await deputy(
        ['verify', 'test/sheriff', '--agent', 'custom', '--json'],
        directory: dir.path,
        processes: FakeTools(
          dir,
          analyses: [
            (
              'ERROR|COMPILE_TIME_ERROR|UNDEFINED_IDENTIFIER|{root}/'
                  'test/sheriff/other_test.dart|1|1|1|Undefined name.',
              3,
            ),
          ],
          agent: (call) async {
            writeFiles(Directory(call.arguments.last), {
              file: '// weakened\nvoid main() {}\n',
            });
            return const ProcessOutput(0, stdout: 'Fixed.\n');
          },
        ).runner,
      );
      expect(run.exitCode, 3, reason: run.stderr);
      expect(run.error['code'], 'guard.protected_file');
      expect(readFile(dir, file), codec);
      expect(
        readFile(dir, '.dart_tool/deputy/briefs/verify-round-1.md'),
        contains('`$file`'),
      );
    });

    test('a skipped locked property, or one that didn\'t run, exits '
        '1', () async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      final codec = propertyStream(dir, [_codec]);
      final skipped = ProcessOutput(
        0,
        stdout: codec.stdout.replaceFirst(
          '"result":"success","hidden":false',
          '"result":"success","skipped":true,"hidden":false',
        ),
      );
      expect(skipped.stdout, contains('"skipped":true'));
      for (final output in [
        skipped,
        // The file ran, but declared no such test.
        propertyStream(dir, [
          const StreamProperty(
            'properties/codec_test.dart',
            'encode and decode',
            'something else',
            10,
          ),
        ]),
      ]) {
        final run = await deputy(
          ['verify', 'properties/codec_test.dart', '--json'],
          directory: dir.path,
          processes: FakeTools(dir, testOutputs: [output]).runner,
        );
        expect(run.exitCode, 1, reason: run.stderr);
        expect(run.json['status'], 'failed');
        expect(run.stderr, contains('so it counts as failed'));
        final tests = (run.json['tests']! as List).cast<Map>();
        final locked = tests.singleWhere((t) => t['name'] == _codec.name);
        expect(locked['status'], 'failed');
        expect(locked['error'], contains('is locked in deputy.lock'));
      }
    });

    test('an entry with no seed stays, with no replay', () async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      final id = _idOf(dir, 'properties/codec_test.dart');
      final lock = _lock(dir);
      ((lock['properties']! as Map)[id]! as Map).remove('seed');
      writeFiles(dir, {'deputy.lock': jsonEncode(lock)});
      final tools = FakeTools(
        dir,
        testOutputs: [propertyStream(dir, _codecPasses)],
      );
      final run = await deputy(
        ['verify', 'properties/codec_test.dart', '--json'],
        directory: dir.path,
        processes: tools.runner,
      );
      expect(run.exitCode, 0, reason: run.stderr);
      expect(run.stderr, contains('no seed to replay, so it stays locked'));
      expect(
        tools.runner.calls.where((c) => c.arguments.first == 'test'),
        hasLength(1),
      );
      expect(_lock(dir)['properties'], contains(id));
    });

    test('when the replay fails, the new entries and the report are still '
        'written', () async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      final cartId = _idOf(dir, 'properties/cart_test.dart');
      final lock = _lock(dir);
      (lock['properties']! as Map).remove(cartId);
      writeFiles(dir, {'deputy.lock': jsonEncode(lock)});

      const cart = StreamProperty(
        'properties/cart_test.dart',
        'applyPromo',
        'a promotion never raises the total above the subtotal',
        21,
        failed: true,
      );
      final run = await deputy(
        [
          'verify',
          'properties/cart_test.dart',
          'properties/codec_test.dart',
          '--json',
        ],
        directory: dir.path,
        // No output left for the replay: the runner fails.
        processes: FakeTools(
          dir,
          testOutputs: [
            propertyStream(dir, [cart, _codec], exitCode: 1),
          ],
        ).runner,
      );
      expect(run.exitCode, 4, reason: run.stderr);
      expect(_lock(dir)['properties'], contains(cartId));
      final report = readReport(dir);
      expect(report['status'], 'error');
      expect(report['bugs'], hasLength(1));
    });

    test('two tests with the failed property\'s full name in one file are '
        'lock.duplicate_name', () async {
      final dir = _cart();
      final run = await deputy(
        ['verify', 'properties/codec_test.dart', '--json'],
        directory: dir.path,
        processes: FakeTools(
          dir,
          testOutputs: [
            propertyStream(dir, [_codec.failing(), _codec], exitCode: 1),
          ],
        ).runner,
      );
      expect(run.exitCode, 64, reason: run.stderr);
      expect(run.error['code'], 'lock.duplicate_name');
      expect(run.error['hint'], contains('its own description'));
      expect(readFile(dir, '.dart_tool/deputy/report.json'), isNotNull);
    });

    test('a hand-edited deputy.lock is lock.invalid', () async {
      final dir = _cart();
      writeFiles(dir, {'deputy.lock': 'locked: []\n'});
      final run = await _verify(dir, [('failing', 1)]);
      expect(run.exitCode, 3);
      expect(run.error['code'], 'lock.invalid');
      expect(run.error['hint'], contains('git checkout -- deputy.lock'));
    });
  });

  group('approve', () {
    Future<(Directory, String)> changed() async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      writeFiles(dir, {
        'properties/codec_test.dart': _fixture(
          'codec',
        ).replaceFirst('lists(integers())', 'lists(integers(min: -5))'),
      });
      return (dir, _idOf(dir, 'properties/codec_test.dart'));
    }

    test('refuses without a terminal, and changes nothing', () async {
      final (dir, id) = await changed();
      final before = readFile(dir, 'deputy.lock');
      final run = await deputy(
        ['approve', id],
        directory: dir.path,
        answers: ['y'],
      );
      expect(run.exitCode, 64);
      expect(run.stderr, startsWith('error[needs.terminal]'));
      expect(run.stdout, isEmpty);
      expect(readFile(dir, 'deputy.lock'), before);
    });

    test('shows the diff and, on yes, locks the property as it is '
        'now', () async {
      final (dir, id) = await changed();
      final run = await deputy(
        ['approve', id],
        directory: dir.path,
        terminal: true,
        stdinTerminal: true,
        environment: {'NO_COLOR': ''},
        answers: ['y'],
      );
      expect(run.exitCode, 0, reason: run.stderr);
      expect(run.stdout, contains('-      lists(integers()),'));
      expect(run.stdout, contains('+      lists(integers(min: -5)),'));
      expect(
        run.stdout,
        contains('Approve this change to the property? [y/N]'),
      );
      expect(run.stdout, contains('Approved.'));
      final entry =
          (_lock(dir)['properties']! as Map<String, Object?>)[id]!
              as Map<String, Object?>;
      expect(entry['source'], contains('integers(min: -5)'));
      expect(entry['seed'], '00000396');
      expect(entry['reproduce'], 'sheriff1:AgABAQ');
      // verify accepts the approved change, and the property stays locked.
      final verify = await _verify(dir, [('failing', 1)]);
      expect(verify.exitCode, 1, reason: verify.stderr);
      expect(_lock(dir)['properties'], contains(id));
    });

    test('on no, or no answer, changes nothing', () async {
      final (dir, id) = await changed();
      final before = readFile(dir, 'deputy.lock');
      for (final answers in [
        ['n'],
        <String>[],
        [''],
      ]) {
        final run = await deputy(
          ['approve', id],
          directory: dir.path,
          terminal: true,
          stdinTerminal: true,
          answers: answers,
        );
        expect(run.exitCode, 0);
        expect(run.stdout, contains('Not approved.'));
        expect(readFile(dir, 'deputy.lock'), before);
      }
    });

    test('a removed property loses its entry on yes', () async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      final id = _idOf(dir, 'properties/codec_test.dart');
      File(p.join(dir.path, 'properties', 'codec_test.dart')).deleteSync();
      final run = await deputy(
        ['approve', id],
        directory: dir.path,
        terminal: true,
        stdinTerminal: true,
        answers: ['yes'],
      );
      expect(run.exitCode, 0, reason: run.stderr);
      expect(run.stdout, contains('It is gone'));
      expect(_lock(dir)['properties'], isNot(contains(id)));
    });

    test('an unchanged property has nothing to approve', () async {
      final dir = _cart();
      await _verify(dir, [('failing', 1)]);
      final id = _idOf(dir, 'properties/codec_test.dart');
      final run = await deputy(
        ['approve', id],
        directory: dir.path,
        terminal: true,
        stdinTerminal: true,
      );
      expect(run.exitCode, 0);
      expect(run.stdout, contains('nothing to approve'));
    });

    test('an unknown id is lock.unknown_id, and the hint lists the '
        'ids', () async {
      final (dir, id) = await changed();
      final run = await deputy(
        ['approve', 'ffffffff'],
        directory: dir.path,
        terminal: true,
        stdinTerminal: true,
      );
      expect(run.exitCode, 64);
      expect(run.stderr, contains('error[lock.unknown_id]'));
      expect(run.stderr, contains(id));
    });
  });
}

const _files = [
  'properties/cart_test.dart',
  'properties/codec_test.dart',
  'properties/counter_test.dart',
  'properties/discount_test.dart',
];

/// The prepared property [name] from examples/cart, as recorded.
String _fixture(String name) => File(
  p.join('test', 'fixtures', 'verify', 'properties', '${name}_test.dart.txt'),
).readAsStringSync();

/// A package with examples/cart's four prepared properties.
Directory _cart() {
  final dir = package(dartPubspec);
  writeFiles(dir, {
    for (final name in ['cart', 'codec', 'counter', 'discount'])
      'properties/${name}_test.dart': _fixture(name),
  });
  return dir;
}

Future<Run> _verify(
  Directory dir,
  List<(String, int)> tests, {
  List<String> args = const ['properties'],
}) => deputy(
  ['verify', ...args, '--json'],
  directory: dir.path,
  processes: FakeTools(dir, tests: tests).runner,
);

Map<String, Object?> _lock(Directory dir) =>
    jsonDecode(readFile(dir, 'deputy.lock')!) as Map<String, Object?>;

String _idOf(Directory dir, String file) =>
    (_lock(dir)['properties']! as Map<String, Object?>).entries
        .singleWhere((e) => (e.value! as Map)['file'] == file)
        .key;

const _codec = StreamProperty(
  'properties/codec_test.dart',
  'encode and decode',
  'decode undoes encode',
  10,
);

/// The codec property passing with a seed other than the locked one.
const _codecPasses = [_codec];
