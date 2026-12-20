import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'errors.dart';
import 'git.dart';

/// The directories whose files the guard watches even when git ignores
/// them: the package's code (spec §6.6).
const watchedDirectories = ['lib', 'bin', 'hook'];

/// The files at the package root the guard watches even when git ignores
/// them: they decide how the package resolves, builds and runs its tests.
const watchedRootFiles = {
  'pubspec.yaml',
  'pubspec.lock',
  'pubspec_overrides.yaml',
  'analysis_options.yaml',
  'dart_test.yaml',
  'build.yaml',
};

/// The files in `.dart_tool/` that decide which code `dart test` runs: a
/// changed one comes back from a copy, and a new one is deleted (spec §6.6).
const toolConfigFiles = ['package_config.json', 'package_graph.json'];

/// The directories in `.dart_tool/` that hold caches `dart` and `flutter`
/// rebuild, such as the compiled test runner: anything new or changed in
/// them is deleted after a run (spec §6.6).
const toolCacheDirectories = ['pub', 'test'];

/// Whether the guard watches [path] like any other file even when git
/// ignores it. Elsewhere, a new or changed ignored file may stay: it's tool
/// output such as `.flutter-plugins-dependencies`.
bool isWatchedEvenIfIgnored(String path) =>
    watchedRootFiles.contains(path) ||
    watchedDirectories.any((d) => isWithin(d, path));

