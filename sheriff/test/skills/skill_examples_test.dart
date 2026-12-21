// Keeps the skills' references in step with the API (spec §10.3).
//
// Every ```dart block in skills/**/*.md is a complete test file.
// This test writes each one to .dart_tool/skill_examples/, then analyzes and
// runs them with the Dart that runs this test, so an example an agent copies
// always compiles and passes. A fence whose language starts with dart, at any
// indent and in any case, is checked. Fragments are fenced ```text, and any
// language other than text, sh, shell, bash, json or yaml fails the test.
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
    'every Dart block in the skills compiles and passes',
    () async {
      final blocks = [
        for (final file in _markdown(skills)) ..._dartBlocks(file),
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

Iterable<File> _markdown(Directory skills) sync* {
  final files = skills
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.md'))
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
    final skill = segments[segments.indexOf('skills') + 1];
    final doc = segments.last.replaceAll('.md', '');
    return '${skill.replaceAll('-', '_')}_${doc}_${index}_test.dart';
  }
}

/// The fence languages a skill may use besides Dart. Every other one fails,
/// so no block goes unchecked by accident.
const _otherLanguages = {'text', 'sh', 'shell', 'bash', 'json', 'yaml'};

/// The Dart blocks in [file]: every fence, at any indent, whose language
/// starts with `dart` in any case. Fails on a fence with another language,
/// or none, and on a fence that's never closed.
List<_Block> _dartBlocks(File file) {
  final lines = file.readAsLinesSync();
  final blocks = <_Block>[];
  for (var i = 0; i < lines.length; i++) {
    final open = lines[i].trimLeft();
    if (!open.startsWith('```')) continue;
    final indent = lines[i].length - open.length;
    final info = open.substring(3).trim();
    final language = info.split(RegExp(r'\s+')).first.toLowerCase();
    final isDart = language.startsWith('dart');
    if (!isDart && !_otherLanguages.contains(language)) {
      fail('${file.path} line ${i + 1}: a fence with language '
          '"$language". Use ```dart for a whole test file, or one of '
          '${_otherLanguages.join(', ')}.');
    }
    var end = i + 1;
    while (end < lines.length && lines[end].trim() != '```') {
      end++;
    }
    if (end == lines.length) {
      fail('${file.path} line ${i + 1}: a ``` fence is never closed.');
    }
    if (isDart) {
      final code = [
        for (final line in lines.sublist(i + 1, end))
          line.length >= indent && line.substring(0, indent).trim().isEmpty
              ? line.substring(indent)
              : line.trimLeft(),
      ].join('\n');
      blocks.add(_Block(file, i + 1, blocks.length + 1, '$code\n'));
    }
    i = end;
  }
  return blocks;
}
