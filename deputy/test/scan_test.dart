import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

/// The scan of every fixture, run once: each `deputy scan` resolves its
/// files from scratch, which takes a second or two.
late Map<String, Object?> _all;

/// The entry for one fixture in [_all].
Map<String, Object?> _file(String name) => (_all['files']! as List)
    .cast<Map<String, Object?>>()
    .singleWhere((f) => f['path'] == 'lib/$name');

/// The candidates for [name], one line each:
/// `pattern declarations: reach`, plus ` +provable` when an exhaustive-ready
/// candidate is also provable.
List<String> _candidates(String name) => [
  for (final c
      in (_file(name)['candidates']! as List).cast<Map<String, Object?>>())
    '${c['pattern']} ${(c['declarations']! as List).join(' ')}: '
        '${c['reach']}'
        '${c['provable'] == true && c['reach'] != 'provable' ? ' +provable' : ''}',
];

/// The candidate for [declaration] in [name], with [pattern].
Map<String, Object?> _candidate(
  String name,
  String pattern,
  String declaration,
) => (_file(name)['candidates']! as List)
    .cast<Map<String, Object?>>()
    .singleWhere(
      (c) =>
          c['pattern'] == pattern &&
          (c['declarations']! as List).first == declaration,
    );

/// The declarations in [name], by name.
Map<String, Map<String, Object?>> _declarations(String name) => {
  for (final d
      in (_file(name)['declarations']! as List).cast<Map<String, Object?>>())
    d['name']! as String: d,
};

/// The first piece of evidence against each impure declaration in [name].
Map<String, String> _firstImpurity(String name) => {
  for (final MapEntry(:key, :value) in _declarations(name).entries)
    if (value['purity'] == 'unlikely')
      key: (value['impurities']! as List).first as String,
};