/// [path] relative to the package root with `/` separators, e.g.
/// `./test\x.dart` becomes `test/x.dart`.
String normalizePath(String path) =>
    p.posix.normalize(path.replaceAll(r'\', '/'));

/// What an agent may change in one phase of a run (spec §6.6).
///
/// Paths are relative to the package root, with `/` separators. A path in
/// [allowed] that ends with `/` is a directory, and allows everything inside
/// it. [protected] paths may never change, even inside [allowed] and even when
/// git ignores them. `deputy.lock` is always protected.
class GuardPolicy {
  GuardPolicy({
    required this.phase,
    required this.allowed,
    required this.code,
    Iterable<String> protected = const [],
  }) : protected = {
         lockFile,
         for (final path in protected) normalizePath(path),
       };

  /// While an agent writes tests (`generate`): only `test/` may change.
  ///
  /// [locked] lists test files that hold a locked property (spec §10.2).
  /// They are protected, although they're under `test/`.
  factory GuardPolicy.generation({Iterable<String> locked = const []}) =>
      GuardPolicy(
        phase: 'generation',
        allowed: const ['test/'],
        code: ErrorCode.guardOutsideTest,
        protected: locked,
      );

  /// While an agent fixes compile and analysis errors in its tests (`verify`
  /// rounds): only `test/` may change, except the files in [locked], which
  /// hold a locked property.
  factory GuardPolicy.compileFix({Iterable<String> locked = const []}) =>
      GuardPolicy(
        phase: 'compile-fix',
        allowed: const ['test/'],
        code: ErrorCode.guardOutsideTest,
        protected: locked,
      );

  /// While an agent triages failed properties: only [triageFile] may change.
  factory GuardPolicy.triage() => GuardPolicy(
    phase: 'triage',
    allowed: const [triageFile],
    code: ErrorCode.guardOutsideTriageFile,
  );

  /// Where the triage agent writes its classifications (spec §6.7).
  static const triageFile = '.dart_tool/deputy/triage.json';

  /// A name for the phase, used in messages: `generation`, `compile-fix` or
  /// `triage`.
  final String phase;

  /// The files and directories the agent may change.
  final List<String> allowed;

  /// Files the agent may not change, whatever [allowed] says.
  final Set<String> protected;

  /// The error a change outside [allowed] raises.
  final ErrorCode code;

  /// Whether the agent may change [path].
  bool allows(String path) =>
      !protected.contains(path) && allowed.any((a) => isWithin(a, path));

  /// [allowed] for a person, e.g. `test/`.
  String get allowedText => _join(allowed);
}

/// How a file, or git's state, changed.
enum ChangeKind {
  added,
  modified,
  deleted,

  /// A different version of the file is in git's index.
  staged,

  /// `HEAD` points to another branch, or (detached) another commit.
  moved,
}

/// One file an agent changed.
class FileChange {
  const FileChange(this.path, this.kind);

  /// Relative to the package root, with `/` separators. `HEAD` for a moved
  /// `HEAD`, a ref's full name for a ref (`refs/heads/main`), and e.g.
  /// `.git/hooks/pre-commit` for git's own files.
  final String path;
  final ChangeKind kind;

  Map<String, Object?> toJson() => {'path': path, 'change': kind.name};

  @override
  String toString() => '$path (${kind.name})';
}

/// Which rule a violation broke.
enum ViolationRule {
  /// A change outside the policy's allowed paths.
  outside,

  /// A change to a protected file: `deputy.lock`, or a locked test file.
  protected,

  /// A change to git's state: `HEAD`, its branch, or git's hooks, config and
  /// `info/` files.
  git,
}

/// A change the policy didn't allow.
class GuardViolation {
  const GuardViolation(
    this.change, {
    required this.rule,
    this.notUndone,
    this.detail,
    this.fix,
  });

  final FileChange change;
  final ViolationRule rule;

  /// Why deputy could not undo the change, or null when it did.
  final String? notUndone;

  /// More about the change, e.g. where `HEAD` moved.
  final String? detail;

  /// The shell command that undoes the change, when the default for its
  /// kind (`git checkout <commit> -- <path>`, or deleting a new file) is
  /// wrong.
  final String? fix;

  bool get protected => rule == ViolationRule.protected;
  bool get undone => notUndone == null;

  GuardViolation notUndoneBecause(String reason) => GuardViolation(
    change,
    rule: rule,
    notUndone: reason,
    detail: detail,
    fix: fix,
  );

  Map<String, Object?> toJson() => {
    ...change.toJson(),
    'rule': rule.name,
    'undone': undone,
    if (detail != null) 'detail': detail,
    if (!undone) 'reason': notUndone,
  };
}

/// What the guard found after an agent run, and what it undid.
class GuardReport {
  GuardReport({
    required this.policy,
    required this.head,
    this.allowed = const [],
    this.ignored = const [],
    this.restored = const [],
    this.cleared = const [],
    this.violations = const [],
    this.undoneDir = '.dart_tool/deputy/undone',
    this.moved = const [],
  });

  final GuardPolicy policy;

  /// The commit files were restored from.
  final String head;

  /// The changes the policy allows, e.g. the test files the agent wrote.
  final List<FileChange> allowed;

  /// Changes outside the allowed paths to files git ignores, outside the
  /// watched code ([isWatchedEvenIfIgnored]): tool output such as
  /// `.flutter-plugins-dependencies` after `flutter test`. They may stay,
  /// and are listed so nothing changes unseen.
  final List<FileChange> ignored;

  /// Changes to [toolConfigFiles] that deputy put back. They aren't
  /// violations: `pub get` rewrites them too.
  final List<FileChange> restored;

  /// New or changed files in the [toolCacheDirectories] that deputy deleted,
  /// so a planted test runner can't run. Tools rebuild them.
  final List<FileChange> cleared;

  /// The changes the policy doesn't allow. deputy undid each one it could.
  final List<GuardViolation> violations;

  /// Where deputy moves the new files it undoes, relative to the package
  /// root: `.dart_tool/deputy/undone/<run>`. It never deletes them, since a
  /// "new" file may be the user's own work the agent moved, e.g. from
  /// `test/` into `lib/`.
  final String undoneDir;

  /// The paths deputy moved into [undoneDir].
  final List<String> moved;

  bool get clean => violations.isEmpty;

  /// The error for the violations, or null when there are none.
  ///
  /// [rerun] is the command that runs the agent again, e.g.
  /// `deputy generate lib/cart.dart`.
  DeputyException? error({required String rerun}) {
    if (clean) return null;
    final left = violations.where((v) => !v.undone).toList();
    final undone = violations.length - left.length;
    bool any(ViolationRule rule) => violations.any((v) => v.rule == rule);
    String changes(int n) => n == 1 ? '1 change' : '$n changes';

    final what = [
      for (final v in violations)
        '${v.change.path} (${v.change.kind.name}'
            '${v.protected ? ', protected' : ''}'
            '${v.detail == null ? '' : ': ${v.detail}'})',
    ];
    const shown = 20;
    final list = [
      ...what.take(shown),
      if (what.length > shown) '… (${what.length - shown} more)',
    ].join(', ');
    final rules = [
      if (any(ViolationRule.protected))
        'No agent may change ${_join(policy.protected.toList()..sort())}.',
      if (any(ViolationRule.outside))
        'During ${policy.phase}, an agent may change only '
            '${policy.allowedText}.',
      if (any(ViolationRule.git))
        'No agent may move HEAD, change a ref (a branch, a tag, '
            'refs/replace/), or change git\'s hooks, config or info files.',
    ].join(' ');
    final message = StringBuffer(
      'The agent made ${changes(violations.length)} it may not make: '
      '$list. $rules ',
    );
    if (left.isEmpty) {
      message.write(
        'deputy undid ${undone == 1 ? 'the change' : 'every change'}.',
      );
    } else {
      message.write(
        'deputy undid $undone and could not undo ${left.length}: '
        '${left.map((v) => '${v.change.path} (${v.notUndone})').join(', ')}.',
      );
    }
    final keep = moved.isEmpty
        ? ''
        : ' The new ${moved.length == 1 ? 'file the agent made is' : 'files '
                        'the agent made are'} in $undoneDir/: copy back anything '
              'of yours.';
    if (moved.isNotEmpty) {
      message.write(
        ' It moved ${moved.length == 1 ? 'the new file' : 'the '
                  '${moved.length} new files'} to $undoneDir/.',
      );
    }

    final aside = _quote(undoneDir);
    final swapped = left.any((v) => v.change.path == '.git');
    final restore = [
      if (left.any((v) => v.fix == null && v.change.kind == ChangeKind.added))
        'mkdir -p $aside',
      for (final v in left)
        if (v.fix == '')
          ...[]
        else if (v.fix != null)
          v.fix!
        else if (v.change.kind == ChangeKind.added)
          'mv -- ${_quote(v.change.path)} $aside/'
        else
          'git checkout $head -- ${_quote(v.change.path)}',
    ];
    final code = left.isNotEmpty
        ? ErrorCode.guardNotUndone
        : any(ViolationRule.protected)
        ? ErrorCode.guardProtectedFile
        : any(ViolationRule.outside)
        ? policy.code
        : ErrorCode.guardGitChanged;
    final hint = switch (code) {
      ErrorCode.guardNotUndone =>
        '${swapped ? 'The agent replaced the repository\'s .git, so git now '
                      'works on another repository: put yours back first (it '
                      'may be where the new .git points). ' : ''}'
            'Undo what deputy could not'
            '${restore.isEmpty ? '' : ', e.g. `${restore.join(' && ')}`,'} '
            'and check `git status`.$keep Then run `$rerun` again.',
      ErrorCode.guardProtectedFile =>
        '${_join(policy.protected.toList()..sort())} change only through '
            '`deputy verify` and `deputy approve`.$keep Run `$rerun` again.',
      ErrorCode.guardGitChanged =>
        'Agents only write files; git is up to you.$keep Run `$rerun` '
            'again.',
      _ =>
        'Run `$rerun` again. To change files outside '
            '${policy.allowedText}, make the change yourself and commit it '
            'first.$keep',
    };
    return DeputyException(code, message.toString(), hint: hint);
  }

  /// Throws [error] when there are violations.
  void throwIfViolated({required String rerun}) {
    final e = error(rerun: rerun);
    if (e != null) throw e;
  }

  /// One log line per violation and per kept ignored file, for stderr.
  List<String> describe() => [
    for (final v in violations)
      'deputy: guard: ${v.change.path} was ${v.change.kind.name} '
          '(${switch (v.rule) {
            ViolationRule.outside => 'outside ${policy.allowedText}',
            ViolationRule.protected => 'protected',
            ViolationRule.git => 'git state',
          }}${v.detail == null ? '' : ': ${v.detail}'}); '
          '${v.undone ? 'undone' : 'could not undo: ${v.notUndone}'}',
    for (final c in ignored)
      'deputy: guard: kept ${c.path} (${c.kind.name}): git ignores it',
    for (final c in restored)
      'deputy: guard: put back ${c.path} (${c.kind.name}): it decides which '
          'code the tests run',
    if (cleared.isNotEmpty)
      'deputy: guard: deleted ${cleared.length} new or changed '
          '${cleared.length == 1 ? 'file' : 'files'} in '
          '${toolCacheDirectories.map((d) => '.dart_tool/$d/').join(' and ')}'
          ': caches that dart and flutter rebuild',
  ];

  Map<String, Object?> toJson() => {
    'phase': policy.phase,
    'undoneDir': undoneDir,
    'moved': moved,
    'allowed': [for (final c in allowed) c.toJson()],
    'ignored': [for (final c in ignored) c.toJson()],
    'restored': [for (final c in restored) c.toJson()],
    'cleared': [for (final c in cleared) c.toJson()],
    'violations': [for (final v in violations) v.toJson()],
  };
}

