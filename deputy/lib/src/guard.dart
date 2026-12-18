import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'errors.dart';
import 'git.dart';

/// What an agent may change in one phase of a run (spec §6.6).
///
/// Paths are relative to the package root, with `/` separators. A path in
/// [allowed] that ends with `/` is a directory, and allows everything inside
/// it.
/// [protected] paths may never change, even inside [allowed] and even when
/// git ignores them. `deputy.lock` is always protected.
class GuardPolicy {
  GuardPolicy({
    required this.phase,
    required this.allowed,
    required this.code,
    Iterable<String> protected = const [],
  }) : protected = {lockFile, ...protected};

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

  /// The property lock (spec §10.2). No agent may change it.
  static const lockFile = 'deputy.lock';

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

/// How a file changed.
enum ChangeKind {
  added,
  modified,
  deleted;

  String get json => name;
}

/// One file an agent changed.
class FileChange {
  const FileChange(this.path, this.kind);

  /// Relative to the package root, with `/` separators.
  final String path;
  final ChangeKind kind;

  Map<String, Object?> toJson() => {'path': path, 'change': kind.json};

  @override
  String toString() => '$path (${kind.name})';
}

/// A change the policy didn't allow.
class GuardViolation {
  const GuardViolation(this.change, {required this.protected, this.notUndone});

  final FileChange change;

  /// Whether the file is protected (`deputy.lock`, a locked test file), as
  /// opposed to outside the allowed paths.
  final bool protected;

  /// Why deputy could not undo the change, or null when it did.
  final String? notUndone;

  bool get undone => notUndone == null;

  Map<String, Object?> toJson() => {
    ...change.toJson(),
    'protected': protected,
    'undone': undone,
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
    this.violations = const [],
  });

  final GuardPolicy policy;

  /// The commit files were restored from.
  final String head;

  /// The changes the policy allows, e.g. the test files the agent wrote.
  final List<FileChange> allowed;

  /// New files outside the allowed paths that git ignores, such as
  /// `.flutter-plugins-dependencies` after `flutter test`. They're tool
  /// output, so they aren't violations.
  final List<FileChange> ignored;

  /// The changes the policy doesn't allow. deputy undid each one it could.
  final List<GuardViolation> violations;

  bool get clean => violations.isEmpty;

  /// The error for the violations, or null when there are none.
  ///
  /// [rerun] is the command that runs the agent again, e.g.
  /// `deputy generate lib/cart.dart`.
  DeputyException? error({required String rerun}) {
    if (clean) return null;
    final protected = violations.any((v) => v.protected);
    final undone = violations.where((v) => v.undone).toList();
    final left = violations.where((v) => !v.undone).toList();
    String files(int n) => n == 1 ? '1 file' : '$n files';

    final what = [
      for (final v in violations)
        '${v.change.path} (${v.change.kind.name}'
            '${v.protected ? ', protected' : ''})',
    ];
    const shown = 20;
    final list = [
      ...what.take(shown),
      if (what.length > shown) '… (${what.length - shown} more)',
    ].join(', ');
    final rule = [
      if (protected)
        'No agent may change ${_join(policy.protected.toList()..sort())}.',
      if (violations.any((v) => !v.protected))
        'During ${policy.phase}, an agent may change only '
            '${policy.allowedText}.',
    ].join(' ');
    final message = StringBuffer(
      'The agent changed ${files(violations.length)} it may not change: '
      '$list. $rule ',
    );
    if (left.isEmpty) {
      message.write(
        'deputy undid ${undone.length == 1 ? 'the change' : 'every change'}.',
      );
    } else {
      message.write(
        'deputy undid ${undone.length} and could not undo '
        '${left.length}: ${left.map((v) => '${v.change.path} '
            '(${v.notUndone})').join(', ')}.',
      );
    }

    final restore = [
      for (final v in left)
        if (v.change.kind == ChangeKind.added)
          'rm -- ${_quote(v.change.path)}'
        else
          'git checkout $head -- ${_quote(v.change.path)}',
    ];
    final fix = restore.isEmpty
        ? ''
        : 'First undo what deputy could not: `${restore.join(' && ')}`. ';
    final hint = protected
        ? '$fix${_join(policy.protected.toList()..sort())} change only '
              'through `deputy verify` and `deputy approve`. Run `$rerun` '
              'again.'
        : '${fix}Run `$rerun` again. To change files outside '
              '${policy.allowedText}, make the change yourself and commit it '
              'first.';
    return DeputyException(
      protected ? ErrorCode.guardProtectedFile : policy.code,
      message.toString(),
      hint: hint,
    );
  }

  /// Throws [error] when there are violations.
  void throwIfViolated({required String rerun}) {
    final e = error(rerun: rerun);
    if (e != null) throw e;
  }

  /// One log line per violation, for stderr.
  List<String> describe() => [
    for (final v in violations)
      'deputy: guard: ${v.change.path} was ${v.change.kind.name} '
          '(${v.protected ? 'protected' : 'outside ${policy.allowedText}'}); '
          '${v.undone ? 'undone' : 'could not undo: ${v.notUndone}'}',
  ];

  Map<String, Object?> toJson() => {
    'phase': policy.phase,
    'allowed': [for (final c in allowed) c.toJson()],
    'violations': [for (final v in violations) v.toJson()],
  };
}

