/// deputy's exit codes (spec §6.1).
abstract final class ExitCodes {
  /// Everything ran, and every test passed.
  static const ok = 0;

  /// A test failed: a property found a counterexample (or failed its
  /// health check), or a plain test failed.
  static const testFailed = 1;

  /// The tests don't compile or load: with `--agent`, the agent didn't fix
  /// them within `rounds`.
  static const compileErrors = 2;

  /// A guard or property-lock violation.
  static const violation = 3;

  /// Something outside deputy's input blocks the run: no package here, an SDK
  /// missing, or a tool deputy ran failed. `doctor` reports the same problems.
  static const blocked = 4;

  /// The command line or `deputy.yaml` is wrong, or the command can't run the
  /// way it was asked to (not implemented yet, or it needs a terminal).
  static const usage = 64;

  /// A bug in deputy itself.
  static const internal = 70;
}

/// Every error deputy reports, with its stable code and exit code.
///
/// The codes are part of deputy's contract (spec §10.2): agents match on them.
/// Never rename one. The README lists each code with its exit code, and a test
/// keeps that list complete.
enum ErrorCode {
  /// `package:args` rejected the command line.
  usageInvalid('usage.invalid', ExitCodes.usage),

  /// The command exists but isn't built yet.
  commandNotImplemented('command.not_implemented', ExitCodes.usage),

  /// A step needs to ask a person, and there's no interactive terminal.
  needsTerminal('needs.terminal', ExitCodes.usage),

  /// `deputy.yaml` isn't valid YAML.
  configInvalidYaml('config.invalid_yaml', ExitCodes.usage),

  /// `deputy.yaml` has a key deputy doesn't know.
  configUnknownKey('config.unknown_key', ExitCodes.usage),

  /// A `deputy.yaml` value has the wrong type.
  configWrongType('config.wrong_type', ExitCodes.usage),

  /// A `deputy.yaml` value has the right type but isn't allowed.
  configInvalidValue('config.invalid_value', ExitCodes.usage),

  /// `init --agent` asks for a different agent than `deputy.yaml` sets.
  initAgentDiffers('init.agent_differs', ExitCodes.usage),

  /// `init --ref` asks for a different sheriff than the package depends on.
  initSheriffDiffers('init.sheriff_differs', ExitCodes.usage),

  /// `init --skills` ran `skills get`, which exited 0, but the skills
  /// aren't on disk afterwards, or don't match the resolved sheriff's.
  skillsNotInstalled('skills.not_installed', ExitCodes.blocked),

  /// A path given to `scan` doesn't exist.
  targetNotFound('target.not_found', ExitCodes.usage),

  /// A file given to `scan` isn't a `.dart` file.
  targetNotDart('target.not_dart', ExitCodes.usage),

  /// A directory given to `scan` holds no Dart files to scan.
  targetNoDartFiles('target.no_dart_files', ExitCodes.usage),

  /// A path given to `scan` is outside the package deputy runs in, or in a
  /// package nested in it.
  targetOutsidePackage('target.outside_package', ExitCodes.usage),

  /// A Dart file given to `scan` doesn't parse.
  targetSyntaxError('target.syntax_error', ExitCodes.blocked),

  /// There's no `pubspec.yaml` in the working directory.
  packageNotFound('package.not_found', ExitCodes.blocked),

  /// `pubspec.yaml` can't be read as a package's pubspec.
  packageInvalidPubspec('package.invalid_pubspec', ExitCodes.blocked),

  /// An agent is about to run, and the package has no `pubspec.lock`:
  /// verify resolves the tests from it after an agent ran.
  packageNoLockfile('package.no_lockfile', ExitCodes.blocked),

  /// A tool deputy runs (`dart`, `flutter`, `git`) isn't on `PATH`.
  toolNotFound('tool.not_found', ExitCodes.blocked),

  /// A tool deputy ran exited with an error.
  toolFailed('tool.failed', ExitCodes.blocked),

  /// A tool deputy ran (`dart test`, `dart analyze`, `pub get`) didn't
  /// finish in time, and deputy stopped it.
  toolTimedOut('tool.timed_out', ExitCodes.blocked),

  /// `verify` found no tests: no test files under `tests` from
  /// `deputy.yaml`, or test files that declare no tests.
  verifyNoTests('verify.no_tests', ExitCodes.usage),