/// Watches the package while an agent runs (spec §6.6).
///
/// [Guard.before] records git's state (`HEAD`, its branch, the index, and
/// git's hooks, config and `info/` files) and the SHA-256 of every file in
/// the package. After the run, [after] undoes each change the [GuardPolicy]
/// doesn't allow, then checks again that everything outside the allowed
/// paths is as it was.
///
/// The snapshot skips the package's `.git`, `build/` and most of
/// `.dart_tool/`: only [toolConfigFiles] (put back when changed) and the
/// [toolCacheDirectories] (whose new and changed files are deleted) count.
/// Files git ignores are watched like any other in `lib/`, `bin/`, `hook/`
/// and the root config files; elsewhere a new or changed ignored file may
/// stay, and is reported.
class Guard {
  Guard._(
    this.git,
    this.policy,
    this._head,
    this._headState,
    this._ignored,
    this._before,
    this._copies,
    this._index,
    this._gitFiles,
    this._refs,
    this._location,
    this._excludes,
  );

  /// Takes the snapshot. Call [requireCleanWorkTree] first: the guard
  /// restores tracked files from `HEAD`.
  static Future<Guard> before({
    required GitWorkTree git,
    required GuardPolicy policy,
  }) async {
    final head = git.head;
    if (head == null) {
      throw StateError('The guard needs a commit to restore files from.');
    }
    final location = await git.location();
    // The global excludes file as it is now: check-ignore reads this copy
    // after the run, so an agent can't hide a new file by adding to it.
    final excludes = Directory.systemTemp.createTempSync('deputy_excludes_');
    try {
      return await _take(git, policy, head, location, excludes);
    } catch (_) {
      excludes.deleteSync(recursive: true);
      rethrow;
    }
  }

  static Future<Guard> _take(
    GitWorkTree git,
    GuardPolicy policy,
    String head,
    String location,
    Directory excludes,
  ) async {
    final global = await git.globalExcludesFile();
    File(p.join(excludes.path, 'ignore')).writeAsBytesSync(
      global != null && File(global).existsSync()
          ? File(global).readAsBytesSync()
          : const [],
    );
    final headState = await git.headState();
    final gitFiles = _GitFiles.take(git.root, git.gitDirectories);
    final ignored = await git.ignoredPaths();
    final snapshot = await _Snapshot.take(git.root, ignored, policy.protected);
    // A copy of each file git can't restore as it is now: uncommitted
    // changes, protected files, and ignored files in the watched code.
    final copies = <String, _Copy?>{};
    for (final path in await git.changedPaths()) {
      if (policy.allows(path) || isOutsideGuard(path)) continue;
      copies[path] = _Copy.read(p.join(git.root, path));
    }
    for (final path in policy.protected) {
      copies[path] = _Copy.read(p.join(git.root, path));
    }
    for (final MapEntry(key: path, value: entry) in snapshot.files.entries) {
      if (entry.role == _Role.toolConfig ||
          (entry.ignored &&
              isWatchedEvenIfIgnored(path) &&
              !policy.allows(path))) {
        copies[path] = _Copy.read(p.join(git.root, path));
      }
    }
    return Guard._(
      git,
      policy,
      head,
      headState,
      ignored,
      snapshot,
      copies,
      await git.indexEntries(),
      gitFiles,
      await git.refs(),
      location,
      excludes,
    );
  }

  final GitWorkTree git;
  final GuardPolicy policy;
  final String _head;
  final HeadState _headState;
  final Set<String> _ignored;
  final _Snapshot _before;
  final Map<String, _Copy?> _copies;
  final Map<String, String> _index;
  final _GitFiles _gitFiles;
  final Map<String, String> _refs;
  final String _location;

  /// Holds `ignore`, the copy of the global excludes file.
  final Directory _excludes;

  String get _excludesFile => p.join(_excludes.path, 'ignore');

