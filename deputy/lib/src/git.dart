import 'dart:io';

import 'package:path/path.dart' as p;

import 'errors.dart';
import 'host.dart';

/// Where `HEAD` pointed: a branch (or none, when detached) and a commit.
class HeadState {
  const HeadState(this.ref, this.commit);

  /// The branch `HEAD` is on, e.g. `refs/heads/main`, or null when detached.
  final String? ref;

  /// The commit, or null when the branch has no commit yet.
  final String? commit;

  @override
  bool operator ==(Object other) =>
      other is HeadState && other.ref == ref && other.commit == commit;

  @override
  int get hashCode => Object.hash(ref, commit);

  @override
  String toString() {
    final at = commit == null ? 'no commit' : commit!.substring(0, 7);
    return ref == null ? 'detached at $at' : '$ref at $at';
  }
}

/// The git work tree a package lives in, seen from the package root.
///
/// Every path this class takes or returns is relative to the package root,
/// with `/` separators, even when the repository root is higher up (a
/// package in a monorepo).
///
/// Every git command runs with hooks switched off (`core.hooksPath` set to
/// an empty location), without `core.fsmonitor` and with
/// `--no-replace-objects`, so restoring a file never runs code an agent
/// planted in the repository, nor reads an object an agent swapped in.
class GitWorkTree {
  GitWorkTree._(
    this._processes,
    this.root,
    this.prefix,
    this.head,
    this.gitDirectories,
  );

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
    // Where the user's own git looks for hooks: `.git/hooks`, or wherever
    // `core.hooksPath` points. So this one call keeps the user's hooks
    // setting; rev-parse runs no hook.
    final dirs = await _run(processes, root, [
      'rev-parse',
      '--git-path',
      'hooks',
      '--git-path',
      'info',
      '--git-path',
      'config',
    ], hooksOff: false);
    final prefix = lines.length > 1 ? lines[1].trim() : '';
    // The ignore and attribute rules in the directories between the
    // package and the top level apply to the package's files too.
    final above = <String>[];
    var dir = p.normalize(root);
    for (
      var i = 0;
      i < p.posix.split(prefix).length && prefix.isNotEmpty;
      i++
    ) {
      dir = p.dirname(dir);
      above.addAll([p.join(dir, '.gitignore'), p.join(dir, '.gitattributes')]);
    }
    final git = GitWorkTree._(processes, root, prefix, null, [
      for (final line in dirs.stdout.split('\n'))
        if (line.trim().isNotEmpty) p.normalize(p.join(root, line.trim())),
      ...above,
    ]);
    final head = await git.headState();
    return GitWorkTree._(
      processes,
      root,
      git.prefix,
      head.commit,
      git.gitDirectories,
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

  /// The absolute paths of `.git/hooks`, `.git/info` and `.git/config`
  /// (wherever the repository keeps them), and of the `.gitignore` and
  /// `.gitattributes` files in the directories above the package up to the
  /// top level: code there runs during git commands, and rules there decide
  /// what git ignores and how it writes files, so the guard watches them.
  final List<String> gitDirectories;

  /// The global excludes file git reads now (`core.excludesFile`, or
  /// `$XDG_CONFIG_HOME/git/ignore`, or `~/.config/git/ignore`), or null.
  Future<String?> globalExcludesFile() async {
    final configured = await _git([
      'config',
      '--path',
      '--get',
      'core.excludesFile',
    ], okExitCodes: null);
    if (configured.exitCode == 0 && configured.stdout.trim().isNotEmpty) {
      return p.normalize(p.join(root, configured.stdout.trim()));
    }
    final env = Platform.environment;
    final xdg = env['XDG_CONFIG_HOME'] ?? '';
    final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
    if (xdg.isNotEmpty) return p.join(xdg, 'git', 'ignore');
    if (home.isNotEmpty) return p.join(home, '.config', 'git', 'ignore');
    return null;
  }

  /// Where the repository is (its git directory and common directory, from
  /// `git rev-parse`), and what is at `.git` in the top level of the work
  /// tree (a directory, a link and its target, or a `gitdir:` file and its
  /// text). If this
  /// changes during a run, an agent swapped the repository, and every git
  /// command afterwards acts on another one.
  Future<String> location() async {
    final dirs = await _git([
      'rev-parse',
      '--absolute-git-dir',
      '--git-common-dir',
      '--show-toplevel',
    ], okExitCodes: null);
    final lines = dirs.stdout.trim().split('\n');
    if (dirs.exitCode != 0 || lines.length < 3) {
      return 'no repository: ${_firstLine(dirs.stderr)}';
    }
    final dotGit = p.join(lines[2].trim(), '.git');
    final String what;
    try {
      what = switch (FileSystemEntity.typeSync(dotGit, followLinks: false)) {
        FileSystemEntityType.directory => 'a directory',
        FileSystemEntityType.link => 'a link to ${Link(dotGit).targetSync()}',
        FileSystemEntityType.file =>
          'a file: ${File(dotGit).readAsStringSync().trim()}',
        final type => '$type',
      };
    } on FileSystemException catch (e) {
      return 'unreadable .git: ${e.osError?.message ?? e.message}';
    }
    return '.git is $what; git dir ${lines[0].trim()}, common dir '
        '${p.normalize(p.join(root, lines[1].trim()))}';
  }

  /// Where `HEAD` points now.
  Future<HeadState> headState() async {
    final ref = await _git(['symbolic-ref', '-q', 'HEAD'], okExitCodes: null);
    final commit = await _git([
      'rev-parse',
      '--verify',
      '--quiet',
      'HEAD^{commit}',
    ], okExitCodes: null);
    return HeadState(
      ref.exitCode == 0 ? ref.stdout.trim() : null,
      commit.exitCode == 0 ? commit.stdout.trim() : null,
    );
  }

  /// Puts `HEAD` back on [state]'s branch, or on its commit when it was
  /// detached. (The branch itself is a ref: [restoreRefs] puts it back.)
  /// Returns why it failed, or null.
  Future<String?> restoreHead(HeadState state) async {
    final ref = state.ref;
    final commit = state.commit;
    final List<String> step;
    if (ref != null) {
      step = ['symbolic-ref', 'HEAD', ref];
    } else if (commit != null) {
      step = ['update-ref', '--no-deref', 'HEAD', commit];
    } else {
      return 'there was no commit to go back to';
    }
    final result = await _git(step, okExitCodes: null);
    return result.exitCode == 0 ? null : _firstLine(result.stderr);
  }

  /// Every ref in the repository (branches, tags, remote branches, notes,
  /// the stash, `refs/replace/`): name → commit, or `ref: <target>` for a
  /// symbolic ref.
  Future<Map<String, String>> refs() async {
    final result = await _git([
      'for-each-ref',
      '--format=%(refname)%00%(objectname)%00%(symref)',
    ]);
    return {
      for (final line in result.stdout.split('\n'))
        if (line.split('\x00') case [final name, final object, final symref])
          name: symref.isEmpty ? object : 'ref: $symref',
    };
  }

  /// Sets each ref in [refs] to its value from [refs()], or deletes it when
  /// the value is null. Returns the refs it couldn't set, with git's reason.
  Future<Map<String, String>> restoreRefs(Map<String, String?> refs) async {
    final failed = <String, String>{};
    for (final MapEntry(key: name, value: value) in refs.entries) {
      final args = value == null
          ? ['update-ref', '-d', '--no-deref', name]
          : value.startsWith('ref: ')
          ? ['symbolic-ref', name, value.substring(5)]
          : ['update-ref', '--no-deref', name, value];
      final result = await _git(args, okExitCodes: null);
      if (result.exitCode != 0) failed[name] = _firstLine(result.stderr);
    }
    return failed;
  }

  /// The paths in the package that differ from `HEAD`: modified, staged,
  /// deleted or untracked, but not ignored. A staged rename lists both its
  /// source and its destination.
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
    final paths = <String>{};
    for (var i = 0; i < fields.length; i++) {
      final entry = fields[i];
      if (entry.length < 4) continue;
      final status = entry.substring(0, 2);
      final path = _fromRepoRoot(entry.substring(3));
      if (path != null) paths.add(path);
      // A rename or copy is followed by its source path.
      if ((status.contains('R') || status.contains('C')) &&
          i + 1 < fields.length) {
        i++;
        final source = _fromRepoRoot(fields[i]);
        if (source != null && status.contains('R')) paths.add(source);
      }
    }
    return paths.toList()..sort();
  }

