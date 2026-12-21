import 'dart:io';

import 'package:deputy/src/brief/skill_references.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/embed_assets.dart';

void main() {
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

String _reference(String name) =>
    File(p.join(referencesDir, name)).readAsStringSync();