  /// `generate` or `verify` runs an agent, and the package isn't in a git
  /// work tree, so the guard couldn't restore what the agent changes.
  gitNoWorkTree('git.no_work_tree', ExitCodes.blocked),

  /// `generate` or `verify` runs an agent, and the package has uncommitted
  /// changes outside `test/` (or no commit yet).
  gitUncommittedChanges('git.uncommitted_changes', ExitCodes.blocked),

  /// `generate` or `verify` runs an agent, and git's index marks files in
  /// the package (`test/` included) skip-worktree or assume-unchanged: git
  /// hides their changes.
  gitIndexFlags('git.index_flags', ExitCodes.blocked),

  /// The `custom` agent is chosen, and `deputy.yaml` sets no `command`.
  agentCommandMissing('agent.command_missing', ExitCodes.usage),

  /// The agent's command (e.g. `claude`) isn't on `PATH`.
  agentNotFound('agent.not_found', ExitCodes.blocked),

  /// The agent ran and reported an error, or exited with one.
  agentFailed('agent.failed', ExitCodes.blocked),

  /// While writing tests, an agent changed files outside `test/`. deputy
  /// undid the changes.
  guardOutsideTest('guard.outside_test', ExitCodes.violation),

  /// During triage, an agent changed a file other than
  /// `.dart_tool/deputy/triage.json`. deputy undid the changes.
  guardOutsideTriageFile('guard.outside_triage_file', ExitCodes.violation),

  /// An agent changed a file no agent may change: `deputy.lock`, or a test
  /// file with a locked property. deputy undid the changes.
  guardProtectedFile('guard.protected_file', ExitCodes.violation),

  /// An agent moved `HEAD`, changed a ref (a branch, a tag, the stash,
  /// `refs/replace/`), or changed git's hooks, config or `info/` files, and
  /// nothing else. deputy put them back.
  guardGitChanged('guard.git_changed', ExitCodes.violation),

  /// In a compile-fix round, the agent deleted a test file `verify` was
  /// checking. The guard allows changes under `test/`, but not this one.
  guardTestDeleted('guard.test_deleted', ExitCodes.violation),

  /// An agent changed what it may not, and deputy could not undo all of it,
  /// or the guard itself failed. The hint says how to restore the package.
  guardNotUndone('guard.not_undone', ExitCodes.violation),

  /// A directory on the way to one of deputy's own files under
  /// `.dart_tool/deputy/` (a brief) is a link, which an earlier agent run
  /// may have planted. deputy won't write through it.
  guardLinkPlanted('guard.link_planted', ExitCodes.violation),

  /// A property in `deputy.lock` changed, or was removed or renamed, since
  /// it failed. A person must review the change and run `deputy approve`
  /// with its id.
  propertyChangedAfterFailure(
    'property.changed_after_failure',
    ExitCodes.violation,
  ),

  /// `deputy.lock` isn't a property lock deputy can read: someone edited it
  /// by hand.
  lockInvalid('lock.invalid', ExitCodes.violation),

  /// A failed property shares its full name with another test in its file,
  /// so deputy can't lock it by name.
  lockDuplicateName('lock.duplicate_name', ExitCodes.usage),

  /// `deputy approve` was given an id that isn't in `deputy.lock`.
  lockUnknownId('lock.unknown_id', ExitCodes.usage),

  /// A bug in deputy.
  internalError('internal.error', ExitCodes.internal);

  const ErrorCode(this.code, this.exitCode);

  /// The stable code agents match on, e.g. `config.unknown_key`.
  final String code;

  /// The process exit code this error ends deputy with.
  final int exitCode;
}

/// An error deputy reports to the caller: a stable [code], a [message] saying
/// what's wrong, and a [hint] giving the fix or the next command.
class DeputyException implements Exception {
  DeputyException(this.code, this.message, {required this.hint});

  /// What went wrong, as a stable code.
  final ErrorCode code;

  /// What's wrong, in one or two sentences.
  final String message;

  /// The fix, as code or as the next command to run.
  final String hint;

  /// The exit code deputy ends with.
  int get exitCode => code.exitCode;

  @override
  String toString() => 'error[${code.code}]: $message\nhint: $hint';
}