  /// Clears the skip-worktree and assume-unchanged flags of [paths], so git
  /// sees, and can restore, their changes. Returns why it failed, or null.
  Future<String?> clearFlags(List<String> paths) async {
    if (paths.isEmpty) return null;
    // One flag option per call: given both, update-index applies only the
    // last.
    for (final option in ['--no-skip-worktree', '--no-assume-unchanged']) {
      final result = await _git([
        'update-index',
        option,
        '--',
        ...paths,
      ], okExitCodes: null);
      if (result.exitCode != 0) return _firstLine(result.stderr);
    }
    return null;
  }

  /// The files in the package that git's index marks skip-worktree or
  /// assume-unchanged: git hides their changes, and can't restore them.
  Future<List<String>> flaggedPaths() async {
    final result = await _git(['ls-files', '-v', '-z']);
    return [
      for (final entry in result.stdout.split('\x00'))
        if (entry.length > 2 &&
            (entry[0] == 'S' || entry[0] != entry[0].toUpperCase()))
          entry.substring(2),
    ];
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

  /// Which of [paths] git ignores, by the ignore rules on disk now, and
  /// with [excludesFile] in place of the global excludes file.
  ///
  /// When git can't tell, none of them counts as ignored, so the guard errs
  /// on the side of undoing a change.
  Future<Set<String>> ignoredAmong(
    Iterable<String> paths, {
    required String excludesFile,
  }) async {
    if (paths.isEmpty) return {};
    final result = await _git(
      [
        '-c',
        'core.excludesFile=$excludesFile',
        'check-ignore',
        '-z',
        '--stdin',
      ],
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

  /// The package's entries in git's index: path → one line per stage,
  /// `<tag> <mode> <object> <stage>`, where the tag (`git ls-files -v`) is `S`
  /// for skip-worktree and lowercase for assume-unchanged.
  Future<Map<String, String>> indexEntries() async {
    // -v prefixes each entry with its tag, so the skip-worktree (S) and
    // assume-unchanged (lowercase) flags count as part of it.
    final result = await _git(['ls-files', '-s', '-v', '-z']);
    final entries = <String, String>{};
    for (final entry in result.stdout.split('\x00')) {
      final tab = entry.indexOf('\t');
      if (tab < 0) continue;
      final path = entry.substring(tab + 1);
      final line = entry.substring(0, tab);
      entries[path] = entries.containsKey(path)
          ? '${entries[path]}\n$line'
          : line;
    }
    return entries;
  }

  /// Puts the index entries for [entries]' paths back: each path gets the
  /// given lines from [indexEntries], or leaves the index when null.
  /// Returns why it failed, or null.
  Future<String?> restoreIndex(Map<String, String?> entries) async {
    if (entries.isEmpty) return null;
    const removed = '0 0000000000000000000000000000000000000000';
    final input = StringBuffer();
    // update-index takes paths from the repository root.
    entries.forEach((path, lines) {
      input.write('$removed\t$prefix$path\x00');
      for (final line in lines?.split('\n') ?? const <String>[]) {
        // Drop the `-v` tag: `<tag> <mode> <object> <stage>`.
        input.write('${line.substring(2)}\t$prefix$path\x00');
      }
    });
    final result = await _git(
      ['update-index', '-z', '--index-info'],
      stdin: input.toString(),
      okExitCodes: null,
    );
    return result.exitCode == 0 ? null : _firstLine(result.stderr);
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
    bool hooksOff = true,
    Set<int>? okExitCodes = const {0},
  }) async {
    final ProcessOutput result;
    try {
      result = await withNoHooks(
        (noHooks) => processes.run(
          'git',
          [
            // No hook or file-system monitor runs, whatever the repository
            // says, and an object is never swapped for a `refs/replace/` one.
            if (hooksOff) ...['-c', 'core.hooksPath=$noHooks'],
            '-c', 'core.fsmonitor=false',
            '--no-replace-objects',
            // A path is never a glob or pathspec magic (`:(top)`), whatever
            // its characters.
            if (literalPathspecs) '--literal-pathspecs',
            ...arguments,
          ],
          workingDirectory: root,
          stdin: stdin,
        ),
        create: hooksOff,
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

/// Runs [body] with a hooks location no hook can be in: `/dev/null`, which
/// is not a directory, or on [windows] a fresh empty directory, made for
/// this one call (when [create]) and deleted after it, so nothing can be
/// planted in it ahead of time.
Future<T> withNoHooks<T>(
  Future<T> Function(String noHooks) body, {
  bool create = true,
  bool? windows,
}) async {
  if (!(windows ?? Platform.isWindows) || !create) return body('/dev/null');
  final directory = Directory.systemTemp.createTempSync('deputy_no_hooks_');
  try {
    return await body(directory.path);
  } finally {
    try {
      directory.deleteSync(recursive: true);
    } on FileSystemException {
      // Only a leftover empty directory in the system temp directory.
    }
  }
}

/// The shell command that clears the skip-worktree and assume-unchanged
/// flags of [paths]: two `update-index` calls, since given both options
/// update-index applies only the last.
String clearFlagsCommand(Iterable<String> paths) {
  final list = paths.map(_quote).join(' ');
  return 'git update-index --no-skip-worktree -- $list && '
      'git update-index --no-assume-unchanged -- $list';
}

String _quote(String arg) => RegExp(r'^[A-Za-z0-9_./:=@+-]+$').hasMatch(arg)
    ? arg
    : "'${arg.replaceAll("'", r"'\''")}'";

String _firstLine(String text) {
  final line = text.trim().split('\n').first.trim();
  return line.isEmpty ? '(no output)' : line;
}

/// Whether [path], relative to the package root, is one deputy doesn't
/// require to be committed, and snapshots only in part: anything in the
/// package's own `.git`, `.dart_tool/` and `build/`. (The guard still
/// watches a few files in `.dart_tool/`: spec §6.6.) A `.git` or
/// `.dart_tool` deeper down, such as `lib/.git/`, is an ordinary path.
bool isOutsideGuard(String path) {
  final first = path.split('/').first;
  return first == '.git' || first == '.dart_tool' || first == 'build';
}

/// Whether [path] is [directory] or inside it. Both are relative to the
/// package root, with `/` separators.
bool isWithin(String directory, String path) {
  final dir = directory.endsWith('/')
      ? directory.substring(0, directory.length - 1)
      : directory;
  return path == dir || path.startsWith('$dir/');
}

/// The property lock (spec §10.2). The guard always keeps a copy of it, so
/// the precondition lets it have uncommitted changes.
const lockFile = 'deputy.lock';

/// Opens the package's git work tree and checks the precondition of
/// commands that run an agent (spec §6.1): no uncommitted changes outside
/// `test/`, so the guard can restore any file an agent changes.
///
/// [rerun] is the command to run once the work tree is clean, e.g.
/// `deputy generate lib/cart.dart`.
Future<GitWorkTree> requireCleanWorkTree(
  ProcessRunner processes,
  String root, {
  required String rerun,
}) async {
  final git = await GitWorkTree.open(processes, root);
  if (git.head == null) {
    throw DeputyException(
      ErrorCode.gitUncommittedChanges,
      'The git repository has no commit yet, so deputy could not undo what '
      'an agent changes.',
      hint:
          'Commit the package first: `git add -A . && git commit -m "Before '
          'deputy"`. Then run `$rerun` again.',
    );
  }
  bool covered(String path) =>
      !isWithin('test', path) && !isOutsideGuard(path) && path != lockFile;
  String list(List<String> paths) {
    const shown = 10;
    return [
      ...paths.take(shown),
      if (paths.length > shown) '… (${paths.length - shown} more)',
    ].join(', ');
  }

  // Flags on test files count too: git would hide the agent's change to
  // them from the user.
  final flagged = [
    for (final path in await git.flaggedPaths())
      if (!isOutsideGuard(path)) path,
  ];
  if (flagged.isNotEmpty) {
    throw DeputyException(
      ErrorCode.gitIndexFlags,
      'git\'s index marks files in the package skip-worktree or '
      'assume-unchanged: ${list(flagged)}. git hides their changes, so '
      'deputy could not show or undo an agent\'s change to them.',
      hint:
          'Clear the flags: `${clearFlagsCommand(flagged)}`. Then run '
          '`$rerun` again.',
    );
  }
  final dirty = [
    for (final path in await git.changedPaths())
      if (covered(path)) path,
  ];
  if (dirty.isNotEmpty) {
    throw DeputyException(
      ErrorCode.gitUncommittedChanges,
      'The package has uncommitted changes outside test/: ${list(dirty)}. '
      'deputy restores files from git when an agent changes them, so the '
      'work tree must match a commit first.',
      hint:
          'Review them with `git status` and `git diff`. Commit only the '
          'changes you made yourself, and drop any you didn\'t make (an '
          'earlier agent run may have left some) with `git restore --staged '
          '--worktree --source=HEAD -- <path>`, or by deleting a new file. '
          'Then run `$rerun` again.',
    );
  }
  return git;
}