void main() {
  setUpAll(() async {
    final dir = fixturePackage();
    final run = await deputy(['scan', 'lib', '--json'], directory: dir.path);
    expect(run.exitCode, 0, reason: run.stdout + run.stderr);
    expect(run.stderr, isEmpty);
    _all = run.json;
  });

  test('scans every fixture, sorted by path', () {
    final paths = [
      for (final f in (_all['files']! as List).cast<Map<String, Object?>>())
        f['path'],
    ];
    final expected =
        scanFixtures.listSync().map((f) => 'lib/${p.basename(f.path)}').toList()
          ..sort();
    expect(paths, expected);
    for (final f in (_all['files']! as List).cast<Map<String, Object?>>()) {
      expect(f['analysisErrors'], 0, reason: '${f['path']}');
    }
  });

  group('patterns', () {
    test('round-trip: name pairs, forward first, with prefixes', () {
      expect(_candidates('round_trip.dart'), [
        'round-trip encode decode: exhaustive-ready +provable',
        'round-trip formatPercent parsePercent: exhaustive-ready +provable',
        'round-trip compressRuns decompressRuns: exhaustive-ready +provable',
        // toJson returns Map<String, Object?>, and Object? isn't provable.
        'round-trip Point.toJson Point.fromJson: exhaustive-ready',
        // encodeAll has no decodeAll.
        'invariant encodeAll: exhaustive-ready +provable',
      ]);
      // The factory constructor is listed because the pair uses it.
      expect(_declarations('round_trip.dart')['Point.fromJson'], {
        'name': 'Point.fromJson',
        'kind': 'constructor',
        'line': 30,
        'signature': 'Point.fromJson(Map<String, Object?> json)',
        'purity': 'likely',
        'impurities': <String>[],
      });
    });

    test('idempotence: the name, and a shape that applies twice', () {
      expect(_candidates('idempotence.dart'), [
        'idempotence normalizeEmail: exhaustive-ready +provable',
        'idempotence dedupe: exhaustive-ready +provable',
        // The comparator is a function type: tested only.
        'idempotence sortedCopy: tested-only',
        // int sortKey(String): the shape doesn't apply twice.
        'invariant sortKey: exhaustive-ready +provable',
        'idempotence Tag.canonical: exhaustive-ready +provable',
        // A void method on mutable state: twice leaves the state of once.
        'idempotence Playlist.sortSongs: tested-only',
      ]);
    });

    test('ordering: Comparable, compareTo, and comparator functions', () {
      expect(_candidates('ordering.dart'), [
        'ordering Version: exhaustive-ready +provable',
        'ordering Priority: exhaustive-ready +provable',
        'ordering compareByLength: exhaustive-ready +provable',
      ]);
      expect(
        _candidate('ordering.dart', 'ordering', 'Version')['why'],
        startsWith('Implements `Comparable`'),
      );
      expect(
        _candidate('ordering.dart', 'ordering', 'Priority')['why'],
        startsWith('Declares `compareTo`'),
      );
    });

    test('equality: == with and without hashCode', () {
      expect(_candidates('equality.dart'), [
        'equality Money: exhaustive-ready +provable',
        'equality Label: exhaustive-ready +provable',
      ]);
      expect(
        _candidate('equality.dart', 'equality', 'Label')['why'],
        startsWith('Overrides == but not hashCode'),
      );
    });

    test('commutativity: (T, T) → T with a commutative name', () {
      expect(_candidates('commutativity.dart'), [
        'commutativity maxOf: exhaustive-ready +provable',
        'commutativity union: exhaustive-ready +provable',
        // (String, int) → String isn't (T, T) → T.
        'invariant combine: exhaustive-ready +provable',
        'commutativity Score.add: exhaustive-ready +provable',
      ]);
    });

    test('model-based: mutable fields and two methods that change them', () {
      expect(_candidates('model_based.dart'), [
        // reset changes _count through a private helper.
        'model-based Counter: exhaustive-ready',
        'invariant Counter.value: tested-only',
        // A final list changed in place is mutable state too.
        'model-based Stack: exhaustive-ready',
        'invariant Stack.isEmpty: tested-only',
        // Its actions take doubles.
        'model-based Account: tested-only',
        // Toggle has one changing method: no candidate.
      ]);
      expect(
        _candidate('model_based.dart', 'model-based', 'Counter')['why'],
        'Mutable field `_count`, changed by `add` and `reset`: test it with a '
        'Behaviour against a model. Action arguments `int` can be enumerated '
        'within bounds.',
      );
      expect(
        _candidate('model_based.dart', 'model-based', 'Account')['why'],
        endsWith('Not enumerable: `double` in `amount` of `deposit`.'),
      );
    });

    test('invariant: every other pure function, method and getter', () {
      expect(_candidates('invariant.dart'), [
        'invariant clampPercent: exhaustive-ready +provable',
        'invariant isPalindrome: exhaustive-ready +provable',
        'invariant Rect.area: exhaustive-ready +provable',
        'invariant Rect.square: exhaustive-ready +provable',
      ]);
      expect(
        _declarations('invariant.dart')['Rect.square']!['signature'],
        'static Rect square(int side)',
      );
    });
  });

  group('reach', () {
    test('exhaustive-ready: bool, enums, int, String, lists, sets, records, '
        'final-field and sealed classes, nullable', () {
      expect(_candidates('reach_exhaustive.dart'), [
        'invariant isRed: exhaustive-ready +provable',
        'invariant handValue: exhaustive-ready +provable',
        'invariant describe: exhaustive-ready +provable',
        'invariant sides: exhaustive-ready +provable',
        'invariant orZero: exhaustive-ready +provable',
      ]);
      expect(
        _candidate('reach_exhaustive.dart', 'invariant', 'handValue')['why'],
        endsWith(
          '`List<Card>` and `bool` can be enumerated within bounds. '
          'Also provable.',
        ),
      );
    });

    test('provable: BigInt, Map and recursive classes', () {
      expect(_candidates('reach_provable.dart'), [
        'invariant square: provable',
        'invariant total: provable',
        'invariant length: provable',
      ]);
      expect(
        _candidate('reach_provable.dart', 'invariant', 'square')['why'],
        endsWith('Not enumerable: `BigInt` in `n`.'),
      );
      expect(
        _candidate('reach_provable.dart', 'invariant', 'length')['why'],
        endsWith('Not enumerable: `Node?` in `node` (recursive).'),
      );
    });

    test('tested-only: double, num, dynamic, Object, functions, DateTime, '
        'mutable and abstract classes', () {
      expect(_candidates('reach_tested.dart'), [
        'invariant half: tested-only',
        'invariant twice: tested-only',
        'invariant identity: tested-only',
        'invariant show: tested-only',
        'invariant applyTwice: tested-only',
        'invariant year: tested-only',
        'invariant unbox: tested-only',
        'invariant speak: tested-only',
        'invariant isCash: tested-only',
      ]);
      String why(String name) =>
          _candidate('reach_tested.dart', 'invariant', name)['why']! as String;
      expect(
        why('half'),
        endsWith('Neither enumerable nor provable: `double` in `x`.'),
      );
      expect(
        why('identity'),
        endsWith('Neither enumerable nor provable: `dynamic` in `x`.'),
      );
      expect(why('unbox'), endsWith('`Box` in `box` (mutable field `value`).'));
      expect(why('speak'), endsWith('`Animal` in `animal` (abstract).'));
      // The sealed class's own subtypes decide: Voucher implements Payment.
      expect(
        why('isCash'),
        endsWith('Neither enumerable nor provable: `double` in `payment`.'),
      );
    });

    test('impure or async code is never provable', () {
      expect(
        _candidate(
          'idempotence.dart',
          'idempotence',
          'Playlist.sortSongs',
        )['why'],
        endsWith('Not provable: impure, changes field `songs` (line 32).'),
      );
      expect(_candidates('async.dart'), [
        // A sync* generator is pure, but Iterable isn't in the subset.
        'invariant evens: exhaustive-ready',
      ]);
    });
  });

  group('purity', () {
    test('likely: final and const globals, locals, pure helpers', () {
      expect(_candidates('pure.dart'), [
        'invariant withTax: exhaustive-ready +provable',
        'invariant tagsFor: exhaustive-ready +provable',
        'invariant sumOfSquares: exhaustive-ready +provable',
      ]);
      for (final d in _declarations('pure.dart').values) {
        expect(d['purity'], 'likely', reason: '${d['name']}');
        expect(d['impurities'], isEmpty);
      }
    });

    test('unlikely: one sign of an effect each, with its line', () {
      expect(_candidates('impure.dart'), isEmpty);
      expect(_firstImpurity('impure.dart'), {
        'nextId': 'assigns top-level variable `counter` (line 12)',
        'currentCount':
            'reads non-final top-level variable `counter` '
            '(line 14)',
        'registryCount':
            'reads non-final static field `Registry.created` '
            '(line 16)',
        'register': 'changes static field `Registry.names` (line 18)',
        'greet': 'calls `print` (line 20)',
        'readConfig': 'uses dart:io (`File`) (line 22)',
        'secondsSinceEpoch': 'calls `DateTime.now` (line 24)',
        'rollDie': 'uses `Random` (line 26)',
        'sortInPlace': 'changes parameter `numbers` (line 28)',
        'logTwice': 'calls `_log` (line 32), which is impure',
        'timeIt': 'uses `Stopwatch` (line 39)',
      });
    });

    test('async, await, Future, Stream and Timer are impure', () {
      expect(_firstImpurity('async.dart'), {
        'fetchCount': 'is async (line 4)',
        'fetchName': 'is async (line 6)',
        'later': 'returns `Future<int>` (line 11)',
        'countTo': 'is async (line 13)',
        'remindLater': 'uses `Timer` (line 21)',
      });
      expect(
        _declarations('async.dart')['fetchName']!['impurities'],
        contains('awaits (line 7)'),
      );
      expect(_declarations('async.dart')['evens']!['purity'], 'likely');
    });

    test('this., cascades, [] and length writes, and constructors', () async {
      final dir = package('name: edges\n');
      _write(dir, 'lib/edges.dart', '''
class Box {
  Box.fromJson(Map<String, Object?> json) : items = [], count = 0 {
    count = json.length;
  }

  final List<int> items;
  int count;

  Map<String, Object?> toJson() => {'count': count};

  void setThis(int value) {
    this.count = value;
  }

  void addTo(Box other) => other.items.add(1);

  void cascade() => items
    ..add(1)
    ..add(2);
}

void setFirst(List<int> xs) => xs[0] = 1;

void resize(List<int> xs) => xs.length = 0;

int smallest() {
  final xs = [3, 1, 2];
  xs.sort();
  return xs.first;
}
''');
      final run = await deputy(['scan', 'lib', '--json'], directory: dir.path);
      final file = (run.json['files']! as List).single as Map<String, Object?>;
      final declarations = {
        for (final d
            in (file['declarations']! as List).cast<Map<String, Object?>>())
          d['name']: d['impurities'],
      };
      expect(declarations, {
        'Box': null,
        'Box.fromJson': <String>[],
        'Box.toJson': <String>[],
        'Box.setThis': ['assigns field `count` (line 12)'],
        'Box.addTo': ['changes parameter `other` (line 15)'],
        'Box.cascade': ['changes field `items` (line 18)'],
        'setFirst': ['changes parameter `xs` (line 22)'],
        'resize': ['changes parameter `xs` (line 24)'],
        'smallest': <String>[],
      });
    });

    test('model-based methods are impure, through helpers too', () {
      expect(_firstImpurity('model_based.dart'), {
        'Counter.add': 'assigns field `_count` (line 11)',
        'Counter.reset': 'calls `Counter._resetTo` (line 13), which is impure',
        'Stack.push': 'changes field `_items` (line 24)',
        'Stack.pop': 'changes field `_items` (line 26)',
        'Account.deposit': 'assigns field `balance` (line 34)',
        'Account.withdraw': 'assigns field `balance` (line 36)',
        'Toggle.flip': 'assigns field `on` (line 43)',
      });
    });
  });

  test('lists public declarations only, without setters, abstract members, '
      'toString, == or hashCode', () {
    expect(_declarations('visibility.dart').keys, [
      'publicFunction',
      'useHidden',
      'Shape',
      'Shape.doubled',
      'Temperature',
      'Temperature.celsius',
    ]);
    expect(_declarations('equality.dart').keys, ['Money', 'Label']);
    expect(_declarations('visibility.dart')['Temperature.celsius'], {
      'name': 'Temperature.celsius',
      'kind': 'getter',
      'line': 26,
      'signature': 'int get celsius',
      'purity': 'likely',
      'impurities': <String>[],
    });
    expect(_declarations('reach_exhaustive.dart')['Suit'], {
      'name': 'Suit',
      'kind': 'enum',
      'line': 4,
      'signature': 'enum Suit',
    });
  });

  test('the cart from design §3.5 gets sensible candidates', () {
    expect(_candidates('cart.dart'), [
      'invariant Cart.subtotal: exhaustive-ready +provable',
      // The exhaustive example of design §3.5, and the proven one of §8.9.
      'invariant applyPromo: exhaustive-ready +provable',
      'model-based CartBuilder: exhaustive-ready',
      'invariant CartBuilder.build: tested-only',
    ]);
    expect(_declarations('cart.dart').keys, [
      'Promo',
      'Item',
      'Cart',
      'Cart.subtotal',
      'Priced',
      'applyPromo',
      'CartBuilder',
      'CartBuilder.add',
      'CartBuilder.removeAt',
      'CartBuilder.clear',
      'CartBuilder.build',
    ]);
    expect(
      _candidate('cart.dart', 'invariant', 'applyPromo')['why'],
      'Pure, and no other pattern fits: check what always holds of its '
      'result. `Cart` and `Promo` can be enumerated within bounds. Also '
      'provable.',
    );
    expect(
      _candidate('cart.dart', 'model-based', 'CartBuilder')['why'],
      startsWith(
        'Mutable fields `_items` and `changes`, changed by `add`, '
        '`removeAt` and `clear`',
      ),
    );
  });

  group('output', () {
    test('scan.json holds the same document as --json, and the summary '
        'says where', () async {
      final dir = fixturePackage(['cart.dart']);
      final json = await deputy([
        'scan',
        'lib/cart.dart',
        '--json',
      ], directory: dir.path);
      final file = File(p.join(dir.path, '.dart_tool', 'deputy', 'scan.json'));
      expect(jsonDecode(file.readAsStringSync()), json.json);
      expect(json.json['output'], '.dart_tool/deputy/scan.json');
      expect(json.json['package'], {
        'name': 'fixtures',
        'root': p.normalize(dir.path),
      });
      expect(json.json['totals'], {
        'files': 1,
        'declarations': 11,
        'candidates': 4,
      });

      file.deleteSync();
      final text = await deputy(['scan', 'lib/cart.dart'], directory: dir.path);
      expect(text.exitCode, 0);
      expect(text.stderr, isEmpty);
      expect(jsonDecode(file.readAsStringSync()), json.json);
      final lines = text.stdout.split('\n');
      expect(lines.take(3), [
        'Scanned 1 file in fixtures: 11 declarations, 4 candidates.',
        '',
        'lib/cart.dart',
      ]);
      expect(
        lines,
        containsAll([
          '  Promo (enum, line 4)',
          '  applyPromo (function, line 34), likely pure',
          startsWith(
            '    invariant     exhaustive-ready  Pure, and no other pattern '
            'fits',
          ),
          '  CartBuilder.add (method, line 48), impure: changes field '
              '`_items` (line 49)',
          'Wrote .dart_tool/deputy/scan.json.',
        ]),
      );
      expect(text.stdout, isNot(contains('\x1B[')));
    });

    test('colour only on a terminal without NO_COLOR', () async {
      final dir = fixturePackage(['equality.dart']);
      final coloured = await deputy(
        ['scan', 'lib'],
        directory: dir.path,
        terminal: true,
      );
      expect(coloured.stdout, contains('\x1B[32mexhaustive-ready'));
      final plain = await deputy(
        ['scan', 'lib'],
        directory: dir.path,
        terminal: true,
        environment: {'NO_COLOR': '1'},
      );
      expect(plain.stdout, isNot(contains('\x1B[')));
    });

    test('a file with nothing public says so', () async {
      final dir = package('name: quiet\n');
      _write(
        dir,
        'lib/quiet.dart',
        'int _hidden() => 1;\n'
            'int useIt() => _hidden();\n',
      );
      _write(dir, 'lib/empty.dart', '// Nothing here.\n');
      final run = await deputy(['scan', 'lib/empty.dart'], directory: dir.path);
      expect(run.exitCode, 0);
      expect(
        run.stdout,
        contains('lib/empty.dart\n  no public declarations\n'),
      );
      expect(run.stdout, contains('No candidates:'));
    });

    test('a file the analyzer finds errors in gets a warning', () async {
      final dir = package('name: broken_imports\n');
      _write(
        dir,
        'lib/a.dart',
        "import 'package:missing/missing.dart';\n\n"
            'int twice(Missing m) => 2;\n',
      );
      final run = await deputy(['scan', 'lib', '--json'], directory: dir.path);
      expect(run.exitCode, 0);
      final file = (run.json['files']! as List).single as Map<String, Object?>;
      expect(file['analysisErrors'], 2);
      expect(
        _single(run.json)['why'],
        endsWith(
          'Neither enumerable nor provable: a type the analyzer could not '
          'resolve in `m`.',
        ),
      );
      expect(
        run.stderr,
        'deputy: warning: lib/a.dart has 2 analysis errors, so some types '
        'may be unresolved and its results less reliable. Run `dart analyze '
        'lib/a.dart`.\n',
      );
    });

    test('the same input gives the same output', () async {
      final dir = fixturePackage(['cart.dart', 'model_based.dart']);
      final first = await deputy([
        'scan',
        'lib',
        '--json',
      ], directory: dir.path);
      final second = await deputy([
        'scan',
        'lib',
        '--json',
      ], directory: dir.path);
      expect(second.stdout, first.stdout);
    });
  });

  group('targets', () {
    test('directories skip hidden, build, nested packages and generated '
        'files; duplicates count once', () async {
      final dir = package('name: walk\n');
      for (final path in [
        'lib/a.dart',
        'lib/src/b.dart',
        'lib/a.g.dart',
        'lib/a.freezed.dart',
        'lib/a.mocks.dart',
        'lib/.hidden/c.dart',
        'lib/build/d.dart',
        'lib/nested/pubspec.yaml',
        'lib/nested/e.dart',
        'lib/readme.md',
      ]) {
        _write(dir, path, path.endsWith('.dart') ? 'int f() => 1;\n' : '');
      }
      final run = await deputy([
        'scan',
        'lib',
        'lib/a.dart',
        'lib/a.g.dart',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 0);
      expect(
        [for (final f in (run.json['files']! as List).cast<Map>()) f['path']],
        ['lib/a.dart', 'lib/a.g.dart', 'lib/src/b.dart'],
      );
    });

    test('none given: usage.invalid with an example', () async {
      final run = await deputy([
        'scan',
        '--json',
      ], directory: fixturePackage().path);
      expect(run.exitCode, 64);
      expect(run.error, {
        'code': 'usage.invalid',
        'message': '`deputy scan` needs at least one file or directory.',
        'hint':
            'Name what to scan, e.g. `deputy scan lib/` or '
            '`deputy scan lib/cart.dart`.',
      });
    });

    test('a path that does not exist: target.not_found', () async {
      final dir = fixturePackage(['cart.dart']);
      final run = await deputy([
        'scan',
        'lib/cart.dart',
        'lib/crat.dart',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.json['command'], 'scan');
      expect(run.error['code'], 'target.not_found');
      expect(
        run.error['message'],
        startsWith('`lib/crat.dart` does not exist'),
      );
      expect(run.error['hint'], contains('`deputy scan lib/`'));
      expect(
        File(
          p.join(dir.path, '.dart_tool', 'deputy', 'scan.json'),
        ).existsSync(),
        isFalse,
      );
    });

    test('a file that is not Dart: target.not_dart', () async {
      final dir = package('name: notes\n');
      _write(dir, 'lib/notes.txt', 'hello\n');
      final run = await deputy([
        'scan',
        'lib/notes.txt',
        '--json',
      ], directory: dir.path);
      expect(run.exitCode, 64);
      expect(run.error['code'], 'target.not_dart');
      expect(run.error['message'], '`lib/notes.txt` is not a Dart file.');
    });

    test('a directory without Dart files: target.no_dart_files', () async {
      final dir = package('name: assets_only\n');
      _write(dir, 'assets/logo.svg', '<svg/>');
      _write(dir, 'lib/a.g.dart', 'int f() => 1;\n');
      for (final target in ['assets', 'lib']) {
        final run = await deputy([
          'scan',
          target,
          '--json',
        ], directory: dir.path);
        expect(run.exitCode, 64);
        expect(run.error['code'], 'target.no_dart_files');
        expect(run.error['message'], contains('.g.dart'));
      }
    });

    test(
      'outside the package, or in a nested one: target.outside_package',
      () async {
        final dir = package('name: outer\n');
        _write(dir, 'packages/inner/pubspec.yaml', 'name: inner\n');
        _write(dir, 'packages/inner/lib/inner.dart', 'int f() => 1;\n');
        final nested = await deputy([
          'scan',
          'packages/inner/lib/inner.dart',
          '--json',
        ], directory: dir.path);
        expect(nested.exitCode, 64);
        expect(nested.error, {
          'code': 'target.outside_package',
          'message':
              '`packages/inner/lib/inner.dart` is in the package at '
              'packages/inner, nested in this one. deputy scans the package it '
              'runs in.',
          'hint':
              'Run deputy from that package: `cd packages/inner && deputy '
              'scan lib/inner.dart`.',
        });

        final outside = await deputy([
          'scan',
          '..',
          '--json',
        ], directory: p.join(dir.path, 'packages', 'inner'));
        expect(outside.exitCode, 64);
        expect(outside.error['code'], 'target.outside_package');
      },
    );

    test('a file that does not parse: target.syntax_error, exit 4', () async {
      final dir = package('name: broken\n');
      _write(dir, 'lib/ok.dart', 'int f() => 1;\n');
      _write(dir, 'lib/broken.dart', 'int f( => 1;\n\nclass {\n');
      final run = await deputy(['scan', 'lib', '--json'], directory: dir.path);
      expect(run.exitCode, 4);
      expect(run.error['code'], 'target.syntax_error');
      expect(
        run.error['message'],
        startsWith('lib/broken.dart doesn\'t parse. Line 1, column '),
      );
      expect(run.error['message'], endsWith('more syntax errors in it.'));
      expect(
        run.error['hint'],
        'Fix the syntax, then run deputy scan again. `dart analyze '
        'lib/broken.dart` lists every error.',
      );
    });

    test('no package here: package.not_found', () async {
      final dir = Directory.systemTemp.createTempSync('deputy_scan_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final run = await deputy(['scan', '.', '--json'], directory: dir.path);
      expect(run.exitCode, 4);
      expect(run.error['code'], 'package.not_found');
    });
  });
}

/// The only candidate in a scan of one file with one candidate.
Map<String, Object?> _single(Map<String, Object?> document) {
  final file = (document['files']! as List).single as Map<String, Object?>;
  return (file['candidates']! as List).single as Map<String, Object?>;
}

void _write(Directory dir, String path, String content) {
  final file = File(p.join(dir.path, path));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}
