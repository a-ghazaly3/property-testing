import 'dart:convert';
import 'dart:io';

import 'package:deputy/src/commands/init.dart';
import 'package:deputy/src/host.dart';
import 'package:deputy/src/package.dart';
import 'package:deputy/src/skills.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

const _get = ['get', '-p', 'sheriff', '--all', '--agent'];

/// Every file under [dir], relative path → content, to compare before and
/// after a run.
Map<String, String> _files(Directory dir) => {
  for (final file in dir.listSync(recursive: true).whereType<File>())
    p.relative(file.path, from: dir.path): file.readAsStringSync(),
};

List<ProcessCall> _skillsCalls(Run run) =>
    run.calls.where((c) => c.arguments.contains('get')).toList();

void main() {
  group('init --skills', () {
    test('installs both agents\' skills, with stdin closed', () async {
      final dir = package(dartPubspec);
      final source = resolveFakeSheriff(dir);
      final run = await deputy(
        ['init', '--skills', '--json'],
        directory: dir.path,
        processes: skillsRunner(),
      );
      expect(run.exitCode, 0, reason: run.stdout + run.stderr);

      expect(run.calls.map((c) => c.command), [
        ['dart', 'pub', 'add', contains('dev:sheriff:')],
        ['dart', 'run', 'skills@', ..._get, 'claude'],
        ['dart', 'run', 'skills@', ..._get, 'codex'],
      ]);
      for (final call in _skillsCalls(run)) {
        expect(call.stdin, '', reason: 'stdin is closed, so it never waits');
        expect(call.timeout, isNotNull);
        expect(call.workingDirectory, p.normalize(dir.path));
      }
      for (final path in fakeSheriffSkills.keys) {
        expect(readFile(dir, '.claude/skills/$path'), fakeSheriffSkills[path]);
        expect(readFile(dir, '.agents/skills/$path'), fakeSheriffSkills[path]);
      }

      final json = run.json;
      expect(json['skills'], {
        'source': source,
        'agents': [
          {
            'agent': 'claude',
            'directory': '.claude/skills',
            'status': 'installed',
            'skills': ['sheriff-use-deputy', 'sheriff-write-properties'],
            'command': ['dart', 'run', 'skills@', ..._get, 'claude'],
          },
          {
            'agent': 'codex',
            'directory': '.agents/skills',
            'status': 'installed',
            'skills': ['sheriff-use-deputy', 'sheriff-write-properties'],
            'command': ['dart', 'run', 'skills@', ..._get, 'codex'],
          },
        ],
      });
      expect(json['changed'], isTrue);
      expect(
        run.stderr,
        contains('deputy: installing skills: dart run skills@ get -p sheriff'),
      );
    });

    test('says what it did, without --json', () async {
      final dir = package(dartPubspec);
      resolveFakeSheriff(dir);
      final run = await deputy(
        ['init', '--skills'],
        directory: dir.path,
        processes: skillsRunner(),
      );
      expect(run.exitCode, 0);
      expect(run.stdout, '''
deputy.yaml: created (agent: claude)
sheriff: added (git ref ${SheriffSource.defaultRef}, in dev_dependencies) with `dart pub add`
skills: installed in .claude/skills/ (sheriff-use-deputy, sheriff-write-properties)
skills: installed in .agents/skills/ (sheriff-use-deputy, sheriff-write-properties)
Next: write sheriff properties under test/sheriff/ and run them with `dart test`.
''');
    });

    test('a second run runs nothing and changes nothing', () async {
      final dir = package(dartPubspec);
      resolveFakeSheriff(dir);
      final first = await deputy(
        ['init', '--skills'],
        directory: dir.path,
        processes: skillsRunner(),
      );
      expect(first.exitCode, 0);
      final before = _files(dir);

      final again = await deputy(
        ['init', '--skills', '--json'],
        directory: dir.path,
        processes: skillsRunner(),
      );
      expect(again.exitCode, 0);
      expect(again.calls, isEmpty);
      expect(_files(dir), before);
      final agents = (again.json['skills'] as Map)['agents'] as List;
      expect(agents.map((a) => (a as Map)['status']), [
        'unchanged',
        'unchanged',
      ]);
      expect(agents.map((a) => (a as Map)['command']), [null, null]);
      expect(again.json['changed'], isFalse);

      final human = await deputy(
        ['init', '--skills'],
        directory: dir.path,
        processes: skillsRunner(),
      );
      expect(human.stdout, '''
deputy.yaml: already there (agent: claude), unchanged
sheriff: already a dependency (git ref ${SheriffSource.defaultRef}, in dev_dependencies), unchanged
skills: already in .claude/skills/, unchanged
skills: already in .agents/skills/, unchanged
Already set up: nothing changed.
''');
    });

    test('adds skills to a package init already set up', () async {
      final dir = package(dartPubspec);
      expect((await deputy(['init'], directory: dir.path)).exitCode, 0);
      resolveFakeSheriff(dir);
      final run = await deputy(
        ['init', '--skills', '--json'],
        directory: dir.path,
        processes: skillsRunner(),
      );
      expect(run.exitCode, 0);
      expect(_skillsCalls(run), hasLength(2));
      expect(run.calls, hasLength(2), reason: 'no pub add');
      expect(run.json['changed'], isTrue);
    });

    test('installs only for the agent whose skills are missing', () async {
      final dir = package(dartPubspec);
      resolveFakeSheriff(dir);
      await deputy(
        ['init', '--skills'],
        directory: dir.path,
        processes: skillsRunner(),
      );
      Directory(
        p.join(dir.path, '.agents', 'skills'),
      ).deleteSync(recursive: true);

      final run = await deputy(
        ['init', '--skills', '--json'],
        directory: dir.path,
        processes: skillsRunner(),
      );
      expect(run.exitCode, 0);
      expect(run.calls.single.arguments.last, 'codex');
      final agents = (run.json['skills'] as Map)['agents'] as List;
      expect(agents.map((a) => (a as Map)['status']), [
        'unchanged',
        'installed',
      ]);
    });

    test('reinstalls skills that differ from the resolved sheriff\'s, and '
        'says local edits are overwritten', () async {
      final dir = package(dartPubspec);
      resolveFakeSheriff(dir);
      await deputy(
        ['init', '--skills'],
        directory: dir.path,
        processes: skillsRunner(),
      );
      writeFiles(dir, {
        '.claude/skills/sheriff-write-properties/references/api.md': 'edited\n',
      });

      final run = await deputy(
        ['init', '--skills', '--json'],
        directory: dir.path,
        processes: skillsRunner(),
      );
      expect(run.exitCode, 0);
      expect(run.calls.single.arguments.last, 'claude');
      expect(
        readFile(
          dir,
          '.claude/skills/sheriff-write-properties/references/api.md',
        ),
        '# API\n',
      );
      expect(
        run.stderr,
        contains(
          'sheriff-write-properties in .claude/skills/ differ from the '
          "resolved sheriff's skills; reinstalling them overwrites any local "
          'edits.',
        ),
      );
      final agents = (run.json['skills'] as Map)['agents'] as List;
      expect((agents.first as Map)['status'], 'updated');
      expect(run.json['changed'], isTrue);
    });

    test('a Flutter package still runs `skills get` with dart', () async {
      final dir = package(flutterPubspec);
      resolveFakeSheriff(dir);
      final run = await deputy(
        ['init', '--skills', '--json'],
        directory: dir.path,
        processes: skillsRunner(),
      );
      expect(run.exitCode, 0);
      expect(run.calls.first.executable, 'flutter');
      expect(_skillsCalls(run).map((c) => c.executable), ['dart', 'dart']);
    });

    group('on a Dart SDK without `dart run <package>@`', () {
      test('runs the activated skills CLI, and keeps to it', () async {
        final dir = package(dartPubspec);
        resolveFakeSheriff(dir);
        final run = await deputy(
          ['init', '--skills', '--json'],
          directory: dir.path,
          processes: skillsRunner(dartRun: false),
        );
        expect(run.exitCode, 0, reason: run.stdout + run.stderr);
        expect(_skillsCalls(run).map((c) => c.command), [
          ['dart', 'run', 'skills@', ..._get, 'claude'],
          ['dart', 'pub', 'global', 'run', 'skills', ..._get, 'claude'],
          ['dart', 'pub', 'global', 'run', 'skills', ..._get, 'codex'],
        ]);
        final agents = (run.json['skills'] as Map)['agents'] as List;
        expect((agents.first as Map)['command'], [
          'dart',
          'pub',
          'global',
          'run',
          'skills',
          ..._get,
          'claude',
        ]);
        expect(run.stderr, contains('has no `dart run <package>@`'));
      });

      test('fails with tool.not_found when the CLI is not activated', () async {
        final dir = package(dartPubspec);
        resolveFakeSheriff(dir);
        final run = await deputy(
          ['init', '--skills', '--json'],
          directory: dir.path,
          processes: skillsRunner(dartRun: false, activated: false),
        );
        expect(run.exitCode, 4);
        expect(run.error['code'], 'tool.not_found');
        expect(
          run.error['hint'],
          'Run `dart pub global activate skills`, then '
          '`deputy init --skills` again.',
        );
      });
    });

    group('fails with skills.not_installed (exit 4)', () {
      test('when skills get exits 0 but installs nothing', () async {
        final dir = package(dartPubspec);
        resolveFakeSheriff(dir);
        final run = await deputy(
          ['init', '--skills', '--json'],
          directory: dir.path,
          processes: skillsRunner(installs: const {}),
        );
        expect(run.exitCode, 4);
        expect(run.error['code'], 'skills.not_installed');
        expect(
          run.error['message'],
          '`dart run skills@ get -p sheriff --all --agent claude` exited 0, '
          'but .claude/skills/ is missing sheriff-use-deputy, '
          'sheriff-write-properties. It printed:\n'
          'None of the requested packages were found in dependencies.',
        );
        expect(run.error['hint'], contains('Run `dart pub get`, then'));
        expect(run.error['hint'], contains('`deputy init --skills` again'));
      });

      test('when it installs for one agent but not the other', () async {
        final dir = package(dartPubspec);
        resolveFakeSheriff(dir);
        final run = await deputy(
          ['init', '--skills', '--json'],
          directory: dir.path,
          processes: skillsRunner(installs: const {'claude'}),
        );
        expect(run.exitCode, 4);
        expect(run.error['code'], 'skills.not_installed');
        expect(run.error['message'], contains('.agents/skills/ is missing'));
      });

      test('when sheriff is not resolved', () async {
        final dir = package(dartPubspec);
        final run = await deputy(
          ['init', '--skills', '--json'],
          directory: dir.path,
          processes: skillsRunner(),
        );
        expect(run.exitCode, 4);
        expect(run.error['code'], 'skills.not_installed');
      });

      test('when what it installs is not what sheriff ships', () async {
        final dir = package(dartPubspec);
        resolveFakeSheriff(dir);
        final run = await deputy(
          ['init', '--skills', '--json'],
          directory: dir.path,
          processes: skillsRunner(
            onSkills: (call) async {
              writeFiles(Directory(call.workingDirectory), {
                for (final path in fakeSheriffSkills.keys)
                  '.claude/skills/$path': 'stale\n',
              });
              return const ProcessOutput(0);
            },
          ),
        );
        expect(run.exitCode, 4);
        expect(run.error['code'], 'skills.not_installed');
        expect(
          run.error['message'],
          contains(
            "sheriff-use-deputy, sheriff-write-properties in .claude/skills/ "
            "don't match the resolved sheriff's skills",
          ),
        );
      });
    });

    test(
      'fails with tool.failed when skills get exits with an error',
      () async {
        final dir = package(dartPubspec);
        resolveFakeSheriff(dir);
        final run = await deputy(
          ['init', '--skills', '--json'],
          directory: dir.path,
          processes: skillsRunner(
            onSkills: (_) async => const ProcessOutput(
              69,
              stderr: 'Got socket error trying to find package skills.\n',
            ),
          ),
        );
        expect(run.exitCode, 4);
        expect(run.error['code'], 'tool.failed');
        expect(run.error['message'], contains('exit code 69'));
        expect(run.error['message'], contains('socket error'));
        expect(run.error['hint'], contains('needs the network'));
      },
    );

    test('fails with tool.timed_out when skills get hangs', () async {
      final dir = package(dartPubspec);
      resolveFakeSheriff(dir);
      final run = await deputy(
        ['init', '--skills', '--json'],
        directory: dir.path,
        processes: skillsRunner(
          onSkills: (_) async => const ProcessOutput(-15, timedOut: true),
        ),
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'tool.timed_out');
      expect(run.error['hint'], contains('dart pub global activate skills'));
    });

    test('fails with tool.not_found when dart is not on PATH', () async {
      final dir = package(dartPubspec);
      resolveFakeSheriff(dir);
      final run = await deputy(
        ['init', '--skills', '--json'],
        directory: dir.path,
        processes: skillsRunner(
          onSkills: (call) =>
              throw ProcessException(call.executable, call.arguments, 'nope'),
        ),
      );
      expect(run.exitCode, 4);
      expect(run.error['code'], 'tool.not_found');
      expect(run.error['hint'], contains('put `dart` on PATH'));
    });

    test(
      'without --skills, reports skills as null and runs no skills get',
      () async {
        final dir = package(dartPubspec);
        resolveFakeSheriff(dir);
        final run = await deputy(
          ['init', '--json'],
          directory: dir.path,
          processes: skillsRunner(),
        );
        expect(run.exitCode, 0);
        expect(run.json['skills'], isNull);
        expect(_skillsCalls(run), isEmpty);
      },
    );
  });

  group('resolvedSheriffSkills', () {
    test('is null without a package_config.json', () {
      final dir = package(dartPubspec);
      expect(resolvedSheriffSkills(dir.path), isNull);
    });

    test('follows a relative rootUri from .dart_tool/', () {
      final dir = package(dartPubspec);
      final source = resolveFakeSheriff(dir);
      expect(resolvedSheriffSkills(dir.path), source);
    });

    test('follows an absolute file: rootUri, as a git dependency has', () {
      final dir = package(dartPubspec);
      final cache = Directory.systemTemp.createTempSync('deputy_pub_cache_');
      addTearDown(() => cache.deleteSync(recursive: true));
      writeFiles(cache, {'sheriff/skills/a/SKILL.md': 'a'});
      writeFiles(dir, {
        '.dart_tool/package_config.json': jsonEncode({
          'configVersion': 2,
          'packages': [
            {
              'name': 'sheriff',
              'rootUri': p.toUri(p.join(cache.path, 'sheriff')).toString(),
            },
          ],
        }),
      });
      expect(
        resolvedSheriffSkills(dir.path),
        p.join(cache.path, 'sheriff', 'skills'),
      );
    });

    test('finds a pub workspace\'s package_config.json above', () {
      final workspace = package('name: _\nworkspace: [app]\n');
      final source = resolveFakeSheriff(workspace);
      final app = Directory(p.join(workspace.path, 'app'))..createSync();
      expect(resolvedSheriffSkills(app.path), source);
    });

    test('is null when the resolved sheriff ships no skills', () {
      final dir = package(dartPubspec);
      final source = resolveFakeSheriff(dir);
      Directory(source).deleteSync(recursive: true);
      expect(resolvedSheriffSkills(dir.path), isNull);
    });

    test('is null for an unreadable package_config.json', () {
      final dir = package(dartPubspec);
      writeFiles(dir, {'.dart_tool/package_config.json': '{not json'});
      expect(resolvedSheriffSkills(dir.path), isNull);
    });
  });

  group('checkSkills', () {
    test('is current when every file matches', () {
      final dir = package(dartPubspec);
      final source = resolveFakeSheriff(dir);
      writeFiles(dir, {
        for (final MapEntry(:key, :value) in fakeSheriffSkills.entries)
          '.claude/skills/$key': value,
        '.claude/skills/sheriff-use-deputy/notes.md': 'extra files are fine',
      });
      final check = checkSkills(dir.path, SkillsAgent.claude, source: source);
      expect(check.status, SkillsStatus.current);
      expect(check.skills, ['sheriff-use-deputy', 'sheriff-write-properties']);
      expect(check.source, source);
    });

    test('differs when a reference is missing', () {
      final dir = package(dartPubspec);
      final source = resolveFakeSheriff(dir);
      writeFiles(dir, {
        for (final key in fakeSheriffSkills.keys)
          if (!key.contains('references'))
            '.agents/skills/$key': fakeSheriffSkills[key]!,
      });
      final check = checkSkills(dir.path, SkillsAgent.codex, source: source);
      expect(check.status, SkillsStatus.differs);
      expect(check.differing, ['sheriff-write-properties']);
      expect(check.missing, isEmpty);
    });

    test('is missing when a SKILL.md is', () {
      final dir = package(dartPubspec);
      final source = resolveFakeSheriff(dir);
      writeFiles(dir, {
        '.claude/skills/sheriff-use-deputy/SKILL.md':
            fakeSheriffSkills['sheriff-use-deputy/SKILL.md']!,
      });
      final check = checkSkills(dir.path, SkillsAgent.claude, source: source);
      expect(check.status, SkillsStatus.missing);
      expect(check.missing, ['sheriff-write-properties']);
    });

    test('without a source, checks each SKILL.md sheriff ships', () {
      final dir = package(dartPubspec);
      expect(
        checkSkills(dir.path, SkillsAgent.claude, source: null).status,
        SkillsStatus.missing,
      );
      writeFiles(dir, {
        for (final name in sheriffSkillNames)
          '.claude/skills/$name/SKILL.md': 'anything',
      });
      final check = checkSkills(dir.path, SkillsAgent.claude, source: null);
      expect(check.status, SkillsStatus.current);
      expect(check.source, isNull);
    });
  });

  test('the step statuses are the ones the schema allows', () {
    expect(SkillsStepStatus.values.map((s) => s.name), [
      'installed',
      'updated',
      'unchanged',
    ]);
    expect(SkillsAgent.values.map((a) => a.directory), [
      '.claude/skills',
      '.agents/skills',
    ]);
  });
}
