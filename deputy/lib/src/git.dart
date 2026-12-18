import 'dart:io';

import 'errors.dart';
import 'host.dart';

/// The git work tree a package lives in, seen from the package root.
///
/// Every path this class takes or returns is relative to the package root,
/// with `/` separators, even when the repository root is higher up (a
/// package in a monorepo).
class GitWorkTree {
  GitWorkTree._(this._processes, this.root, this.prefix, this.head);

  /// Opens the work tree that holds the package at [root].
  ///
  /// Throws `git.no_work_tree` when there is none, and `tool.not_found` when
  /// `git` isn't on `PATH`.
  static Future<GitWorkTree> open(ProcessRunner processes, String root) async {
    final where = await _run(processes, root, [
      'rev-parse',
      '--is-inside-work-tree',
      '--show-prefix',
    ], okExitCodes: null);
    final lines = where.stdout.split('\n');
    if (where.exitCode != 0 || lines.first.trim() != 'true') {
      throw DeputyException(
        ErrorCode.gitNoWorkTree,
        'The package at $root is not in a git work tree, so deputy could not '
        'undo what an agent changes.',
        hint:
            'Put the package under git and commit it: `git init && git add -A '
            '&& git commit -m "Before deputy"`.',
      );
    }
    final head = await _run(processes, root, [
      'rev-parse',
      '--verify',
      '--quiet',
      'HEAD^{commit}',
    ], okExitCodes: null);
    return GitWorkTree._(
      processes,
      root,
      lines.length > 1 ? lines[1].trim() : '',
      head.exitCode == 0 ? head.stdout.trim() : null,
    );
  }

  final ProcessRunner _processes;

  /// The package root.
  final String root;

  /// The package's directory in the repository, e.g. `examples/cart/`, or
  /// the empty string at the repository root.
  final String prefix;

  /// The commit `HEAD` pointed to when the work tree was opened, or null
  /// when the repository has no commit yet.
  final String? head;

  /// The paths in the package that differ from `HEAD`: modified, staged,
  /// deleted or untracked, but not ignored.
  Future<List<String>> changedPaths() async {
    final result = await _git([
      'status',
      '--porcelain=v1',
      '-z',
      '--untracked-files=all',
      '--',
      '.',
    ]);
    final fields = result.stdout.split('\x00');
    final paths = <String>[];
    for (var i = 0; i < fields.length; i++) {
      final entry = fields[i];
      if (entry.length < 4) continue;
      final status = entry.substring(0, 2);
      final path = _fromRepoRoot(entry.substring(3));
      if (path != null) paths.add(path);
      // A rename or copy is followed by its source path.
      if (status.contains('R') || status.contains('C')) i++;
    }
    return paths..sort();
  }

  /// The untracked files and directories in the package that git ignores.
  /// A directory ends with `/`, and nothing inside it is listed.
  Future<Set<String>> ignoredPaths() async {
    final result = await _git([
      'ls-files',
      '-z',
      '--others',
      '--ignored',
      '--exclude-standard',
      '--directory',
    ]);
    return {
      for (final path in result.stdout.split('\x00'))
        if (path.isNotEmpty) path,
    };
  }

  /// Which of [paths] git ignores, by the ignore rules on disk now.
  ///
  /// When git can't tell, none of them counts as ignored, so the guard errs
  /// on the side of undoing a change.
  Future<Set<String>> ignoredAmong(Iterable<String> paths) async {
    if (paths.isEmpty) return {};
    final result = await _git(
      ['check-ignore', '-z', '--stdin'],
      stdin: '${paths.join('\x00')}\x00',
      // check-ignore takes plain paths, and rejects --literal-pathspecs.
      literalPathspecs: false,
      okExitCodes: null,
    );
    // 1 means none of them is ignored; anything else, that git failed.
    if (result.exitCode != 0) return {};
    return {
      for (final path in result.stdout.split('\x00'))
        if (path.isNotEmpty) path,
    };
  }

  /// Restores [paths] in the work tree and the index to their content in
  /// [commit]: `git checkout <commit> -- <paths>`.
  ///
  /// Returns the paths it could not restore, with git's reason.
  Future<Map<String, String>> restore(
    List<String> paths, {
    required String commit,
  }) async {
    final failed = <String, String>{};
    Future<ProcessOutput> checkout(List<String> some) =>
        _git(['checkout', commit, '--', ...some], okExitCodes: null);
    for (var start = 0; start < paths.length; start += 100) {
      final chunk = paths.sublist(
        start,
        start + 100 < paths.length ? start + 100 : paths.length,
      );
      if ((await checkout(chunk)).exitCode == 0) continue;
      // Find the paths that fail on their own.
      for (final path in chunk) {
        final one = await checkout([path]);
        if (one.exitCode != 0) failed[path] = _firstLine(one.stderr);
      }
    }
    return failed;
  }