/// Watches the package while an agent runs (spec §6.6).
///
/// [Guard.before] records the SHA-256 of every file in the package. After
/// the run, [after] compares, and undoes each change the [GuardPolicy]
/// doesn't allow: a tracked file comes back from the commit `HEAD` named
/// before the run (`git checkout <commit> -- <path>`), a file that had
/// uncommitted changes (or is protected) comes back from a copy taken before
/// the run, and a new file is deleted.
///
/// The snapshot skips `.git/` and `.dart_tool/` at any depth, the package's
/// `build/`, and the files git ignored before the run. A new file git
/// ignores isn't a violation, unless it's a `.gitignore` or protected.
class Guard {
  Guard._(
    this.git,
    this.policy,
    this._head,
    this._ignored,
    this._before,
    this._copies,
  );

  /// Takes the snapshot. Call [requireCleanWorkTree] first: the guard
  /// restores files from `HEAD`.
  static Future<Guard> before({
    required GitWorkTree git,
    required GuardPolicy policy,
  }) async {
    final head = git.head;
    if (head == null) {
      throw StateError('The guard needs a commit to restore files from.');
    }
    final ignored = await git.ignoredPaths();
    final snapshot = await _Snapshot.take(git.root, ignored, policy.protected);
    // A copy of each file git can't restore as it is now.
    final copies = <String, List<int>?>{};
    for (final path in await git.changedPaths()) {
      if (policy.allows(path) || isOutsideGuard(path)) continue;
      copies[path] = await _read(git.root, path);
    }
    for (final path in policy.protected) {
      copies[path] = await _read(git.root, path);
    }
    return Guard._(git, policy, head, ignored, snapshot, copies);
  }

  final GitWorkTree git;
  final GuardPolicy policy;
  final String _head;
  final Set<String> _ignored;
  final _Snapshot _before;
  final Map<String, List<int>?> _copies;

  String get _root => git.root;

  /// Compares the package with the snapshot and undoes every change the
  /// policy doesn't allow.
  Future<GuardReport> after() async {
    final now = await _Snapshot.take(_root, _ignored, policy.protected);
    final allowed = <FileChange>[];
    final restore = <FileChange>[]; // modified or deleted: bring back
    final added = <FileChange>[]; // new: delete, unless git ignores it
    for (final change in _before.diff(now)) {
      if (policy.allows(change.path)) {
        allowed.add(change);
      } else if (change.kind == ChangeKind.added &&
          !_copies.containsKey(change.path)) {
        added.add(change);
      } else {
        restore.add(change);
      }
    }

    final violations = <GuardViolation>[];
    GuardViolation violation(FileChange change, String? notUndone) =>
        GuardViolation(
          change,
          protected: policy.protected.contains(change.path),
          notUndone: notUndone,
        );

    // 1. Restore modified and deleted files, `.gitignore` files included, so
    //    the ignore rules are the ones from before the run.
    final fromGit = <String>[];
    for (final change in restore) {
      if (_copies.containsKey(change.path)) {
        violations.add(
          violation(change, _restoreCopy(change.path, _copies[change.path])),
        );
      } else {
        fromGit.add(change.path);
      }
    }
    final failed = await git.restore(fromGit, commit: _head);
    for (final change in restore) {
      if (_copies.containsKey(change.path)) continue;
      violations.add(violation(change, failed[change.path]));
    }

    // 2. New `.gitignore` files go first: they could hide other new files.
    final gitignores = [
      for (final c in added)
        if (p.posix.basename(c.path) == '.gitignore') c,
    ];
    for (final change in gitignores) {
      violations.add(violation(change, _delete(change.path)));
    }

    // 3. Other new files: tool output that git ignores may stay.
    final rest = [
      for (final c in added)
        if (!gitignores.contains(c)) c,
    ];
    final ignoredNow = await git.ignoredAmong([for (final c in rest) c.path]);
    final ignored = <FileChange>[];
    for (final change in rest) {
      if (ignoredNow.contains(change.path)) {
        ignored.add(change);
      } else {
        violations.add(violation(change, _delete(change.path)));
      }
    }
    _removeNewEmptyDirectories([
      for (final v in violations)
        if (v.change.kind == ChangeKind.added && v.undone) v.change.path,
    ]);

    int byPath(FileChange a, FileChange b) => a.path.compareTo(b.path);
    violations.sort((a, b) => byPath(a.change, b.change));
    return GuardReport(
      policy: policy,
      head: _head,
      allowed: allowed..sort(byPath),
      ignored: ignored..sort(byPath),
      violations: violations,
    );
  }

