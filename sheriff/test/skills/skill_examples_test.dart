// Keeps the skills' references in step with the API (spec §10.3).
//
// Every ```dart block in skills/*/references/*.md is a complete test file.
// This test writes each one to .dart_tool/skill_examples/, then analyzes and
// runs them with the Dart that runs this test, so an example an agent copies
// always compiles and passes. Blocks fenced with anything other than exactly
// ```dart (```text, ```sh) aren't checked.
@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  final skills = Directory('skills');

  test('each SKILL.md has a matching name and stays under 300 lines', () {
    final dirs = skills.listSync().whereType<Directory>().toList();
    expect(dirs, isNotEmpty);
    for (final dir in dirs) {
      final name = dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      final lines = File('${dir.path}/SKILL.md').readAsLinesSync();
      expect(lines, contains('name: $name'), reason: '${dir.path}/SKILL.md');
      expect(lines, contains('  install-from: package'),
          reason: '${dir.path}/SKILL.md');
      expect(lines.length, lessThan(300), reason: '${dir.path}/SKILL.md');
    }
  });

  test(
    'every Dart block in the references compiles and passes',
    () async {
      final blocks = [
        for (final file in _references(skills)) ..._dartBlocks(file),
      ];
      expect(blocks, isNotEmpty);

      final out = Directory('.dart_tool/skill_examples');
      if (out.existsSync()) out.deleteSync(recursive: true);
      out.createSync(recursive: true);
      for (final block in blocks) {
        expect(block.code, contains('void main('),
            reason: '${block.where}: a ```dart block must be a whole test '
                'file. Fence a fragment as ```text instead.');
        File('${out.path}/${block.fileName}')
            .writeAsStringSync('// From ${block.where}.\n${block.code}');
      }

      final dart = Platform.resolvedExecutable;
      final analyze =
          await Process.run(dart, ['analyze', '--fatal-infos', out.path]);
      expect(analyze.exitCode, 0,
          reason: 'dart analyze on the extracted blocks:\n'
              '${analyze.stdout}${analyze.stderr}');

      final run = await Process.run(
        dart,
        ['test', '--reporter', 'failures-only', out.path],
        environment: {'SHERIFF_SEED': '', 'SHERIFF_RUNS': ''},
      );
      expect(run.exitCode, 0,
          reason: 'dart test on the extracted blocks:\n'
              '${run.stdout}${run.stderr}');
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Iterable<File> _references(Directory skills) sync* {
  final files = skills
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) =>
          f.path.endsWith('.md') && f.uri.pathSegments.contains('references'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  yield* files;
}

final class _Block {
  _Block(this.source, this.line, this.index, this.code);

  final File source;
  final int line;
  final int index;
  final String code;

  String get where => '${source.path} line $line';

  String get fileName {
    final segments = source.uri.pathSegments;
    final skill = segments[segments.indexOf('references') - 1];
    final doc = segments.last.replaceAll('.md', '');
    return '${skill.replaceAll('-', '_')}_${doc}_${index}_test.dart';
  }
}

List<_Block> _dartBlocks(File file) {
  final lines = file.readAsLinesSync();
  final blocks = <_Block>[];
  for (var i = 0; i < lines.length; i++) {
    if (lines[i] != '```dart') continue;
    final start = i + 1;
    var end = start;
    while (end < lines.length && lines[end] != '```') {
      end++;
    }
    if (end == lines.length) {
      fail('${file.path} line ${i + 1}: a ```dart block is never closed.');
    }
    blocks.add(_Block(file, i + 1, blocks.length + 1,
        '${lines.sublist(start, end).join('\n')}\n'));
    i = end;
  }
  return blocks;
}