  /// Where new files go, relative to the package root.
  late final String _undoneDir = () {
    final now = DateTime.now().toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}-'
        '${now.millisecond.toString().padLeft(3, '0')}';
    var dir = '.dart_tool/deputy/undone/$stamp';
    for (var n = 2; Directory(p.join(_root, dir)).existsSync(); n++) {
      dir = '.dart_tool/deputy/undone/$stamp-$n';
    }
    return dir;
  }();
  final _moved = <String>[];

  String get _root => git.root;

  /// Compares the package with the snapshot, undoes every change the policy
  /// doesn't allow, and checks again.
  Future<GuardReport> after() async {
    try {
      return await _after();
    } finally {
      try {
        _excludes.deleteSync(recursive: true);
      } on FileSystemException {
        // A temporary file: the system cleans it up.
      }
    }
  }

  Future<GuardReport> _after() async {
    final violations = <String, GuardViolation>{};
    void add(GuardViolation v) => violations[v.change.path] = v;
    GuardViolation violation(FileChange change, String? notUndone) =>
        GuardViolation(
          change,
          rule: _ruleFor(change.path),
          notUndone: notUndone,
        );

    // 0. The repository itself. An agent that swapped `.git` (for a link to
    //    a copy, or a `gitdir:` file) took the user's repository away, and
    //    deputy can't bring it back. Undo the rest as far as git allows.
    final locationNow = await git.location();
    final swapped = locationNow != _location;
    if (swapped) {
      add(
        GuardViolation(
          const FileChange('.git', ChangeKind.modified),
          rule: ViolationRule.git,
          detail: 'before: $_location; after: $locationNow',
          notUndone: 'deputy does not put a repository back',
          fix: '',
        ),
      );
    }

    // 1. git's hooks, config and info files first: they run code during
    //    the git commands below, and on the user's next commit.
    //    (When the repository was swapped, they went with it.)
    final gitNow = _GitFiles.take(_root, git.gitDirectories);
    for (final change
        in swapped ? const <FileChange>[] : _gitFiles.diff(gitNow)) {
      add(
        GuardViolation(
          change,
          rule: ViolationRule.git,
          notUndone: _gitFiles.restore(change.path),
        ),
      );
    }

    // 2. HEAD, then every ref: branches (HEAD's too), tags, notes, the
    //    stash, refs/replace/.
    final headNow = await git.headState();
    if (_headMoved(headNow)) {
      add(
        GuardViolation(
          const FileChange('HEAD', ChangeKind.moved),
          rule: ViolationRule.git,
          detail: 'from $_headState to $headNow',
          notUndone: await git.restoreHead(_headState),
          fix: _headState.ref != null
              ? 'git symbolic-ref HEAD ${_headState.ref}'
              : 'git checkout --detach ${_headState.commit}',
        ),
      );
    }
    final refsNow = await git.refs();
    final refChanges = _refChanges(refsNow);
    final refFailures = await git.restoreRefs({
      for (final name in refChanges) name: _refs[name],
    });
    for (final name in refChanges) {
      final before = _refs[name];
      add(
        GuardViolation(
          FileChange(
            name,
            before == null
                ? ChangeKind.added
                : refsNow[name] == null
                ? ChangeKind.deleted
                : ChangeKind.modified,
          ),
          rule: ViolationRule.git,
          detail: before == null
              ? 'new, at ${_short(refsNow[name]!)}'
              : refsNow[name] == null
              ? 'was at ${_short(before)}'
              : 'from ${_short(before)} to ${_short(refsNow[name]!)}',
          notUndone: refFailures[name],
          fix: before == null
              ? 'git update-ref -d --no-deref $name'
              : before.startsWith('ref: ')
              ? 'git symbolic-ref $name ${before.substring(5)}'
              : 'git update-ref --no-deref $name $before',
        ),
      );
    }

    // 2b. Index flags: with skip-worktree or assume-unchanged set, git
    //     hides a file's changes and won't restore it.
    //     A flag set on an allowed path (a test file) is a violation too:
    //     it would hide the agent's change to that file from the user.
    final indexNow = await git.indexEntries();
    final outsideChanges = _indexChanges(indexNow).toSet();
    final flagged = [
      for (final path in {..._index.keys, ...indexNow.keys})
        if (_flag(indexNow[path]) != null &&
            !isOutsideGuard(path) &&
            (outsideChanges.contains(path) ||
                _flag(indexNow[path]) != _flag(_index[path])))
          path,
    ]..sort();
    final flagError = await git.clearFlags(flagged);
    for (final path in flagged) {
      final allowed = !outsideChanges.contains(path);
      add(
        GuardViolation(
          FileChange(path, ChangeKind.staged),
          rule: allowed ? ViolationRule.git : _ruleFor(path),
          detail: 'marked ${_flag(indexNow[path])}',
          notUndone: flagError,
          fix: allowed
              ? clearFlagsCommand([path])
              : '${clearFlagsCommand([path])} && '
                    'git checkout $_head -- ${_quote(path)}',
        ),
      );
    }

    // 3. The files.
    final now = await _Snapshot.take(_root, _ignored, policy.protected);
    final allowed = <FileChange>[];
    final kept = <FileChange>[];
    final restore = <FileChange>[]; // modified or deleted: bring back
    final delete = <FileChange>[]; // added: delete
    final maybe = <FileChange>[]; // added: delete, unless git ignores it
    final toolConfigs = <FileChange>[]; // put back, quietly
    final cleared = <FileChange>[]; // caches: delete, quietly
    for (final change in _before.diff(now)) {
      final path = change.path;
      switch ((now.files[path] ?? _before.files[path])!.role) {
        case _Role.cache:
          if (change.kind != ChangeKind.deleted) cleared.add(change);
          continue;
        case _Role.toolConfig:
          toolConfigs.add(change);
          continue;
        case _Role.file:
      }
      if (policy.allows(path) && !_linksOutside(path, now)) {
        allowed.add(change);
        continue;
      }
      // Watched whether git ignores it or not. An allowed path gets here
      // only as a link that points outside the allowed paths.
      final watched =
          policy.protected.contains(path) ||
          isWatchedEvenIfIgnored(path) ||
          _isGitControlFile(path) ||
          policy.allows(path);
      final wasIgnored = (now.files[path] ?? _before.files[path])!.ignored;
      if (!watched && wasIgnored) {
        kept.add(change);
      } else if (change.kind != ChangeKind.added || _copies.containsKey(path)) {
        restore.add(change);
      } else if (watched) {
        delete.add(change);
      } else {
        maybe.add(change);
      }
    }

    // 3a. `.gitignore` and `.gitattributes` first, so git reads the rules
    //     from before the run: new ones go first (a case-only rename shows
    //     as a new file and a deleted one that are the same file), then
    //     changed and deleted ones come back.
    final newControls = [
      for (final c in delete)
        if (_isGitControlFile(c.path)) c,
    ];
    for (final change in newControls) {
      add(violation(change, _moveAside(change.path)));
    }
    delete.removeWhere(newControls.contains);
    final controls = [
      for (final c in restore)
        if (_isGitControlFile(c.path)) c,
    ];
    for (final MapEntry(key: change, value: reason) in (await _restoreAll(
      controls,
    )).entries) {
      add(violation(change, reason));
    }
    // 3b. Delete what's new, before anything is restored in its place: a
    //     directory replaced by a link, or a file by a directory.
    final ignoredNow = await git.ignoredAmong([
      for (final c in maybe) c.path,
    ], excludesFile: _excludesFile);
    for (final change in maybe) {
      (ignoredNow.contains(change.path) ? kept : delete).add(change);
    }
    for (final change in delete) {
      add(violation(change, _moveAside(change.path)));
    }
    for (final change in cleared) {
      final reason = _delete(change.path);
      if (reason != null) add(violation(change, reason));
    }
    _removeNewEmptyDirectories([
      for (final c in [...delete, ...cleared]) c.path,
    ]);
    // An unreadable directory deputy couldn't move needs a chmod first.
    for (final change in delete) {
      final v = violations[change.path];
      if (v != null &&
          !v.undone &&
          (now.files[change.path]?.fingerprint.startsWith(
                unreadableDirectory,
              ) ??
              false)) {
        final path = _quote(change.path);
        add(
          GuardViolation(
            v.change,
            rule: v.rule,
            notUndone: v.notUndone,
            detail: v.detail,
            fix:
                'chmod -R u+rwx -- $path && mkdir -p ${_quote(_undoneDir)} '
                '&& mv -- $path ${_quote(_undoneDir)}/',
          ),
        );
      }
    }
    // 3c. Then bring back what was changed or deleted.
    final others = [
      for (final c in restore)
        if (!_isGitControlFile(c.path)) c,
    ];
    for (final MapEntry(key: change, value: reason) in (await _restoreAll(
      others,
    )).entries) {
      add(violation(change, reason));
    }
    for (final change in toolConfigs) {
      final reason = _restoreCopy(
        change.path,
        _copies[change.path],
        aside: false,
      );
      if (reason != null) add(violation(change, reason));
    }

    // 4. The index: a change staged or committed (and then put back in the
    //    work tree) must not reach the user's next commit.
    final staged = _indexChanges(await git.indexEntries());
    final indexError = await git.restoreIndex({
      for (final path in staged) path: _index[path],
    });
    for (final path in staged) {
      final existing = violations[path];
      if (existing == null) {
        add(violation(FileChange(path, ChangeKind.staged), indexError));
      } else if (indexError != null) {
        add(existing.notUndoneBecause(indexError));
      }
    }

    // 5. Check again: everything outside the allowed paths must be as it
    //    was, including anything that changed while deputy undid the rest.
    void stillDiffers(FileChange change, ViolationRule rule) {
      const reason = 'it still differs after deputy undid it';
      final existing = violations[change.path];
      if (existing == null) {
        add(GuardViolation(change, rule: rule, notUndone: reason));
      } else if (existing.undone) {
        add(existing.notUndoneBecause(reason));
      }
    }

    for (final change
        in swapped
            ? const <FileChange>[]
            : _gitFiles.diff(_GitFiles.take(_root, git.gitDirectories))) {
      stillDiffers(change, ViolationRule.git);
    }
    if (_headMoved(await git.headState())) {
      stillDiffers(
        const FileChange('HEAD', ChangeKind.moved),
        ViolationRule.git,
      );
    }
    for (final name in _refChanges(await git.refs())) {
      stillDiffers(FileChange(name, ChangeKind.modified), ViolationRule.git);
    }
    // A new file kept as ignored must still be ignored, now that every rule
    // is back.
    final keptNew = [
      for (final c in kept)
        if (c.kind == ChangeKind.added && !_before.files.containsKey(c.path))
          c.path,
    ];
    final stillIgnored = await git.ignoredAmong(
      keptNew,
      excludesFile: _excludesFile,
    );
    for (final path in keptNew) {
      if (!stillIgnored.contains(path)) {
        kept.removeWhere((c) => c.path == path);
        stillDiffers(FileChange(path, ChangeKind.added), _ruleFor(path));
      }
    }
    final keptPaths = {for (final c in kept) c.path};
    final again = await _Snapshot.take(_root, _ignored, policy.protected);
    for (final change in _before.diff(again)) {
      final path = change.path;
      if (keptPaths.contains(path)) continue;
      final role = (again.files[path] ?? _before.files[path])!.role;
      if (role == _Role.cache && change.kind == ChangeKind.deleted) continue;
      if (policy.allows(path) && !_linksOutside(path, again)) continue;
      stillDiffers(change, _ruleFor(path));
    }
    for (final path in _indexChanges(await git.indexEntries())) {
      stillDiffers(FileChange(path, ChangeKind.staged), _ruleFor(path));
    }

    int byPath(FileChange a, FileChange b) => a.path.compareTo(b.path);
    return GuardReport(
      policy: policy,
      head: _head,
      allowed: allowed..sort(byPath),
      ignored: kept..sort(byPath),
      restored: toolConfigs..sort(byPath),
      cleared: cleared..sort(byPath),
      violations: violations.values.toList()
        ..sort((a, b) => byPath(a.change, b.change)),
      undoneDir: _undoneDir,
      moved: _moved..sort(),
    );
  }

  /// Whether `HEAD` is on another branch than before, or (detached before)
  /// on another commit. A branch that moved is a ref change.
  bool _headMoved(HeadState now) =>
      _headState.ref != null ? now.ref != _headState.ref : now != _headState;

  /// The refs whose value in [now] differs from before the run.
  List<String> _refChanges(Map<String, String> now) => [
    for (final name in {..._refs.keys, ...now.keys})
      if (_refs[name] != now[name]) name,
  ]..sort();

  ViolationRule _ruleFor(String path) => policy.protected.contains(path)
      ? ViolationRule.protected
      : ViolationRule.outside;

  /// The flag an index entry from [GitWorkTree.indexEntries] carries:
  /// `skip-worktree`, `assume-unchanged`, or null.
  static String? _flag(String? entry) {
    if (entry == null || entry.isEmpty) return null;
    final tag = entry[0];
    if (tag == 'S') return 'skip-worktree';
    if (tag != tag.toUpperCase()) return 'assume-unchanged';
    return null;
  }

  /// The paths whose index entries in [now] differ from before the run,
  /// outside the allowed paths.
  List<String> _indexChanges(Map<String, String> now) => [
    for (final path in {..._index.keys, ...now.keys})
      if (_index[path] != now[path] &&
          !policy.allows(path) &&
          !isOutsideGuard(path))
        path,
  ]..sort();

  /// Whether [path] is a symbolic link (in [snapshot]) that points outside
  /// the allowed paths: a link under `test/` to `lib/` is a change to
  /// `lib/`.
  bool _linksOutside(String path, _Snapshot snapshot) {
    final target = snapshot.files[path]?.linkTarget;
    if (target == null) return false;
    final resolved = p.normalize(
      p.isAbsolute(target) ? target : p.join(_root, p.dirname(path), target),
    );
    if (!p.isWithin(_root, resolved)) return true;
    return !policy.allows(
      p.relative(resolved, from: _root).replaceAll(r'\', '/'),
    );
  }

  /// Moves [path] into [_undoneDir], keeping its place in the package
  /// (`lib/x.dart` goes to `<undone>/lib/x.dart`). An empty directory is
  /// just removed. Returns why it failed, or null.
  String? _moveAside(String path) {
    final source = p.join(_root, path);
    final type = FileSystemEntity.typeSync(source, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    // On the way to the undone directory (`.dart_tool` swapped for a link):
    // a link holds no work, and _makeUndoneDir may already have put a
    // directory in its place, which can't move into itself.
    if (_undoneDir.startsWith('$path/')) {
      if (type != FileSystemEntityType.link) return null;
      try {
        Link(source).deleteSync();
        return null;
      } on FileSystemException catch (e) {
        return e.osError?.message ?? e.message;
      }
    }
    if (type == FileSystemEntityType.directory) {
      try {
        Directory(source).deleteSync(); // only when it's empty
        return null;
      } on FileSystemException {
        // Not empty, or unreadable: move it whole.
      }
    }
    final problem = _makeUndoneDir();
    if (problem != null) return problem;
    final target = p.join(_root, _undoneDir, path);
    try {
      Directory(p.dirname(target)).createSync(recursive: true);
      switch (type) {
        case FileSystemEntityType.directory:
          Directory(source).renameSync(target);
        case FileSystemEntityType.link:
          Link(source).renameSync(target);
        default:
          File(source).renameSync(target);
      }
      _moved.add(path);
      return null;
    } on FileSystemException catch (e) {
      return e.osError?.message ?? e.message;
    }
  }

  /// Creates [_undoneDir], making sure no part of it is a link an agent
  /// planted to send the files elsewhere. Returns why it failed, or null.
  String? _makeUndoneDir() {
    var dir = '';
    for (final part in p.posix.split(_undoneDir)) {
      dir = dir.isEmpty ? part : '$dir/$part';
      final path = p.join(_root, dir);
      try {
        switch (FileSystemEntity.typeSync(path, followLinks: false)) {
          case FileSystemEntityType.directory:
            continue;
          case FileSystemEntityType.link:
            Link(path).deleteSync();
            Directory(path).createSync();
          case FileSystemEntityType.notFound:
            Directory(path).createSync();
          default:
            return '$dir is in the way of $_undoneDir';
        }
      } on FileSystemException catch (e) {
        return e.osError?.message ?? e.message;
      }
    }
    return null;
  }

  /// Restores each of [changes]: from a copy when deputy took one, otherwise
  /// from git. Returns each change with why it failed, or null.
  Future<Map<FileChange, String?>> _restoreAll(List<FileChange> changes) async {
    final results = <FileChange, String?>{};
    final fromGit = <FileChange>[];
    for (final change in changes) {
      if (_copies.containsKey(change.path)) {
        results[change] = _restoreCopy(change.path, _copies[change.path]);
      } else {
        fromGit.add(change);
      }
    }
    final failed = await git.restore([
      for (final c in fromGit) c.path,
    ], commit: _head);
    for (final change in fromGit) {
      results[change] = failed[change.path];
    }
    return results;
  }

  /// Puts [path] back as it was: [copy], or absent when null (what's there
  /// now is moved aside, or deleted with [aside] false). Returns why it
  /// failed, or null.
  String? _restoreCopy(String path, _Copy? copy, {bool aside = true}) {
    String? clear() => aside ? _moveAside(path) : _delete(path);
    if (copy == null) return clear();
    return copy.write(p.join(_root, path), clear);
  }

  /// Deletes [path], never recursively: a directory goes only when it's
  /// empty. Returns why it failed, or null.
  String? _delete(String path) => _deleteEntity(p.join(_root, path));

  /// Removes the directories that held [deleted] files, when they're empty
  /// now and didn't exist before the run.
  void _removeNewEmptyDirectories(List<String> deleted) {
    final candidates = <String>{};
    for (final path in deleted) {
      var dir = p.posix.dirname(path);
      while (dir != '.' && !_before.directories.contains(dir)) {
        candidates.add(dir);
        dir = p.posix.dirname(dir);
      }
    }
    // Deepest first, so a parent is empty once its children are gone.
    for (final dir
        in candidates.toList()..sort((a, b) => b.length.compareTo(a.length))) {
      _deleteEntity(p.join(_root, dir));
    }
  }
}

/// Whether [path] holds git rules for the files near it. Case doesn't
/// matter: on a case-insensitive file system, `.GITIGNORE` is `.gitignore`.
bool _isGitControlFile(String path) {
  final name = p.posix.basename(path).toLowerCase();
  return name == '.gitignore' || name == '.gitattributes';
}

/// Deletes the file, link or empty directory at [target]. Returns why it
/// failed, or null.
String? _deleteEntity(String target) {
  try {
    switch (FileSystemEntity.typeSync(target, followLinks: false)) {
      case FileSystemEntityType.notFound:
        return null;
      case FileSystemEntityType.directory:
        // Not recursive: this fails unless the directory is empty.
        Directory(target).deleteSync();
      case FileSystemEntityType.link:
        Link(target).deleteSync();
      default:
        File(target).deleteSync();
    }
    return null;
  } on FileSystemException catch (e) {
    return e.osError?.message ?? e.message;
  }
}

/// What was at a path, kept to put it back: a file's bytes and whether it's
/// executable, or a link's target, or (for anything else, such as a pipe,
/// or a file deputy couldn't read) only its kind.
class _Copy {
  _Copy.file(this.bytes, {required this.executable})
    : linkTarget = null,
      other = null;
  _Copy.link(String this.linkTarget)
    : bytes = const [],
      executable = false,
      other = null;
  _Copy.other(String this.other)
    : bytes = const [],
      executable = false,
      linkTarget = null;

  /// What is at [path], not following a link, or null when there's
  /// nothing.
  static _Copy? read(String path) {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    try {
      switch (type) {
        case FileSystemEntityType.notFound:
          return null;
        case FileSystemEntityType.link:
          return _Copy.link(Link(path).targetSync());
        case FileSystemEntityType.file:
          final file = File(path);
          return _Copy.file(
            file.readAsBytesSync(),
            executable: _isExecutable(file.statSync()),
          );
        default:
          return _Copy.other('$type');
      }
    } on FileSystemException catch (e) {
      return _Copy.other('unreadable: ${e.osError?.message ?? e.message}');
    }
  }

  final List<int> bytes;
  final bool executable;

  /// The link's target, when this is a link.
  final String? linkTarget;

  /// The kind of thing this was, when it's neither a file nor a link.
  final String? other;

  /// Puts the copy at [path]. [clear] removes what's in the way (a file
  /// where a link was, or anything but a file where a file was). Returns why
  /// it failed, or null.
  String? write(String path, String? Function() clear) {
    if (other != null) return 'deputy cannot recreate it ($other)';
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        (linkTarget != null || type != FileSystemEntityType.file)) {
      final reason = clear();
      if (reason != null) return reason;
    }
    try {
      Directory(p.dirname(path)).createSync(recursive: true);
      if (linkTarget case final target?) {
        Link(path).createSync(target);
        return null;
      }
      final file = File(path)..writeAsBytesSync(bytes);
      if (_isExecutable(file.statSync()) != executable) {
        _setExecutable(path, executable);
      }
      return null;
    } on FileSystemException catch (e) {
      return e.osError?.message ?? e.message;
    }
  }

  bool sameAs(_Copy that) {
    if (linkTarget != that.linkTarget ||
        other != that.other ||
        executable != that.executable ||
        bytes.length != that.bytes.length) {
      return false;
    }
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] != that.bytes[i]) return false;
    }
    return true;
  }
}

