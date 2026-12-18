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
        'The agent changed 4 files it may not change: lib/cart.dart '
        '(modified), lib/extra/new.dart (added), lib/src/util.dart (deleted), '
        'pubspec_overrides.yaml (added). During generation, an agent may '
        'change only test/. deputy undid every change.',
      );
      expect(
        error.hint,
        'Run `deputy generate lib/cart.dart` again. To change files outside '
        'test/, make the change yourself and commit it first.',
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

    test('restores a file the agent staged or committed', () async {
      final dir = gitPackage(_files);
      final report = await _guarded(dir, GuardPolicy.generation(), () {
        _write(dir, 'lib/cart.dart', 'int total() => 0;\n');
        git(dir, ['commit', '-q', '-am', 'agent']);
        _write(dir, 'lib/src/util.dart', 'int one() => 0;\n');
        git(dir, ['add', 'lib/src/util.dart']);
      });
      expect(_violations(report), [
        'modified lib/cart.dart',
        'modified lib/src/util.dart',
      ]);
      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
      expect(readFile(dir, 'lib/src/util.dart'), _files['lib/src/util.dart']);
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
        'The agent changed 1 file it may not change: deputy.lock (modified, '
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
          protected: false,
          notUndone: 'Permission denied',
        ),
        const GuardViolation(
          FileChange('lib/b c.dart', ChangeKind.added),
          protected: false,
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
        "First undo what deputy could not: `git checkout abc123 -- "
        "lib/a.dart && rm -- 'lib/b c.dart'`. ",
      ),
    );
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
      expect(
        error.hint,
        'Commit them: `git add -A . && git commit -m "Before deputy"` (or set '
        'them aside with `git stash push --include-untracked`). Changes under '
        'test/ may stay. Then run `deputy generate lib/cart.dart` again.',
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