  /// [path] relative to the package root, or null when it's outside it.
  String? _fromRepoRoot(String path) {
    if (!path.startsWith(prefix)) return null;
    final relative = path.substring(prefix.length);
    return relative.isEmpty ? null : relative;
  }

  Future<ProcessOutput> _git(
    List<String> arguments, {
    String? stdin,
    bool literalPathspecs = true,
    Set<int>? okExitCodes = const {0},
  }) => _run(
    _processes,
    root,
    arguments,
    stdin: stdin,
    literalPathspecs: literalPathspecs,
    okExitCodes: okExitCodes,
  );

  /// Runs `git` [arguments] in [root]. Throws `tool.failed` when the exit
  /// code isn't in [okExitCodes]; null accepts any exit code.
  static Future<ProcessOutput> _run(
    ProcessRunner processes,
    String root,
    List<String> arguments, {
    String? stdin,
    bool literalPathspecs = true,
    Set<int>? okExitCodes = const {0},
  }) async {
    // With --literal-pathspecs, a path is never a glob or pathspec magic
    // (`:(top)`), whatever its characters.
    final command = [if (literalPathspecs) '--literal-pathspecs', ...arguments];
    final ProcessOutput result;
    try {
      result = await processes.run(
        'git',
        command,
        workingDirectory: root,
        stdin: stdin,
      );
    } on ProcessException catch (e) {
      throw DeputyException(
        ErrorCode.toolNotFound,
        '`git` could not be started: ${e.message}. deputy needs git to undo '
        'what an agent changes.',
        hint: 'Install git and put it on PATH, then run deputy again.',
      );
    }
    if (okExitCodes != null && !okExitCodes.contains(result.exitCode)) {
      throw DeputyException(
        ErrorCode.toolFailed,
        '`git ${arguments.join(' ')}` failed with exit code '
        '${result.exitCode}: ${_firstLine(result.stderr)}',
        hint: 'Run `git status` in $root to see what git reports.',
      );
    }
    return result;
  }
}

String _firstLine(String text) {
  final line = text.trim().split('\n').first.trim();
  return line.isEmpty ? '(no output)' : line;
}

/// Whether [path], relative to the package root, is one deputy never
/// snapshots or requires to be committed: anything in `.git/` or
/// `.dart_tool/` at any depth, and the package's `build/` directory.
bool isOutsideGuard(String path) {
  final parts = path.split('/');
  if (parts.first == 'build') return true;
  return parts.any((part) => part == '.git' || part == '.dart_tool');
}

/// Whether [path] is [directory] or inside it. Both are relative to the
/// package root, with `/` separators.
bool isWithin(String directory, String path) {
  final dir = directory.endsWith('/')
      ? directory.substring(0, directory.length - 1)
      : directory;
  return path == dir || path.startsWith('$dir/');
}

/// Opens the package's git work tree and checks the precondition of
/// commands that run an agent (spec §6.1): no uncommitted changes outside
/// `test/`, so the guard can restore any file an agent changes.
///
/// [rerun] is the command to run once the changes are committed, e.g.
/// `deputy generate lib/cart.dart`.
Future<GitWorkTree> requireCleanWorkTree(
  ProcessRunner processes,
  String root, {
  required String rerun,
}) async {
  final git = await GitWorkTree.open(processes, root);
  const commit = 'git add -A . && git commit -m "Before deputy"';
  if (git.head == null) {
    throw DeputyException(
      ErrorCode.gitUncommittedChanges,
      'The git repository has no commit yet, so deputy could not undo what '
      'an agent changes.',
      hint: 'Commit the package first: `$commit`. Then run `$rerun` again.',
    );
  }
  final dirty = [
    for (final path in await git.changedPaths())
      if (!isWithin('test', path) && !isOutsideGuard(path)) path,
  ];
  if (dirty.isNotEmpty) {
    const shown = 10;
    final list = [
      ...dirty.take(shown),
      if (dirty.length > shown) '… (${dirty.length - shown} more)',
    ].join(', ');
    throw DeputyException(
      ErrorCode.gitUncommittedChanges,
      'The package has uncommitted changes outside test/: $list. deputy '
      'restores files from git when an agent changes them, so they must be '
      'committed first.',
      hint:
          'Commit them: `$commit` (or set them aside with `git stash push '
          '--include-untracked`). Changes under test/ may stay. Then run '
          '`$rerun` again.',
    );
  }
  return git;
}
