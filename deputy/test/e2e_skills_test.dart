// `deputy init --skills` on a real, throwaway Flutter app (ticket B12, spec
// §10.3).
//
// It runs `flutter create`, then deputy in process with real tools: `flutter
// pub add` fetches sheriff from GitHub as a git dev-dependency, and `skills
// get` installs its skills (through `dart run skills@`, or on Dart 3.11 the
// globally activated skills CLI). So it needs the network and Flutter, and is
// opt-in:
//
//   DEPUTY_SKILLS_E2E=1 dart test test/e2e_skills_test.dart
//
// DEPUTY_SKILLS_E2E_REF picks the sheriff ref (default `main`).
@TestOn('vm && !windows')
@Tags(['e2e'])
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

final _enabled = Platform.environment['DEPUTY_SKILLS_E2E'] == '1';
final _ref = Platform.environment['DEPUTY_SKILLS_E2E_REF'] ?? 'main';

/// Every file under [paths] in [dir], relative path → content.
Map<String, String> _files(Directory dir, List<String> paths) => {
  for (final path in paths)
    if (FileSystemEntity.isDirectorySync(p.join(dir.path, path)))
      for (final file in Directory(
        p.join(dir.path, path),
      ).listSync(recursive: true).whereType<File>())
        p.relative(file.path, from: dir.path): file.readAsStringSync()
    else if (File(p.join(dir.path, path)).existsSync())
      path: File(p.join(dir.path, path)).readAsStringSync(),
};

void main() {
  late Directory app;
  final real = FakeProcessRunner(onRun: FakeProcessRunner.real);

  setUpAll(() async {
    if (!_enabled) return;
    final scratch = Directory.systemTemp.createTempSync('deputy_skills_e2e_');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final created = await Process.run('flutter', [
      'create',
      '--empty',
      '--project-name',
      'skills_e2e',
      'app',
    ], workingDirectory: scratch.path);
    expect(created.exitCode, 0, reason: '${created.stdout}${created.stderr}');
    app = Directory(p.join(scratch.path, 'app'));
  });

  test(
    'init --skills installs the skills from a git dev-dependency, and a '
    'second run changes nothing',
    () async {
      final first = await deputy(
        ['init', '--ref', _ref, '--skills', '--json'],
        directory: app.path,
        processes: real,
      );
      expect(first.exitCode, 0, reason: first.stdout + first.stderr);
      final sheriff = first.json['sheriff'] as Map;
      expect(sheriff['status'], 'added');
      expect((sheriff['dependency'] as Map)['source'], 'git');
      final skills = first.json['skills'] as Map;
      expect(skills['source'], contains(p.join('sheriff', 'skills')));
      for (final agent in (skills['agents'] as List).cast<Map>()) {
        expect(agent['status'], 'installed');
        for (final name in agent['skills'] as List) {
          expect(
            File(
              p.join(
                app.path,
                agent['directory'] as String,
                '$name',
                'SKILL.md',
              ),
            ).existsSync(),
            isTrue,
            reason: '$name in ${agent['directory']}',
          );
        }
      }
      for (final name in ['sheriff-use-deputy', 'sheriff-write-properties']) {
        expect(readFile(app, '.claude/skills/$name/SKILL.md'), isNotNull);
        expect(readFile(app, '.agents/skills/$name/SKILL.md'), isNotNull);
      }

      const watched = [
        '.claude',
        '.agents',
        '.config',
        'pubspec.yaml',
        'pubspec.lock',
        'deputy.yaml',
      ];
      final before = _files(app, watched);
      final calls = real.calls.length;

      final again = await deputy(
        ['init', '--skills', '--json'],
        directory: app.path,
        processes: real,
      );
      expect(again.exitCode, 0, reason: again.stdout + again.stderr);
      expect(again.json['changed'], isFalse);
      expect(real.calls.length, calls, reason: 'the second run runs nothing');
      expect(_files(app, watched), before);
    },
    skip: _enabled
        ? false
        : 'needs the network and Flutter: set DEPUTY_SKILLS_E2E=1 to run it',
  );
}
