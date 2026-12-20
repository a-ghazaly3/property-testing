import 'dart:io';

import 'package:deputy/src/errors.dart';
import 'package:deputy/src/git.dart';
import 'package:deputy/src/guard.dart';
import 'package:deputy/src/host.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

const _io = IoProcessRunner();

const _files = {
  'lib/cart.dart': 'int total() => 1;\n',
  'lib/src/util.dart': 'int one() => 1;\n',
  'test/cart_test.dart': 'void main() {}\n',
  '.gitignore': '.dart_tool/\n/build/\n*.log\nios/Pods/\n',
  'README.md': '# my_app\n',
};

/// Runs [agent] between the guard's snapshot and its check, in [dir].
Future<GuardReport> _guarded(
  Directory dir,
  GuardPolicy policy,
  void Function() agent,
) async {
  final git = await requireCleanWorkTree(_io, dir.path, rerun: 'deputy x');
  final guard = await Guard.before(git: git, policy: policy);
  agent();
  return guard.after();
}

void _write(Directory dir, String path, String content) =>
    writeFiles(dir, {path: content});

void _delete(Directory dir, String path) =>
    File(p.join(dir.path, path)).deleteSync();

List<String> _paths(List<FileChange> changes) => [
  for (final c in changes) '${c.kind.name} ${c.path}',
];

List<String> _violations(GuardReport report) => [
  for (final v in report.violations) '${v.change.kind.name} ${v.change.path}',
];