  /// Puts [path] back as it was: [bytes], or absent when null. Returns why
  /// it failed, or null.
  String? _restoreCopy(String path, List<int>? bytes) {
    if (bytes == null) return _delete(path);
    try {
      final target = p.join(_root, path);
      if (FileSystemEntity.typeSync(target, followLinks: false) !=
          FileSystemEntityType.notFound) {
        final reason = _delete(path);
        if (reason != null) return reason;
      }
      File(target)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      return null;
    } on FileSystemException catch (e) {
      return e.osError?.message ?? e.message;
    }
  }

  /// Deletes [path]. Returns why it failed, or null.
  String? _delete(String path) {
    final target = p.join(_root, path);
    try {
      switch (FileSystemEntity.typeSync(target, followLinks: false)) {
        case FileSystemEntityType.notFound:
          return null;
        case FileSystemEntityType.directory:
          Directory(target).deleteSync(recursive: true);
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
      final directory = Directory(p.join(_root, dir));
      try {
        if (directory.existsSync() && directory.listSync().isEmpty) {
          directory.deleteSync();
        }
      } on FileSystemException {
        // Leaving an empty directory behind is harmless.
      }
    }
  }
}

/// A fingerprint of every file the guard watches.
class _Snapshot {
  _Snapshot(this.files, this.directories);

  /// Path → `sha256:<hex>`, or `link:<target>` for a symbolic link.
  final Map<String, String> files;
  final Set<String> directories;

  /// Walks [root]. Skips what [isOutsideGuard] names and what [ignored]
  /// lists (git's ignored files, directories ending in `/`), but always
  /// includes [protected] files.
  static Future<_Snapshot> take(
    String root,
    Set<String> ignored,
    Set<String> protected,
  ) async {
    final files = <String, String>{};
    final directories = <String>{};
    Future<void> walk(Directory dir, String relative) async {
      await for (final entity in dir.list(followLinks: false)) {
        final name = p.basename(entity.path);
        final path = relative.isEmpty ? name : '$relative/$name';
        if (isOutsideGuard(path)) continue;
        if (entity is Directory) {
          if (ignored.contains('$path/')) continue;
          directories.add(path);
          await walk(entity, path);
        } else if (!ignored.contains(path)) {
          files[path] = await _fingerprint(entity);
        }
      }
    }

    await walk(Directory(root), '');
    for (final path in protected) {
      if (files.containsKey(path)) continue;
      final target = p.join(root, path);
      final type = FileSystemEntity.typeSync(target, followLinks: false);
      if (type == FileSystemEntityType.file) {
        files[path] = await _fingerprint(File(target));
      } else if (type == FileSystemEntityType.link) {
        files[path] = await _fingerprint(Link(target));
      }
    }
    return _Snapshot(files, directories);
  }

  static Future<String> _fingerprint(FileSystemEntity entity) async {
    try {
      if (entity is Link) return 'link:${await entity.target()}';
      final digest = await sha256.bind((entity as File).openRead()).first;
      return 'sha256:$digest';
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
      } else if (after != before) {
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

/// The bytes of the file at [path], or null when there's none.
Future<List<int>?> _read(String root, String path) async {
  final file = File(p.join(root, path));
  return file.existsSync() ? await file.readAsBytes() : null;
}

String _join(List<String> items) => switch (items.length) {
  0 => '',
  1 => items.single,
  _ => '${items.sublist(0, items.length - 1).join(', ')} or ${items.last}',
};

String _quote(String arg) => RegExp(r'^[A-Za-z0-9_./:=@+-]+$').hasMatch(arg)
    ? arg
    : "'${arg.replaceAll("'", r"'\''")}'";