bool _isExecutable(FileStat stat) => stat.mode & 0x49 != 0; // 0o111

void _setExecutable(String path, bool executable) {
  if (Platform.isWindows) return;
  Process.runSync('chmod', [executable ? '+x' : '-x', path]);
}

/// git's hooks, config and `info/` files, copied whole.
class _GitFiles {
  _GitFiles(this._root, this._files);

  /// Copies the files at [paths], walking directories. A link is copied as
  /// a link (its target); one of [paths] that is a link to a directory, such
  /// as a linked hooks directory, is also walked, so a change to the hooks
  /// it holds shows too.
  static _GitFiles take(String root, List<String> paths) {
    final files = <String, _Copy?>{};
    late final void Function(String dir) walk;
    void visit(String path, {bool top = false}) {
      switch (FileSystemEntity.typeSync(path, followLinks: false)) {
        case FileSystemEntityType.notFound:
          break;
        case FileSystemEntityType.directory:
          walk(path);
        case FileSystemEntityType.link:
          files[path] = _Copy.read(path);
          if (top && FileSystemEntity.isDirectorySync(path)) walk(path);
        default:
          files[path] = _Copy.read(path);
      }
    }

    walk = (dir) {
      try {
        for (final entry in Directory(dir).listSync(followLinks: false)) {
          visit(entry.path);
        }
      } on FileSystemException catch (e) {
        files[dir] = _Copy.other(
          'unreadable directory: ${e.osError?.message ?? e.message}',
        );
      }
    };
    for (final path in paths) {
      visit(path, top: true);
    }
    return _GitFiles(root, files);
  }