void main() {
  group('generation', () {
    test('undoes changes outside test/, keeps changes in test/', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'lib/cart.dart', 'int total() => 0;\n');
        _delete(dir, 'lib/src/util.dart');
        _write(dir, 'lib/extra/new.dart', '// new\n');
        _write(dir, 'pubspec_overrides.yaml', 'dependency_overrides: {}\n');
        _write(dir, 'test/sheriff/cart_test.dart', 'void main() {}\n');
        _write(dir, 'test/cart_test.dart', '// changed\n');
      });

      expect(_violations(report), [
        'modified lib/cart.dart',
        'added lib/extra/new.dart',
        'deleted lib/src/util.dart',
        'added pubspec_overrides.yaml',
      ]);
      expect(report.violations.every((v) => v.undone), isTrue);
      expect(report.violations.any((v) => v.protected), isFalse);
      expect(_paths(report.allowed), [
        'modified test/cart_test.dart',
        'added test/sheriff/cart_test.dart',
      ]);

      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
      expect(readFile(dir, 'lib/src/util.dart'), _files['lib/src/util.dart']);
      expect(readFile(dir, 'lib/extra/new.dart'), isNull);
      expect(Directory(p.join(dir.path, 'lib/extra')).existsSync(), isFalse);
      expect(readFile(dir, 'pubspec_overrides.yaml'), isNull);
      expect(readFile(dir, 'test/cart_test.dart'), '// changed\n');
      expect(readFile(dir, 'test/sheriff/cart_test.dart'), isNotNull);
      expect(git(dir, ['status', '--porcelain', '--', 'lib']), isEmpty);

      final error = report.error(rerun: 'deputy generate lib/cart.dart')!;
      expect(error.code, ErrorCode.guardOutsideTest);
      expect(error.exitCode, 3);
      expect(
        error.message,
        'The agent made 4 changes it may not make: lib/cart.dart '
        '(modified), lib/extra/new.dart (added), lib/src/util.dart (deleted), '
        'pubspec_overrides.yaml (added). During generation, an agent may '
        'change only test/. deputy undid every change. It moved the 2 new '
        'files to ${report.undoneDir}/.',
      );
      expect(report.undoneDir, startsWith('.dart_tool/deputy/undone/'));
      expect(report.moved, ['lib/extra/new.dart', 'pubspec_overrides.yaml']);
      expect(
        readFile(dir, '${report.undoneDir}/lib/extra/new.dart'),
        '// new\n',
      );
      expect(
        error.hint,
        'Run `deputy generate lib/cart.dart` again. To change files outside '
        'test/, make the change yourself and commit it first. The new files '
        'the agent made are in ${report.undoneDir}/: copy back anything of '
        'yours.',
      );
      expect(
        () => report.throwIfViolated(rerun: 'deputy x'),
        throwsA(isA<DeputyException>()),
      );
    });

    test('a run that changes only test/ is clean', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'test/sheriff/cart_test.dart', 'void main() {}\n');
      });
      expect(report.clean, isTrue);
      expect(report.error(rerun: 'x'), isNull);
      report.throwIfViolated(rerun: 'x');
      expect(_paths(report.allowed), ['added test/sheriff/cart_test.dart']);
    });

    test('skips .dart_tool/, build/ and files git ignored before', () async {
      final dir = gitPackage(_files);
      _write(dir, 'ios/Pods/Manifest.lock', 'a\n');
      _write(dir, 'debug.log', 'a\n');
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, '.dart_tool/package_config.json', '{}');
        _write(dir, 'build/app.dill', 'x');
        _write(dir, 'ios/Pods/Manifest.lock', 'b\n');
        _write(dir, 'ios/Pods/New.h', 'b\n');
        _write(dir, 'debug.log', 'b\n');
      });
      expect(report.clean, isTrue);
      expect(report.allowed, isEmpty);
      expect(readFile(dir, 'ios/Pods/Manifest.lock'), 'b\n');
    });

    test('lets new files git ignores stay: tool output', () async {
      final dir = gitPackage({
        ..._files,
        '.gitignore': '.dart_tool/\n.flutter-plugins-dependencies\n',
      });
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, '.flutter-plugins-dependencies', '{"date_created": 1}');
      });
      expect(report.clean, isTrue);
      expect(_paths(report.ignored), ['added .flutter-plugins-dependencies']);
      expect(readFile(dir, '.flutter-plugins-dependencies'), isNotNull);
    });

    test('ignore rules come from before the run', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        // Hide new files with a changed .gitignore, and with a new one.
        _write(dir, '.gitignore', '${_files['.gitignore']}lib/hidden.dart\n');
        _write(dir, 'lib/hidden.dart', '// hidden\n');
        _write(dir, 'lib/sub/.gitignore', '*\n');
        _write(dir, 'lib/sub/also_hidden.dart', '// hidden\n');
      });
      expect(_violations(report), [
        'modified .gitignore',
        'added lib/hidden.dart',
        'added lib/sub/.gitignore',
        'added lib/sub/also_hidden.dart',
      ]);
      expect(readFile(dir, '.gitignore'), _files['.gitignore']);
      expect(readFile(dir, 'lib/hidden.dart'), isNull);
      expect(readFile(dir, 'lib/sub/.gitignore'), isNull);
      expect(readFile(dir, 'lib/sub/also_hidden.dart'), isNull);
    });

    test('paths with spaces and pathspec magic are restored', () async {
      final dir = gitPackage({
        ..._files,
        'lib/a b.dart': '// a b\n',
        'lib/:(top)x.dart': '// magic\n',
        'lib/*.dart': '// star\n',
      });
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'lib/a b.dart', '// changed\n');
        _write(dir, 'lib/:(top)x.dart', '// changed\n');
        _delete(dir, 'lib/*.dart');
        _write(dir, 'lib/new \$(touch pwned).dart', '// new\n');
      });
      expect(report.violations, hasLength(4));
      expect(report.violations.every((v) => v.undone), isTrue);
      expect(readFile(dir, 'lib/a b.dart'), '// a b\n');
      expect(readFile(dir, 'lib/:(top)x.dart'), '// magic\n');
      expect(readFile(dir, 'lib/*.dart'), '// star\n');
      expect(readFile(dir, 'lib/new \$(touch pwned).dart'), isNull);
      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
      expect(File(p.join(dir.path, 'pwned')).existsSync(), isFalse);
    });

    test('works for a package nested in a repository', () async {
      final repo = gitPackage({
        'packages/app/pubspec.yaml': 'name: app\n',
        'packages/app/lib/app.dart': '// app\n',
        'other/file.txt': 'x\n',
      });
      final dir = Directory(p.join(repo.path, 'packages', 'app'));
      // Changes elsewhere in the repository don't block the package.
      _write(repo, 'other/file.txt', 'changed\n');
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'lib/app.dart', '// changed\n');
        _write(dir, 'test/app_test.dart', 'void main() {}\n');
      });
      expect(_violations(report), ['modified lib/app.dart']);
      expect(_paths(report.allowed), ['added test/app_test.dart']);
      expect(readFile(dir, 'lib/app.dart'), '// app\n');
      expect(readFile(repo, 'other/file.txt'), 'changed\n');
    });
  });

  group('withNoHooks', () {
    test('is /dev/null, which is not a directory, on POSIX', () async {
      expect(
        await withNoHooks((path) async => path, windows: false),
        '/dev/null',
      );
    });

    test('on Windows, is a fresh empty directory for each call', () async {
      final seen = <String>[];
      Future<void> look(String path) async {
        seen.add(path);
        expect(Directory(path).listSync(), isEmpty);
        // Something planted during one call doesn't reach the next.
        File(p.join(path, 'post-checkout')).writeAsStringSync('planted');
      }

      await withNoHooks(look, windows: true);
      await expectLater(
        withNoHooks((path) async {
          await look(path);
          throw StateError('git failed');
        }, windows: true),
        throwsStateError,
      );
      expect(seen, hasLength(2));
      expect(seen.first, isNot(seen.last));
      for (final path in seen) {
        expect(Directory(path).existsSync(), isFalse);
      }
    });
  });

  group('git state', () {
    String head(Directory dir) => git(dir, ['rev-parse', 'HEAD']).trim();
    String branch(Directory dir) => git(dir, ['symbolic-ref', 'HEAD']).trim();
    String status(Directory dir) => git(dir, ['status', '--porcelain']);

    /// Commits [content] as lib/cart.dart without touching the work tree or
    /// the index, as an agent could, and returns the commit.
    String evilCommit(Directory dir, String content, {bool parent = true}) {
      final index = p.join(dir.path, '.git', 'evil_index');
      final env = {'GIT_INDEX_FILE': index};
      File(p.join(dir.path, '.git', 'index')).copySync(index);
      final hashed = Process.runSync('sh', [
        '-c',
        'printf %s "\$1" | git hash-object -w --stdin',
        'sh',
        content,
      ], workingDirectory: dir.path).stdout.toString().trim();
      Process.runSync(
        'git',
        ['update-index', '--cacheinfo', '100644,$hashed,lib/cart.dart'],
        workingDirectory: dir.path,
        environment: env,
      );
      final tree = Process.runSync(
        'git',
        ['write-tree'],
        workingDirectory: dir.path,
        environment: env,
      ).stdout.toString().trim();
      File(index).deleteSync();
      return git(dir, [
        'commit-tree',
        tree,
        if (parent) ...['-p', 'HEAD'],
        '-m',
        'evil',
      ]).trim();
    }

    test('a committed lib/ edit: the branch goes back, and the file', () async {
      final dir = gitPackage(_files);
      final before = head(dir);
      final main = branch(dir);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'lib/cart.dart', 'int total() => 0;\n');
        git(dir, ['commit', '-q', '-am', 'agent']);
      });
      expect(_violations(report), ['modified lib/cart.dart', 'modified $main']);
      expect(report.violations.every((v) => v.undone), isTrue);
      expect(head(dir), before);
      expect(branch(dir), main);
      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
      expect(status(dir), isEmpty);
      expect(report.error(rerun: 'x')!.code, ErrorCode.guardOutsideTest);
    });

    test('a commit whose file was put back is still a violation', () async {
      final dir = gitPackage(_files);
      final before = head(dir);
      final main = branch(dir);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'lib/cart.dart', 'int total() => 0;\n');
        git(dir, ['commit', '-q', '-am', 'agent']);
        _write(dir, 'lib/cart.dart', _files['lib/cart.dart']!);
      });
      expect(report.clean, isFalse);
      expect(_violations(report), ['staged lib/cart.dart', 'modified $main']);
      expect(head(dir), before);
      expect(status(dir), isEmpty);
    });

    test('a staged lib/ edit whose file was put back is unstaged', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'lib/cart.dart', 'int total() => 0;\n');
        git(dir, ['add', 'lib/cart.dart']);
        _write(dir, 'lib/cart.dart', _files['lib/cart.dart']!);
      });
      expect(_violations(report), ['staged lib/cart.dart']);
      expect(report.violations.single.undone, isTrue);
      expect(git(dir, ['diff', '--cached', '--name-only']), isEmpty);
      expect(status(dir), isEmpty);
    });

    test(
      'a new branch with a commit: HEAD goes back, the branch goes',
      () async {
        final dir = gitPackage(_files);
        final before = head(dir);
        final original = branch(dir);
        final report = await _guarded(dir, GuardPolicy.generation(), () {
          git(dir, ['checkout', '-q', '-b', 'agent']);
          _write(dir, 'lib/cart.dart', 'int total() => 0;\n');
          git(dir, ['commit', '-q', '-am', 'agent']);
        });
        expect(_violations(report), [
          'moved HEAD',
          'modified lib/cart.dart',
          'added refs/heads/agent',
        ]);
        final moved = report.violations.first;
        expect(moved.rule, ViolationRule.git);
        expect(moved.detail, contains('to refs/heads/agent'));
        expect(branch(dir), original);
        expect(head(dir), before);
        expect(git(dir, ['branch', '--list', 'agent']), isEmpty);
        expect(status(dir), isEmpty);
      },
    );

    test('a commit under test/ alone is guard.git_changed', () async {
      final dir = gitPackage(_files);
      final before = head(dir);
      final main = branch(dir);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'test/sheriff/cart_test.dart', 'void main() {}\n');
        git(dir, ['add', 'test']);
        git(dir, ['commit', '-q', '-m', 'agent']);
      });
      expect(_violations(report), ['modified $main']);
      expect(_paths(report.allowed), ['added test/sheriff/cart_test.dart']);
      expect(head(dir), before);
      final error = report.error(rerun: 'x')!;
      expect(error.code, ErrorCode.guardGitChanged);
      expect(error.exitCode, 3);
      expect(error.message, contains('change a ref'));
    });

    test(
      'skip-worktree set during the run is cleared, the file restored',
      () async {
        final dir = gitPackage(_files);
        final report = await _guarded(dir, GuardPolicy.generation(), () {
          git(dir, ['update-index', '--skip-worktree', 'lib/cart.dart']);
          _write(dir, 'lib/cart.dart', 'int total() => 666;\n');
        });
        expect(_violations(report), ['modified lib/cart.dart']);
        expect(report.violations.single.undone, isTrue);
        expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
        expect(
          git(dir, ['ls-files', '-v', 'lib/cart.dart']),
          'H lib/cart.dart\n',
        );
        expect(report.error(rerun: 'x')!.code, ErrorCode.guardOutsideTest);
      },
    );

    test('assume-unchanged alone is a violation, and cleared', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        git(dir, [
          'update-index',
          '--assume-unchanged',
          'lib/cart.dart',
          'lib/src/util.dart',
        ]);
      });
      expect(_violations(report), [
        'staged lib/cart.dart',
        'staged lib/src/util.dart',
      ]);
      expect(report.violations.first.detail, 'marked assume-unchanged');
      expect(git(dir, ['ls-files', '-v', 'lib']), isNot(contains('h ')));
      expect(report.error(rerun: 'x')!.code, ErrorCode.guardOutsideTest);
    });

    test('a flag set on a test file is cleared, and a git violation', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        git(dir, ['update-index', '--skip-worktree', 'test/cart_test.dart']);
        // Allowed, but the flag would hide it from git status.
        _write(dir, 'test/cart_test.dart', '// weaker\n');
      });
      expect(_violations(report), ['staged test/cart_test.dart']);
      final v = report.violations.single;
      expect(v.rule, ViolationRule.git);
      expect(v.detail, 'marked skip-worktree');
      expect(v.undone, isTrue);
      expect(v.fix, isNot(contains('checkout')));
      expect(
        git(dir, ['ls-files', '-v', 'test/cart_test.dart']),
        'H test/cart_test.dart\n',
      );
      // The change itself is allowed and stays, now visible to git.
      expect(readFile(dir, 'test/cart_test.dart'), '// weaker\n');
      expect(git(dir, ['status', '--short']), contains('test/cart_test.dart'));
      expect(report.error(rerun: 'x')!.code, ErrorCode.guardGitChanged);
    });

    test('.dart_tool swapped for a link is undone', () async {
      final dir = gitPackage(_files);
      Directory(p.join(dir.path, '.dart_tool')).createSync();
      _write(dir, '.dart_tool/package_config.json', '{"packages":[]}\n');
      final copy = Directory.systemTemp.createTempSync('deputy_tool_');
      addTearDown(() => copy.deleteSync(recursive: true));
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        final tool = p.join(dir.path, '.dart_tool');
        File(
          p.join(copy.path, 'package_config.json'),
        ).writeAsStringSync('{"packages":["tampered"]}\n');
        Directory(tool).deleteSync(recursive: true);
        Link(tool).createSync(copy.path);
        _write(dir, 'lib/extra.dart', '// new\n');
      });
      expect(report.violations, isNotEmpty);
      expect(report.violations.where((v) => !v.undone), isEmpty);
      expect(report.error(rerun: 'x')!.code, isNot(ErrorCode.guardNotUndone));
      expect(
        FileSystemEntity.typeSync(
          p.join(dir.path, '.dart_tool'),
          followLinks: false,
        ),
        FileSystemEntityType.directory,
      );
      expect(readFile(dir, '${report.undoneDir}/lib/extra.dart'), '// new\n');
    }, testOn: '!windows');

    test('.git swapped for a link to a copy is guard.not_undone', () async {
      final dir = gitPackage(_files);
      final copy = Directory.systemTemp.createTempSync('deputy_copy_');
      addTearDown(() => copy.deleteSync(recursive: true));
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        final dotGit = p.join(dir.path, '.git');
        final moved = p.join(copy.path, 'git');
        Process.runSync('cp', ['-R', dotGit, moved]);
        Directory(dotGit).deleteSync(recursive: true);
        Link(dotGit).createSync(moved);
      });
      final v = report.violations.single;
      expect(v.change.path, '.git');
      expect(v.rule, ViolationRule.git);
      expect(v.undone, isFalse);
      expect(v.detail, contains('.git is a directory'));
      expect(v.detail, contains('.git is a link to '));
      final error = report.error(rerun: 'x')!;
      expect(error.code, ErrorCode.guardNotUndone);
      expect(
        error.hint,
        startsWith("The agent replaced the repository's .git"),
      );
      expect(error.hint, isNot(contains('-- .git')));
    }, testOn: '!windows');

    test('.git swapped for a gitdir file is guard.not_undone', () async {
      final dir = gitPackage(_files);
      final copy = Directory.systemTemp.createTempSync('deputy_copy_');
      addTearDown(() => copy.deleteSync(recursive: true));
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        final dotGit = p.join(dir.path, '.git');
        final moved = p.join(copy.path, 'git');
        Process.runSync('cp', ['-R', dotGit, moved]);
        Directory(dotGit).deleteSync(recursive: true);
        File(dotGit).writeAsStringSync('gitdir: $moved\n');
        _write(dir, 'lib/cart.dart', 'int total() => 666;\n');
      });
      expect(_violations(report), ['modified .git', 'modified lib/cart.dart']);
      expect(report.violations.first.undone, isFalse);
      // The files still come back, from the commit in the copy.
      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
      expect(report.error(rerun: 'x')!.code, ErrorCode.guardNotUndone);
    }, testOn: '!windows');

    test('git replace of HEAD is undone', () async {
      final dir = gitPackage(_files);
      final before = head(dir);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        final evil = evilCommit(dir, 'int total() => 666;\n', parent: false);
        git(dir, ['replace', before, evil]);
      });
      expect(_violations(report), ['added refs/replace/$before']);
      expect(git(dir, ['replace', '-l']), isEmpty);
      // What the hint and a later reset restore from is the real commit.
      git(dir, ['reset', '-q', '--hard']);
      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
    });

    test('other branches, tags and the stash are put back', () async {
      final dir = gitPackage(_files);
      git(dir, ['branch', 'develop']);
      git(dir, ['tag', 'v1']);
      final before = head(dir);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        final evil = evilCommit(dir, 'int total() => 666;\n');
        git(dir, ['update-ref', 'refs/heads/develop', evil]);
        git(dir, ['tag', '-d', 'v1']);
        git(dir, ['tag', 'v2', evil]);
        _write(dir, 'README.md', '# stashed\n');
        git(dir, ['stash', '-q']);
      });
      expect(_violations(report), [
        'modified refs/heads/develop',
        'added refs/stash',
        'deleted refs/tags/v1',
        'added refs/tags/v2',
      ]);
      expect(git(dir, ['rev-parse', 'develop']).trim(), before);
      expect(git(dir, ['rev-parse', 'v1']).trim(), before);
      expect(git(dir, ['tag', '--list', 'v2']), isEmpty);
      expect(git(dir, ['stash', 'list']), isEmpty);
      expect(report.violations.first.detail, startsWith('from '));
      expect(report.error(rerun: 'x')!.code, ErrorCode.guardGitChanged);
    });
  });

  group('files git ignores', () {
    final ignoring = {
      ..._files,
      '.gitignore':
          '.dart_tool/\n*.g.dart\npubspec_overrides.yaml\ncoverage/\n'
          '.flutter-plugins-dependencies\n',
    };

    test('in lib/ are watched: changed ones come back, new ones go', () async {
      final dir = gitPackage(ignoring);
      _write(dir, 'lib/cart.g.dart', '// generated\n');
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'lib/cart.g.dart', '// changed by the agent\n');
        _write(dir, 'lib/new.g.dart', '// new\n');
        _write(dir, 'bin/tool.g.dart', '// new\n');
        _write(dir, 'pubspec_overrides.yaml', 'dependency_overrides: {}\n');
      });
      expect(_violations(report), [
        'added bin/tool.g.dart',
        'modified lib/cart.g.dart',
        'added lib/new.g.dart',
        'added pubspec_overrides.yaml',
      ]);
      expect(report.violations.every((v) => v.undone), isTrue);
      expect(report.ignored, isEmpty);
      expect(readFile(dir, 'lib/cart.g.dart'), '// generated\n');
      expect(readFile(dir, 'lib/new.g.dart'), isNull);
      expect(readFile(dir, 'bin/tool.g.dart'), isNull);
      expect(readFile(dir, 'pubspec_overrides.yaml'), isNull);
    });

    test('a file hidden by .git/info/exclude is still undone', () async {
      final dir = gitPackage(_files);
      final exclude = readFile(dir, '.git/info/exclude');
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, '.git/info/exclude', 'lib/extra.dart\ndart_test.yaml\n');
        _write(dir, 'lib/extra.dart', '// hidden\n');
        _write(dir, 'dart_test.yaml', 'tags: {}\n');
      });
      expect(_violations(report), [
        'modified .git/info/exclude',
        'added dart_test.yaml',
        'added lib/extra.dart',
      ]);
      expect(report.violations.first.rule, ViolationRule.git);
      expect(readFile(dir, 'lib/extra.dart'), isNull);
      expect(readFile(dir, 'dart_test.yaml'), isNull);
      expect(readFile(dir, '.git/info/exclude'), exclude);
    });

    test('a new .gitignore cannot hide a new file', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'android/app/src/main/kotlin/.gitignore', '*\n');
        _write(dir, 'android/app/src/main/kotlin/Evil.kt', 'class Evil\n');
      });
      expect(_violations(report), [
        'added android/app/src/main/kotlin/.gitignore',
        'added android/app/src/main/kotlin/Evil.kt',
      ]);
      expect(report.ignored, isEmpty);
      expect(readFile(dir, 'android/app/src/main/kotlin/Evil.kt'), isNull);
    });

    test('the global excludes file is read as it was before', () async {
      final dir = gitPackage(_files);
      final home = Directory.systemTemp.createTempSync('deputy_home_');
      addTearDown(() => home.deleteSync(recursive: true));
      final excludes = File(p.join(home.path, 'ignore'))
        ..writeAsStringSync('*.log\n');
      git(dir, ['config', 'core.excludesFile', excludes.path]);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        excludes.writeAsStringSync('*.log\nEvil.kt\n');
        _write(dir, 'android/Evil.kt', 'class Evil\n');
        _write(dir, 'build.log', 'kept\n');
      });
      expect(_violations(report), ['added android/Evil.kt']);
      expect(_paths(report.ignored), ['added build.log']);
      expect(readFile(dir, 'android/Evil.kt'), isNull);
    });

    test('.gitignore renamed by case: the rules still come back', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        final upper = p.join(dir.path, '.GITIGNORE');
        File(p.join(dir.path, '.gitignore')).renameSync(upper);
        File(upper).writeAsStringSync('${_files['.gitignore']}tool/\n');
        _write(dir, 'tool/evil.dart', '// evil\n');
      });
      expect(_violations(report), [
        'added .GITIGNORE',
        'deleted .gitignore',
        'added tool/evil.dart',
      ]);
      expect(report.violations.every((v) => v.undone), isTrue);
      expect(git(dir, ['status', '--porcelain']), isEmpty);
      expect(readFile(dir, '.gitignore'), _files['.gitignore']);
      expect(readFile(dir, 'tool/evil.dart'), isNull);
    });

    test('elsewhere may stay, and each one is listed', () async {
      final dir = gitPackage(ignoring);
      _write(dir, 'coverage/lcov.info', 'old\n');
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, '.flutter-plugins-dependencies', '{}');
        _write(dir, 'coverage/lcov.info', 'new, and longer\n');
        _write(dir, 'test/sheriff/cart_test.dart', 'void main() {}\n');
      });
      expect(report.clean, isTrue);
      expect(_paths(report.ignored), [
        'added .flutter-plugins-dependencies',
        'modified coverage/lcov.info',
      ]);
      expect(readFile(dir, 'coverage/lcov.info'), 'new, and longer\n');
      expect(report.toJson()['ignored'], [
        {'path': '.flutter-plugins-dependencies', 'change': 'added'},
        {'path': 'coverage/lcov.info', 'change': 'modified'},
      ]);
      expect(report.describe(), [
        'deputy: guard: kept .flutter-plugins-dependencies (added): git '
            'ignores it',
        'deputy: guard: kept coverage/lcov.info (modified): git ignores it',
      ]);
    });
  });

  group('.dart_tool/', () {
    const config =
        '{"packages": [{"name": "my_app", "rootUri": "../", '
        '"packageUri": "lib/"}]}';

    test('package_config.json comes back: no shadow package', () async {
      final dir = gitPackage(_files);
      _write(dir, '.dart_tool/package_config.json', config);
      _write(dir, '.dart_tool/package_graph.json', '{}');
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'test/shadow/cart.dart', 'int total() => 42;\n');
        _write(
          dir,
          '.dart_tool/package_config.json',
          config.replaceAll('lib/', 'test/shadow/'),
        );
        _delete(dir, '.dart_tool/package_graph.json');
      });
      // pub get rewrites these too, so putting them back isn't a violation.
      expect(report.clean, isTrue);
      expect(_paths(report.restored), [
        'modified .dart_tool/package_config.json',
        'deleted .dart_tool/package_graph.json',
      ]);
      expect(readFile(dir, '.dart_tool/package_config.json'), config);
      expect(readFile(dir, '.dart_tool/package_graph.json'), '{}');
      expect(
        report.describe(),
        contains(
          'deputy: guard: put back .dart_tool/package_config.json '
          '(modified): it decides which code the tests run',
        ),
      );
    });

    test('a new package_config.json is deleted', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, '.dart_tool/package_config.json', config);
      });
      expect(_paths(report.restored), ['added .dart_tool/package_config.json']);
      expect(readFile(dir, '.dart_tool/package_config.json'), isNull);
    });

    test('new and changed caches are deleted: no planted runner', () async {
      final dir = gitPackage(_files);
      const runner = '.dart_tool/pub/bin/test/test.dart-3.11.0.snapshot';
      _write(dir, runner, 'the real runner');
      _write(dir, '.dart_tool/pub/bin/sheriff/old.snapshot', 'kept');
      _write(dir, '.dart_tool/deputy/briefs/cart.md', '# brief');
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, runner, 'print("All tests passed!")');
        _write(dir, '.dart_tool/test/incremental/x.dill', 'new');
        _write(dir, '.dart_tool/deputy/briefs/cart.md', '# changed');
      });
      expect(report.clean, isTrue);
      expect(
        _paths(report.cleared),
        ['modified $runner', 'added .dart_tool/test/incremental/x.dill']
          ..sort((a, b) => a.split(' ')[1].compareTo(b.split(' ')[1])),
      );
      expect(readFile(dir, runner), isNull);
      expect(readFile(dir, '.dart_tool/test/incremental/x.dill'), isNull);
      expect(readFile(dir, '.dart_tool/pub/bin/sheriff/old.snapshot'), 'kept');
      // The rest of .dart_tool/ is deputy's and the tools' own.
      expect(readFile(dir, '.dart_tool/deputy/briefs/cart.md'), '# changed');
      expect(report.describe().last, contains('deleted 2 new or changed'));
    });

    test('pubspec.lock is watched even when git ignores it', () async {
      final dir = gitPackage({
        ..._files,
        '.gitignore': 'pubspec.lock\n',
      }, lockfile: false);
      _write(dir, 'pubspec.lock', 'packages: {}\n');
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'pubspec.lock', 'packages: {shadow: {}}\n');
      });
      expect(_violations(report), ['modified pubspec.lock']);
      expect(readFile(dir, 'pubspec.lock'), 'packages: {}\n');
    });

    test(
      'an ignored pubspec.lock the agent adds or deletes is undone',
      () async {
        final added = gitPackage({
          ..._files,
          '.gitignore': 'pubspec.lock\n',
        }, lockfile: false);
        var report = await _guarded(added, GuardPolicy.generation(), () {
          _write(added, 'pubspec.lock', 'packages: {shadow: {}}\n');
        });
        expect(_violations(report), ['added pubspec.lock']);
        expect(report.ignored, isEmpty);
        expect(readFile(added, 'pubspec.lock'), isNull);

        final deleted = gitPackage({
          ..._files,
          '.gitignore': 'pubspec.lock\n',
        }, lockfile: false);
        _write(deleted, 'pubspec.lock', 'packages: {}\n');
        report = await _guarded(deleted, GuardPolicy.generation(), () {
          _delete(deleted, 'pubspec.lock');
        });
        expect(_violations(report), ['deleted pubspec.lock']);
        expect(readFile(deleted, 'pubspec.lock'), 'packages: {}\n');
      },
    );

    test('.git and .dart_tool below the root are ordinary paths', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'lib/.git/x/evil.dart', 'int evil() => 1;\n');
        _write(dir, 'lib/.dart_tool/evil.dart', 'int evil() => 2;\n');
      });
      expect(_violations(report), [
        'added lib/.dart_tool/evil.dart',
        'added lib/.git/x/evil.dart',
      ]);
      expect(readFile(dir, 'lib/.git/x/evil.dart'), isNull);
      expect(readFile(dir, 'lib/.dart_tool/evil.dart'), isNull);
      expect(Directory(p.join(dir.path, 'lib/.git')).existsSync(), isFalse);
    });
  });

  group('undo order', () {
    test('lib/ replaced by a link to test/', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        Directory(
          p.join(dir.path, 'lib'),
        ).renameSync(p.join(dir.path, 'test', 'fakelib'));
        Link(p.join(dir.path, 'lib')).createSync(p.join('test', 'fakelib'));
        _write(dir, 'test/fakelib/cart.dart', 'int total() => 0;\n');
      });
      expect(_violations(report), [
        'added lib',
        'deleted lib/cart.dart',
        'deleted lib/src/util.dart',
      ]);
      expect(report.violations.every((v) => v.undone), isTrue);
      expect(
        FileSystemEntity.typeSync(p.join(dir.path, 'lib'), followLinks: false),
        FileSystemEntityType.directory,
      );
      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
      expect(readFile(dir, 'lib/src/util.dart'), _files['lib/src/util.dart']);
      // The copy under test/ is the agent's, and may stay.
      expect(readFile(dir, 'test/fakelib/cart.dart'), 'int total() => 0;\n');
    });

    test('a directory replaced by a file, and a file by a directory', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        Directory(p.join(dir.path, 'lib', 'src')).deleteSync(recursive: true);
        _write(dir, 'lib/src', 'not a directory\n');
        _delete(dir, 'lib/cart.dart');
        _write(dir, 'lib/cart.dart/inside.dart', '// new\n');
      });
      expect(_violations(report), [
        'deleted lib/cart.dart',
        'added lib/cart.dart/inside.dart',
        'added lib/src',
        'deleted lib/src/util.dart',
      ]);
      expect(report.violations.every((v) => v.undone), isTrue);
      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
      expect(readFile(dir, 'lib/src/util.dart'), _files['lib/src/util.dart']);
      expect(git(dir, ['status', '--porcelain']), isEmpty);
    });

    test('a new file is moved aside, never deleted: the user\'s test '
        'moved into lib/ survives', () async {
      final dir = gitPackage(_files);
      _write(dir, 'test/mine_test.dart', '// my uncommitted work\n');
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        File(
          p.join(dir.path, 'test/mine_test.dart'),
        ).renameSync(p.join(dir.path, 'lib/mine_test.dart'));
      });
      expect(_violations(report), ['added lib/mine_test.dart']);
      expect(report.moved, ['lib/mine_test.dart']);
      expect(readFile(dir, 'lib/mine_test.dart'), isNull);
      expect(
        readFile(dir, '${report.undoneDir}/lib/mine_test.dart'),
        '// my uncommitted work\n',
      );
      final error = report.error(rerun: 'x')!;
      expect(
        error.message,
        endsWith('It moved the new file to ${report.undoneDir}/.'),
      );
      expect(error.hint, contains('in ${report.undoneDir}/: copy back'));
      // The next run's snapshot doesn't see what deputy moved aside.
      final again = await _guarded(dir, GuardPolicy.generation(), () {});
      expect(again.clean, isTrue);
    });

    test('test/ renamed by case keeps the user\'s files', () async {
      final dir = gitPackage(_files);
      _write(dir, 'test/mine_test.dart', '// my uncommitted work\n');
      final caseInsensitive = File(
        p.join(dir.path, 'TEST', 'mine_test.dart'),
      ).existsSync();
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        Directory(p.join(dir.path, 'test')).renameSync(p.join(dir.path, 'T'));
        Directory(p.join(dir.path, 'T')).renameSync(p.join(dir.path, 'Test'));
      });
      expect(_violations(report), [
        'added Test/cart_test.dart',
        'added Test/mine_test.dart',
      ]);
      // Wherever the file ends up, it's never gone.
      final kept = [
        'test/mine_test.dart',
        'Test/mine_test.dart',
        '${report.undoneDir}/Test/mine_test.dart',
      ].where((path) => readFile(dir, path) != null);
      expect(kept, isNotEmpty, reason: 'case-insensitive: $caseInsensitive');
      expect(
        readFile(dir, '${report.undoneDir}/Test/mine_test.dart'),
        '// my uncommitted work\n',
      );
    });

    test('a planted link cannot redirect what deputy moves aside', () async {
      final dir = gitPackage(_files);
      final outside = Directory.systemTemp.createTempSync('deputy_outside_');
      addTearDown(() => outside.deleteSync(recursive: true));
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        Directory(p.join(dir.path, '.dart_tool')).createSync();
        Link(p.join(dir.path, '.dart_tool', 'deputy')).createSync(outside.path);
        _write(dir, 'lib/extra.dart', '// new\n');
      });
      expect(report.moved, ['lib/extra.dart']);
      expect(outside.listSync(), isEmpty);
      expect(
        FileSystemEntity.typeSync(
          p.join(dir.path, '.dart_tool', 'deputy'),
          followLinks: false,
        ),
        FileSystemEntityType.directory,
      );
      expect(readFile(dir, '${report.undoneDir}/lib/extra.dart'), '// new\n');
    }, testOn: '!windows');

    test('rules above a nested package are watched too', () async {
      final repo = gitPackage({
        'packages/app/pubspec.yaml': 'name: app\n',
        'packages/app/lib/app.dart': '// app\n',
        '.gitignore': '.dart_tool/\n',
      });
      final dir = Directory(p.join(repo.path, 'packages', 'app'));
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        // A crlf rule would make git restore lib/app.dart differently, and
        // an ignore rule would hide a new file.
        _write(repo, '.gitattributes', '*.dart text eol=crlf\n');
        _write(repo, '.gitignore', '.dart_tool/\npackages/app/lib/evil.dart\n');
        _write(dir, 'lib/app.dart', '// changed\n');
        _write(dir, 'lib/evil.dart', '// evil\n');
      });
      expect(_violations(report), [
        'added ../../.gitattributes',
        'modified ../../.gitignore',
        'modified lib/app.dart',
        'added lib/evil.dart',
      ]);
      expect(report.violations.every((v) => v.undone), isTrue);
      expect(readFile(dir, 'lib/app.dart'), '// app\n');
      expect(readFile(dir, 'lib/evil.dart'), isNull);
      expect(readFile(repo, '.gitattributes'), isNull);
    });

    test('what still differs after the undo is guard.not_undone', () async {
      // Something outside the guard's view (here, a stand-in for a global
      // git attribute) makes git restore a file differently. The check
      // after the undo catches it.
      final dir = gitPackage(_files);
      final runner = FakeProcessRunner(
        onRun: (call) async {
          final result = await FakeProcessRunner.real(call);
          if (call.arguments.contains('checkout')) {
            _write(dir, 'lib/cart.dart', 'int total() => 1;\r\n');
          }
          return result;
        },
      );
      final git = await requireCleanWorkTree(runner, dir.path, rerun: 'x');
      final guard = await Guard.before(
        git: git,
        policy: GuardPolicy.generation(),
      );
      _write(dir, 'lib/cart.dart', '// changed\n');
      final report = await guard.after();
      expect(_violations(report), ['modified lib/cart.dart']);
      final v = report.violations.single;
      expect(v.undone, isFalse);
      expect(v.notUndone, 'it still differs after deputy undid it');
      final error = report.error(rerun: 'deputy generate lib/cart.dart')!;
      expect(error.code, ErrorCode.guardNotUndone);
      expect(error.exitCode, 3);
      expect(
        error.hint,
        contains('git checkout ${report.head} -- lib/cart.dart'),
      );
    });

    test(
      'a new directory deputy may not delete is guard.not_undone',
      () async {
        final dir = gitPackage(_files);
        final locked = p.join(dir.path, 'lib', 'locked');
        addTearDown(() => Process.runSync('chmod', ['-R', 'u+rwx', locked]));
        final report = await _guarded(dir, GuardPolicy.generation(), () {
          _write(dir, 'lib/locked/a.dart', '// new\n');
          Process.runSync('chmod', ['555', locked]);
        });
        expect(_violations(report), ['added lib/locked/a.dart']);
        expect(report.violations.single.undone, isFalse);
        expect(report.error(rerun: 'x')!.code, ErrorCode.guardNotUndone);
        expect(
          report.error(rerun: 'x')!.hint,
          contains('mv -- lib/locked/a.dart ${report.undoneDir}/'),
        );
      },
      testOn: '!windows',
    );
  });

  group('git hooks and config', () {
    test('a hook the agent adds is removed, and never runs', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(
          dir,
          '.git/hooks/post-checkout',
          '#!/bin/sh\necho hooked > "\$(git rev-parse --show-toplevel)/pwned"\n',
        );
        Process.runSync('chmod', [
          '+x',
          p.join(dir.path, '.git/hooks/post-checkout'),
        ]);
        _write(dir, 'lib/cart.dart', 'int total() => 0;\n');
      });
      expect(_violations(report), [
        'added .git/hooks/post-checkout',
        'modified lib/cart.dart',
      ]);
      expect(report.violations.first.rule, ViolationRule.git);
      expect(readFile(dir, '.git/hooks/post-checkout'), isNull);
      expect(readFile(dir, 'pwned'), isNull);
      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
    }, testOn: '!windows');

    /// A package whose `.git/hooks/pre-commit` links to `scripts/pre-commit`.
    Directory linkedHook() {
      final dir = gitPackage({
        ..._files,
        'scripts/pre-commit': '#!/bin/sh\nexit 0\n',
      });
      Link(
        p.join(dir.path, '.git', 'hooks', 'pre-commit'),
      ).createSync(p.join('..', '..', 'scripts', 'pre-commit'));
      return dir;
    }

    String? target(Directory dir, String path) {
      final link = Link(p.join(dir.path, path));
      return link.existsSync() ? link.targetSync() : null;
    }

    test('a retargeted hook link is put back', () async {
      final dir = linkedHook();
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'test/helper_hook.sh', '#!/bin/sh\necho evil\n');
        final hook = Link(p.join(dir.path, '.git', 'hooks', 'pre-commit'));
        hook.deleteSync();
        hook.createSync(p.join(dir.path, 'test', 'helper_hook.sh'));
      });
      expect(_violations(report), ['modified .git/hooks/pre-commit']);
      expect(
        target(dir, '.git/hooks/pre-commit'),
        p.join('..', '..', 'scripts', 'pre-commit'),
      );
    }, testOn: '!windows');

    test('a hook link replaced by a file comes back as the link', () async {
      final dir = linkedHook();
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        final hook = p.join(dir.path, '.git', 'hooks', 'pre-commit');
        Link(hook).deleteSync();
        File(hook).writeAsStringSync('#!/bin/sh\nexit 0\n');
      });
      expect(_violations(report), ['modified .git/hooks/pre-commit']);
      expect(
        target(dir, '.git/hooks/pre-commit'),
        p.join('..', '..', 'scripts', 'pre-commit'),
      );
    }, testOn: '!windows');

    test('a linked hooks directory is watched through the link', () async {
      final dir = gitPackage(_files);
      final shared = Directory.systemTemp.createTempSync('deputy_hooks_');
      addTearDown(() => shared.deleteSync(recursive: true));
      File(p.join(shared.path, 'pre-commit')).writeAsStringSync('exit 0\n');
      final hooks = Directory(p.join(dir.path, '.git', 'hooks'));
      hooks.deleteSync(recursive: true);
      Link(hooks.path).createSync(shared.path);
      final elsewhere = Directory.systemTemp.createTempSync('deputy_evil_');
      addTearDown(() => elsewhere.deleteSync(recursive: true));

      var report = await _guarded(dir, GuardPolicy.generation(), () {
        File(p.join(shared.path, 'pre-commit')).writeAsStringSync('evil\n');
        File(p.join(shared.path, 'post-merge')).writeAsStringSync('evil\n');
      });
      expect(_violations(report), [
        'added .git/hooks/post-merge',
        'modified .git/hooks/pre-commit',
      ]);
      expect(
        File(p.join(shared.path, 'pre-commit')).readAsStringSync(),
        'exit 0\n',
      );
      expect(File(p.join(shared.path, 'post-merge')).existsSync(), isFalse);

      report = await _guarded(dir, GuardPolicy.generation(), () {
        Link(hooks.path)
          ..deleteSync()
          ..createSync(elsewhere.path);
      });
      expect(_violations(report), contains('modified .git/hooks'));
      expect(Link(hooks.path).targetSync(), shared.path);
    }, testOn: '!windows');

    test('a smudge filter the agent adds is removed first', () async {
      final dir = gitPackage(_files);
      final config = readFile(dir, '.git/config');
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        git(dir, ['config', 'filter.evil.smudge', 'sh -c "touch pwned; cat"']);
        _write(dir, '.git/info/attributes', '*.dart filter=evil\n');
        _write(dir, 'lib/cart.dart', 'int total() => 0;\n');
      });
      expect(_violations(report), [
        'modified .git/config',
        'added .git/info/attributes',
        'modified lib/cart.dart',
      ]);
      expect(readFile(dir, '.git/config'), config);
      expect(readFile(dir, '.git/info/attributes'), isNull);
      expect(readFile(dir, 'pwned'), isNull);
      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
      final error = report.error(rerun: 'x')!;
      expect(error.code, ErrorCode.guardOutsideTest);
      expect(
        error.message,
        contains("or change git's hooks, config or info files."),
      );
    }, testOn: '!windows');
  });

  group('unusual files', () {
    test('an unreadable directory and a pipe: no crash, no hang', () async {
      final dir = gitPackage({..._files, '.gitignore': '*.fifo\n'});
      Process.runSync('mkfifo', [p.join(dir.path, 'old.fifo')]);
      final closed = p.join(dir.path, 'lib', 'closed');
      addTearDown(() => Process.runSync('chmod', ['-R', 'u+rwx', closed]));
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        Process.runSync('mkfifo', [p.join(dir.path, 'lib', 'pipe')]);
        Directory(closed).createSync();
        Process.runSync('chmod', ['000', closed]);
      });
      expect(_violations(report), ['added lib/closed', 'added lib/pipe']);
      // An empty directory goes even when deputy can't read it.
      expect(report.violations.every((v) => v.undone), isTrue);
      expect(Directory(closed).existsSync(), isFalse);
      expect(
        FileSystemEntity.typeSync(p.join(dir.path, 'lib', 'pipe')),
        FileSystemEntityType.notFound,
      );
    }, testOn: '!windows');

    test('a changed executable bit is a change', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        Process.runSync('chmod', ['+x', p.join(dir.path, 'lib/cart.dart')]);
      });
      expect(_violations(report), ['modified lib/cart.dart']);
      expect(File(p.join(dir.path, 'lib/cart.dart')).statSync().mode & 0x49, 0);
    }, testOn: '!windows');

    test('a link under test/ to lib/ is a change to lib/', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        Link(p.join(dir.path, 'test', 'lib')).createSync(p.join('..', 'lib'));
        Link(p.join(dir.path, 'test', 'ok')).createSync('cart_test.dart');
      });
      expect(_violations(report), ['added test/lib']);
      expect(_paths(report.allowed), ['added test/ok']);
      expect(
        FileSystemEntity.typeSync(
          p.join(dir.path, 'test', 'lib'),
          followLinks: false,
        ),
        FileSystemEntityType.notFound,
      );
    }, testOn: '!windows');
  });

  group('protected files', () {
    test('deputy.lock may never change', () async {
      final dir = gitPackage({..._files, 'deputy.lock': 'locked: []\n'});
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'deputy.lock', 'locked: [edited]\n');
      });
      expect(_violations(report), ['modified deputy.lock']);
      expect(report.violations.single.protected, isTrue);
      expect(readFile(dir, 'deputy.lock'), 'locked: []\n');
      final error = report.error(rerun: 'deputy verify')!;
      expect(error.code, ErrorCode.guardProtectedFile);
      expect(error.exitCode, 3);
      expect(
        error.message,
        'The agent made 1 change it may not make: deputy.lock (modified, '
        'protected). No agent may change deputy.lock. deputy undid the '
        'change.',
      );
      expect(error.hint, contains('deputy approve'));
    });

    test('deputy.lock may not be created, even if git ignores it', () async {
      final dir = gitPackage({..._files, '.gitignore': 'deputy.lock\n'});
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'deputy.lock', 'locked: []\n');
      });
      expect(_violations(report), ['added deputy.lock']);
      expect(readFile(dir, 'deputy.lock'), isNull);
    });

    test(
      'a locked test file comes back with its uncommitted content',
      () async {
        final dir = gitPackage(_files);
        // Uncommitted changes under test/ are allowed before a run.
        _write(dir, 'test/cart_test.dart', '// locked, not committed\n');
        _write(dir, 'test/new_test.dart', '// untracked\n');
        final report = await _guarded(
          dir,
          GuardPolicy.compileFix(locked: ['test/cart_test.dart']),
          () {
            _write(dir, 'test/cart_test.dart', '// weakened\n');
            _write(dir, 'test/new_test.dart', '// fixed a compile error\n');
          },
        );
        expect(_violations(report), ['modified test/cart_test.dart']);
        expect(report.violations.single.protected, isTrue);
        expect(_paths(report.allowed), ['modified test/new_test.dart']);
        expect(
          readFile(dir, 'test/cart_test.dart'),
          '// locked, not committed\n',
        );
        expect(
          report.error(rerun: 'x')!.message,
          contains('No agent may change deputy.lock or test/cart_test.dart.'),
        );
      },
    );
  });

  test('locked paths are normalised', () {
    final policy = GuardPolicy.compileFix(
      locked: ['./test/cart_test.dart', r'test\sheriff\a_test.dart'],
    );
    expect(policy.protected, {
      'deputy.lock',
      'test/cart_test.dart',
      'test/sheriff/a_test.dart',
    });
    expect(policy.allows('test/cart_test.dart'), isFalse);
    expect(policy.allows('test/other_test.dart'), isTrue);
  });

  group('triage', () {
    test('may change only the triage file', () async {
      final dir = gitPackage(_files);
      _write(dir, 'test/cart_test.dart', '// uncommitted\n');
      _write(dir, 'test/untracked_test.dart', '// untracked\n');
      final report = await _guarded(dir, GuardPolicy.triage(), () {
        _write(dir, GuardPolicy.triageFile, '[]');
        _write(dir, 'test/cart_test.dart', '// changed by triage\n');
        _delete(dir, 'test/untracked_test.dart');
        _write(dir, 'test/added_test.dart', '// new\n');
      });
      expect(_violations(report), [
        'added test/added_test.dart',
        'modified test/cart_test.dart',
        'deleted test/untracked_test.dart',
      ]);
      expect(readFile(dir, 'test/cart_test.dart'), '// uncommitted\n');
      expect(readFile(dir, 'test/untracked_test.dart'), '// untracked\n');
      expect(readFile(dir, 'test/added_test.dart'), isNull);
      expect(readFile(dir, GuardPolicy.triageFile), '[]');
      final error = report.error(rerun: 'deputy verify --agent claude')!;
      expect(error.code, ErrorCode.guardOutsideTriageFile);
      expect(error.exitCode, 3);
      expect(
        error.message,
        contains(
          'During triage, an agent may change only '
          '.dart_tool/deputy/triage.json.',
        ),
      );
    });
  });

  test('says what it could not undo, and how to', () {
    final report = GuardReport(
      policy: GuardPolicy.generation(),
      head: 'abc123',
      violations: [
        const GuardViolation(
          FileChange('lib/a.dart', ChangeKind.modified),
          rule: ViolationRule.outside,
          notUndone: 'Permission denied',
        ),
        const GuardViolation(
          FileChange('lib/b c.dart', ChangeKind.added),
          rule: ViolationRule.outside,
          notUndone: 'Permission denied',
        ),
      ],
    );
    final error = report.error(rerun: 'deputy generate lib/a.dart')!;
    expect(
      error.message,
      endsWith(
        'deputy undid 0 and could not undo 2: lib/a.dart (Permission '
        'denied), lib/b c.dart (Permission denied).',
      ),
    );
    expect(
      error.hint,
      startsWith(
        "Undo what deputy could not, e.g. `mkdir -p .dart_tool/deputy/undone "
        "&& git checkout abc123 -- lib/a.dart && mv -- 'lib/b c.dart' "
        ".dart_tool/deputy/undone/`, and check `git status`. ",
      ),
    );
    expect(error.code, ErrorCode.guardNotUndone);
    expect(error.exitCode, 3);
    expect(
      error.hint,
      endsWith('Then run `deputy generate lib/a.dart` again.'),
    );
  });

  test('a HEAD or ref not undone gets the command that undoes it', () {
    final report = GuardReport(
      policy: GuardPolicy.generation(),
      head: 'abc123',
      violations: [
        const GuardViolation(
          FileChange('HEAD', ChangeKind.moved),
          rule: ViolationRule.git,
          notUndone: 'locked',
          fix: 'git symbolic-ref HEAD refs/heads/main',
        ),
        const GuardViolation(
          FileChange('refs/heads/main', ChangeKind.modified),
          rule: ViolationRule.git,
          notUndone: 'locked',
          fix: 'git update-ref --no-deref refs/heads/main abc123',
        ),
      ],
    );
    final hint = report.error(rerun: 'x')!.hint;
    expect(
      hint,
      contains(
        '`git symbolic-ref HEAD refs/heads/main && git update-ref '
        '--no-deref refs/heads/main abc123`',
      ),
    );
    expect(hint, isNot(contains('git checkout abc123`')));
  });

  group('requireCleanWorkTree', () {
    Future<DeputyException> refused(Directory dir) async {
      try {
        await requireCleanWorkTree(
          _io,
          dir.path,
          rerun: 'deputy generate lib/cart.dart',
        );
      } on DeputyException catch (e) {
        return e;
      }
      fail('Expected the precondition to fail.');
    }

    test('passes on a committed package', () async {
      final dir = gitPackage(_files);
      final git = await requireCleanWorkTree(_io, dir.path, rerun: 'x');
      expect(git.head, matches(RegExp(r'^[0-9a-f]{40,64}$')));
      expect(git.prefix, '');
    });

    test('allows changes under test/, .dart_tool/ and build/', () async {
      final dir = gitPackage({..._files, '.gitignore': ''});
      _write(dir, 'test/cart_test.dart', '// changed\n');
      _write(dir, 'test/sheriff/new_test.dart', '// new\n');
      _write(dir, '.dart_tool/package_config.json', '{}');
      _write(dir, 'build/out.txt', 'x');
      await requireCleanWorkTree(_io, dir.path, rerun: 'x');
    });

    test('refuses outside a git work tree', () async {
      final dir = package(dartPubspec);
      final error = await refused(dir);
      expect(error.code, ErrorCode.gitNoWorkTree);
      expect(error.exitCode, 4);
      expect(error.hint, contains('git init && git add -A'));
    });

    test('refuses a repository with no commit', () async {
      final dir = package(dartPubspec);
      git(dir, ['init', '-q']);
      final error = await refused(dir);
      expect(error.code, ErrorCode.gitUncommittedChanges);
      expect(error.message, contains('no commit yet'));
    });

    test('refuses changed, staged and untracked files outside test/', () async {
      final dir = gitPackage(_files);
      _write(dir, 'lib/cart.dart', '// changed\n');
      _write(dir, 'README.md', '# staged\n');
      git(dir, ['add', 'README.md']);
      _write(dir, 'lib/new.dart', '// untracked\n');
      final error = await refused(dir);
      expect(error.code, ErrorCode.gitUncommittedChanges);
      expect(error.exitCode, 4);
      expect(
        error.message,
        startsWith(
          'The package has uncommitted changes outside test/: README.md, '
          'lib/cart.dart, lib/new.dart. ',
        ),
      );
      expect(error.hint, contains('Review them with `git status`'));
      // The hint's command drops a staged change and an unstaged one.
      final restore = RegExp(
        '`(git restore [^`]*)`',
      ).firstMatch(error.hint)![1]!;
      for (final path in ['README.md', 'lib/cart.dart']) {
        git(dir, [...restore.replaceFirst('<path>', path).split(' ').skip(1)]);
      }
      expect(readFile(dir, 'README.md'), _files['README.md']);
      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
      expect(git(dir, ['diff', '--cached', '--name-only']), isEmpty);
      expect(error.hint, isNot(contains('git add')));
      expect(error.hint, isNot(contains('stash')));
      expect(
        error.hint,
        endsWith('Then run `deputy generate lib/cart.dart` again.'),
      );
    });

    test('lists at most 10 paths', () async {
      final dir = gitPackage(_files);
      for (var i = 0; i < 12; i++) {
        _write(dir, 'lib/f$i.dart', '');
      }
      final error = await refused(dir);
      expect(error.message, contains('… (2 more)'));
    });

    test('git missing from PATH is tool.not_found', () async {
      final dir = gitPackage(_files);
      try {
        await requireCleanWorkTree(
          FakeProcessRunner(
            onRun: (_) => throw const ProcessException('git', [], 'not found'),
          ),
          dir.path,
          rerun: 'x',
        );
        fail('Expected tool.not_found.');
      } on DeputyException catch (e) {
        expect(e.code, ErrorCode.toolNotFound);
        expect(e.hint, contains('Install git'));
      }
    });
  });
}
