// The skill's references/examples/ holds identical copies of example/ (spec
// §10.1, §10.3), and test/examples_test.dart runs every example. CI's rules
// job runs the same check as `dart run tool/sync_skill_examples.dart --check`.
@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

import '../../tool/sync_skill_examples.dart';

void main() {
  test('the skill holds an identical copy of every example', () {
    expect(drift(), isEmpty);
  });

  test('test/examples_test.dart runs every example', () {
    final runner = File('test/examples_test.dart').readAsStringSync();
    final examples = Directory(examplesDir)
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .where((name) => name.endsWith('.dart'));
    for (final name in examples) {
      expect(runner, contains("import '../example/$name'"),
          reason: 'Add $name to test/examples_test.dart: an import and a '
              'group.');
      expect(runner, contains("group('example/$name'"),
          reason: 'Add a group for $name to test/examples_test.dart.');
    }
  });
}