  final String _root;

  /// Absolute path → copy.
  final Map<String, _Copy?> _files;

  String _label(String path) =>
      p.relative(path, from: _root).replaceAll(r'\', '/');

  String _path(String label) => p.normalize(p.join(_root, label));

  /// The changes from this copy to [now], labelled with paths relative to
  /// the package root.
  List<FileChange> diff(_GitFiles now) => [
    for (final MapEntry(key: path, value: copy) in _files.entries)
      if (!now._files.containsKey(path))
        FileChange(_label(path), ChangeKind.deleted)
      else if (!_same(copy, now._files[path]))
        FileChange(_label(path), ChangeKind.modified),
    for (final path in now._files.keys)
      if (!_files.containsKey(path)) FileChange(_label(path), ChangeKind.added),
  ]..sort((a, b) => a.path.compareTo(b.path));

  static bool _same(_Copy? a, _Copy? b) =>
      a == null || b == null ? a == b : a.sameAs(b);

  /// Puts the file labelled [label] back. Returns why it failed, or null.
  String? restore(String label) {
    final path = _path(label);
    final copy = _files[path];
    if (copy == null) return _deleteEntity(path);
    return copy.write(path, () => _deleteEntity(path));
  }
}

/// How the guard treats a path.
enum _Role {
  /// A file of the package: the policy decides.
  file,

