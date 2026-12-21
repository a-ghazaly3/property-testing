import 'dart:io';

import 'package:deputy/src/brief/brief.dart';
import 'package:deputy/src/brief/skill_references.dart';
import 'package:deputy/src/config.dart';
import 'package:deputy/src/package.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/embed_assets.dart';

void main() {
  group('the brief for examples/cart lib/cart.dart', () {
    late String brief;
    final cart = p.normalize(
      p.join(Directory.current.path, '..', 'examples', 'cart'),
    );

    setUpAll(() async {
      brief = await buildBrief(
        package: DartPackage.read(cart),
        config: const DeputyConfig(),
        target: 'lib/cart.dart',
      );
    });

    test('has the 8 sections, in order', () {
      final headings = [
        for (final line in brief.split('\n'))
          if (RegExp(r'^## \d\. ').hasMatch(line)) line.substring(3),
      ];
      expect(headings, briefSections);
      expect(briefSections, [
        '1. Task',
        '2. Rules',
        '3. Target source',
        '4. Scan result',
        '5. sheriff API sheet',
        '6. Pattern catalogue',
        '7. Conventions',
        '8. When done',
      ]);
      expect(
        brief,
        startsWith('# Write sheriff properties for `lib/cart.dart`'),
      );
    });

    test('embeds api.md and patterns.md exactly, in their sections', () {
      expect(
        _between(brief, '5. sheriff API sheet', '6. Pattern catalogue'),
        contains(_reference('api.md')),
      );
      expect(
        _between(brief, '6. Pattern catalogue', '7. Conventions'),
        contains(_reference('patterns.md')),
      );
    });

    test('shows the target source and its scan result', () {
      final source = File(p.join(cart, 'lib', 'cart.dart')).readAsStringSync();
      expect(
        _between(brief, '3. Target source', '4. Scan result'),
        contains('```dart\n$source```'),
      );
      final scan = _between(brief, '4. Scan result', '5. sheriff API sheet');
      expect(scan, contains('`deputy scan lib/cart.dart` found'));
      expect(scan, contains('- `Cart` (class, line'));
      expect(scan, contains('- `applyPromo` (function, line'));
    });

    test('carries the rules', () {
      final rules = _between(brief, '2. Rules', '3. Target source');
      expect(rules, contains('Write only under `test/`. Never touch `lib/`'));
      expect(rules, contains('Give every draw a label'));
      expect(rules, contains('Never weaken a property'));
      expect(rules, contains('leave the failing property in place'));
      expect(rules, contains('`deputy.lock`, read it'));
      expect(rules, contains('Never edit\n  `deputy.lock`'));
    });

    test('names the test file and the imports', () {
      final conventions = _between(brief, '7. Conventions', '8. When done');
      expect(conventions, contains('`test/sheriff/cart_test.dart`'));
      expect(
        conventions,
        contains(
          '`package:cart/cart.dart`, `package:sheriff/sheriff.dart`, '
          '`package:test/test.dart`',
        ),
      );
      expect(conventions, contains('`dart analyze` and `dart test`'));
    });

    test('shows nothing else from the package', () {
      // Not the prepared properties that find the planted bugs, nor the
      // test that runs them, nor the other files in lib/.
      final target = File(p.join(cart, 'lib', 'cart.dart')).readAsStringSync();
      for (final file in [
        ...Directory(p.join(cart, 'properties')).listSync(),
        ...Directory(p.join(cart, 'test')).listSync(),
        for (final name in ['codec', 'counter', 'discount'])
          File(p.join(cart, 'lib', '$name.dart')),
      ].whereType<File>()) {
        for (final line in file.readAsLinesSync()) {
          // Lines also in cart.dart, the target, are allowed.
          if (line.trim().length < 40 || target.contains(line)) continue;
          expect(brief, isNot(contains(line)), reason: 'from ${file.path}');
        }
      }
      expect(brief, isNot(contains('properties/')));
      expect(brief, isNot(contains('planted')));
    });
  });

  group('the embedded skill references', () {
    test('match the skill (run `dart run tool/embed_assets.dart`)', () {
      // Tests run in deputy/, the package root.
      expect(
        File(outputPath).readAsStringSync(),
        renderSkillReferences(Directory.current.path),
        reason:
            '$outputPath is stale. Run `dart run tool/embed_assets.dart` in '
            'deputy/ and commit the result.',
      );
    });

    test('hold api.md and patterns.md exactly', () {
      expect(apiSheet, _reference('api.md'));
      expect(patternCatalogue, _reference('patterns.md'));
    });
  });
}

/// The text of [brief] from the section headed [from] to the one headed [to].
String _between(String brief, String from, String to) {
  final start = brief.indexOf('## $from\n');
  final end = brief.indexOf('## $to\n');
  expect(start, isNonNegative, reason: 'no section $from');
  expect(end, greaterThan(start), reason: 'no section $to after $from');
  return brief.substring(start, end);
}

String _reference(String name) =>
    File(p.join(referencesDir, name)).readAsStringSync();