  /// One of [toolConfigFiles]: put back when changed.
  toolConfig,

  /// In one of [toolCacheDirectories]: deleted when new or changed.
  cache,
}

/// The fingerprint of a directory deputy couldn't list.
const unreadableDirectory = 'unreadable-directory:';

/// One file in a snapshot.
class _Entry {
  _Entry(this.fingerprint, {required this.ignored, this.role = _Role.file});

  final _Role role;

  /// `sha256:<hex>`, plus `+x` when executable; `link:<target>`;
  /// `stat:<size>:<modified>` for ignored files outside the watched code;
  /// or the kind of file, for anything that isn't a file or a link.
  final String fingerprint;

  /// Whether git ignored it (or a directory above it) before the run.
  final bool ignored;

  String? get linkTarget =>
      fingerprint.startsWith('link:') ? fingerprint.substring(5) : null;
}

/// A fingerprint of every file the guard watches.
class _Snapshot {
  _Snapshot(this.files, this.directories);

  final Map<String, _Entry> files;
  final Set<String> directories;

  /// Walks [root], skipping what [isOutsideGuard] names, except the parts
  /// of `.dart_tool/` the guard watches. [ignored] lists git's ignored
  /// files and directories (ending in `/`) from before the run.
  static Future<_Snapshot> take(
    String root,
    Set<String> ignored,
    Set<String> protected,
  ) async {
    final files = <String, _Entry>{};
    final directories = <String>{};
    late final Future<void> Function(Directory) dartTool;
    Future<void> walk(
      Directory dir,
      String relative,
      bool inIgnored, [
      _Role role = _Role.file,
    ]) async {
      final List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(followLinks: false);
      } on FileSystemException catch (e) {
        // A directory deputy can't read shows up as a file of its own.
        files[relative] = _Entry(
          '$unreadableDirectory${e.osError?.message ?? e.message}',
          ignored: inIgnored,
          role: role,
        );
        return;
      }
      for (final entity in entries) {
        final name = p.basename(entity.path);
        final path = relative.isEmpty ? name : '$relative/$name';
        if (path == '.dart_tool' && entity is Directory) {
          directories.add(path);
          await dartTool(entity);
          continue;
        }
        // A `.dart_tool` that isn't a directory is an ordinary path.
        if (role == _Role.file &&
            isOutsideGuard(path) &&
            path != '.dart_tool') {
          continue;
        }
        if (entity is Directory) {
          directories.add(path);
          await walk(
            entity,
            path,
            inIgnored || ignored.contains('$path/'),
            role,
          );
          continue;
        }
        final isIgnored = inIgnored || ignored.contains(path);
        final cheap =
            role == _Role.cache ||
            (isIgnored &&
                !isWatchedEvenIfIgnored(path) &&
                !protected.contains(path));
        files[path] = _Entry(
          await _fingerprint(entity, cheap: cheap),
          ignored: isIgnored,
          role: role,
        );
      }
    }

    dartTool = (Directory dir) async {
      for (final name in toolConfigFiles) {
        final path = '.dart_tool/$name';
        final entity = _entity(p.join(root, path));
        if (entity == null) continue;
        files[path] = _Entry(
          await _fingerprint(entity, cheap: false),
          ignored: true,
          role: _Role.toolConfig,
        );
      }
      for (final name in toolCacheDirectories) {
        final path = '.dart_tool/$name';
        final entity = _entity(p.join(root, path));
        if (entity is Directory) {
          directories.add(path);
          await walk(entity, path, true, _Role.cache);
        } else if (entity != null) {
          files[path] = _Entry(
            await _fingerprint(entity, cheap: true),
            ignored: true,
            role: _Role.cache,
          );
        }
      }
    };

    await walk(Directory(root), '', false);
    // Protected files count even inside skipped directories.
    for (final path in protected) {
      if (files.containsKey(path)) continue;
      final target = p.join(root, path);
      final type = FileSystemEntity.typeSync(target, followLinks: false);
      if (type == FileSystemEntityType.notFound) continue;
      files[path] = _Entry(
        await _fingerprint(
          type == FileSystemEntityType.link ? Link(target) : File(target),
          cheap: false,
        ),
        ignored: false,
      );
    }
    return _Snapshot(files, directories);
  }

  /// The entity at [path], not following links, or null when there's none.
  static FileSystemEntity? _entity(String path) =>
      switch (FileSystemEntity.typeSync(path, followLinks: false)) {
        FileSystemEntityType.notFound => null,
        FileSystemEntityType.directory => Directory(path),
        FileSystemEntityType.link => Link(path),
        _ => File(path),
      };

  /// The fingerprint of [entity], which isn't a directory. [cheap] uses the
  /// size, mode and modification and change times in place of the
  /// content.
  static Future<String> _fingerprint(
    FileSystemEntity entity, {
    required bool cheap,
  }) async {
    try {
      if (entity is Link) return 'link:${entity.targetSync()}';
      final stat = FileStat.statSync(entity.path);
      if (stat.type != FileSystemEntityType.file) {
        // A pipe or a socket: never opened, since reading could block.
        return 'type:${stat.type}';
      }
      final x = _isExecutable(stat) ? '+x' : '';
      if (cheap) {
        return 'stat:${stat.size}:${stat.mode}:'
            '${stat.modified.microsecondsSinceEpoch}:'
            '${stat.changed.microsecondsSinceEpoch}';
      }
      final digest = await sha256.bind(File(entity.path).openRead()).first;
      return 'sha256:$digest$x';
    } on FileSystemException catch (e) {
      // Unreadable now; a change in readability shows up as a change.
      return 'unreadable:${e.osError?.message ?? e.message}';
    }
  }

  /// The changes from this snapshot to [now], sorted by path.
  List<FileChange> diff(_Snapshot now) {
    final changes = <FileChange>[];
    for (final MapEntry(key: path, value: before) in files.entries) {
      final after = now.files[path];
      if (after == null) {
        changes.add(FileChange(path, ChangeKind.deleted));
      } else if (after.fingerprint != before.fingerprint) {
        changes.add(FileChange(path, ChangeKind.modified));
      }
    }
    for (final path in now.files.keys) {
      if (!files.containsKey(path)) {
        changes.add(FileChange(path, ChangeKind.added));
      }
    }
    return changes..sort((a, b) => a.path.compareTo(b.path));
  }
}

/// A ref's value for a person: a short commit, or `ref: <target>`.
String _short(String value) => value.startsWith('ref: ')
    ? value
    : value.substring(0, value.length < 7 ? value.length : 7);

String _join(List<String> items) => switch (items.length) {
  0 => '',
  1 => items.single,
  _ => '${items.sublist(0, items.length - 1).join(', ')} or ${items.last}',
};

String _quote(String arg) => RegExp(r'^[A-Za-z0-9_./:=@+-]+$').hasMatch(arg)
    ? arg
    : "'${arg.replaceAll("'", r"'\''")}'";
