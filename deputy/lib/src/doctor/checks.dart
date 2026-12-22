import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../agents/custom.dart';
import '../brief/skill_references.dart';
import '../config.dart';
import '../errors.dart';
import '../git.dart';
import '../host.dart';
import '../package.dart';
import '../verify/tools.dart';

/// How one `doctor` check came out (spec §10.2).
enum CheckStatus {
  /// Nothing to fix.
  ok,

  /// Worth fixing, but it blocks no run.
  warn,

  /// It blocks a run: `doctor` exits with 4.
  fail,

  /// The check doesn't apply to this package: Flutter for a Dart package,
  /// Lean without `proofs/`.
  skipped,
}

/// One check `doctor` ran, with a hint when there's something to fix.
class DoctorCheck {
  const DoctorCheck(this.id, this.status, this.message, {this.hint, this.code});

  /// Which check, e.g. `git`. The ids are stable: [Doctor.checkIds].
  final String id;

  final CheckStatus status;

  /// What the check found, in a sentence or two.
  final String message;

  /// The fix, as code or as the next command, for [CheckStatus.warn] and
  /// [CheckStatus.fail]. Null otherwise.
  final String? hint;

  /// The error code the command that hits this problem reports, e.g.
  /// `git.uncommitted_changes`, or null when there's none.
  final ErrorCode? code;

  Map<String, Object?> toJson() => {
    'id': id,
    'status': status.name,
    'message': message,
    'hint': hint,
    'code': code?.code,
  };
}

/// The skills sheriff ships in `skills/` (spec §10.3).
const sheriffSkills = ['sheriff-use-deputy', 'sheriff-write-properties'];

/// Where `dart run skills@ get` installs skills, relative to the package
/// root, and the `--agent` that installs there (spec §10.3).
const skillDirectories = {
  '.claude/skills': 'claude',
  '.agents/skills': 'codex',
};

/// The checks behind `deputy doctor` (spec §10.2), for the package at
/// [package].
///
/// Each check reports [CheckStatus.ok], [CheckStatus.warn],
/// [CheckStatus.fail] or [CheckStatus.skipped], with a hint. A check never
/// throws for what it finds: everything goes into the report, so one run
/// shows every problem. Tools run through [processes] with a [timeout], so
/// tests need no SDK, agent or network.
class Doctor {
  Doctor({
    required this.package,
    required this.processes,
    required this.environment,
    this.timeout = const Duration(minutes: 2),
    bool? windows,
  }) : windows = windows ?? Platform.isWindows;

  final DartPackage package;
  final ProcessRunner processes;

  /// The environment deputy runs in: `PATH` finds the custom agent.
  final Map<String, String> environment;

  /// How long each `--version` call may take.
  final Duration timeout;

  final bool windows;

  /// The ids of the checks, in the order they run.
  static const checkIds = [
    'dart',
    'flutter',
    'config',
    'sheriff',
    'git',
    'agent',
    'skills',
    'lean',
  ];

  /// `deputy.yaml`, once [run] has read it. Null when there's none, or it's
  /// invalid.
  DeputyConfig? config;

  /// Whether `deputy.yaml` is invalid, once [run] has read it.
  bool configInvalid = false;

  /// The agent `deputy.yaml` configures (the default without one), or null
  /// when it's invalid. Set by [run].
  AgentName? get configuredAgent =>
      configInvalid ? null : (config ?? const DeputyConfig()).agent;

  /// The directory sheriff resolves to, once [run] has found it, or null.
  String? _sheriffRoot;

  /// The version of the sheriff the package resolves, or null.
  String? _sheriffVersion;

  /// Runs every check, in [checkIds] order.
  Future<List<DoctorCheck>> run() async {
    final checks = [await dart(), await flutter()];
    final configCheck = readConfig();
    checks.add(configCheck);
    configInvalid = configCheck.status == CheckStatus.fail;
    // Without deputy.yaml (or with an invalid one) the defaults apply.
    final settings = config ?? const DeputyConfig();
    final agentRuns = settings.agent != AgentName.print;
    checks
      ..add(sheriff(agentRuns: agentRuns))
      ..add(await git(agentRuns: agentRuns))
      ..add(
        configInvalid
            ? const DoctorCheck(
                'agent',
                CheckStatus.skipped,
                'deputy.yaml is invalid, so the agent is unknown: see the '
                    'config check.',
              )
            : await agent(settings),
      )
      ..add(skills())
      ..add(await lean());
    return checks;
  }

  /// The Dart SDK: `dart --version`. Every package needs it.
  Future<DoctorCheck> dart() => _tool(
    'dart',
    ['dart', '--version'],
    severity: CheckStatus.fail,
    describe: (output) {
      final version = RegExp(
        r'Dart SDK version: (\S+)',
      ).firstMatch(output)?.group(1);
      return version == null ? _firstLine(output) : 'Dart $version';
    },
    installHint: package.isFlutter
        ? 'Install Flutter (https://docs.flutter.dev/get-started/install), '
              'which ships Dart, and put its `bin/` directory on PATH. Then '
              'run `deputy doctor` again.'
        : 'Install the Dart SDK (https://dart.dev/get-dart), or Flutter, '
              'which ships it, and put `dart` on PATH. Then run `deputy '
              'doctor` again.',
  );

  /// The Flutter SDK: `flutter --version --machine`, for a Flutter package
  /// only.
  Future<DoctorCheck> flutter() async {
    if (!package.isFlutter) {
      return DoctorCheck(
        'flutter',
        CheckStatus.skipped,
        'Not needed: ${package.name} doesn\'t depend on the flutter SDK.',
      );
    }
    return _tool(
      'flutter',
      ['flutter', '--version', '--machine'],
      severity: CheckStatus.fail,
      describe: (output) {
        final start = output.indexOf('{');
        final end = output.lastIndexOf('}');
        if (start >= 0 && end > start) {
          try {
            final json = jsonDecode(output.substring(start, end + 1));
            if (json case {
              'frameworkVersion': final String flutter,
              'dartSdkVersion': final String dart,
            }) {
              return 'Flutter $flutter, with Dart $dart';
            }
          } on FormatException {
            // Not the machine format: show the first line.
          }
        }
        return _firstLine(output);
      },
      installHint:
          '${package.name} depends on the flutter SDK, so deputy runs '
          '`flutter pub` and `flutter test`. Install Flutter '
          '(https://docs.flutter.dev/get-started/install) and put its '
          '`bin/` directory on PATH. Then run `deputy doctor` again.',
    );
  }

  /// `deputy.yaml`: valid, or absent (the defaults apply). Sets [config].
  DoctorCheck readConfig() {
    final DeputyConfig? config;
    try {
      config = this.config = DeputyConfig.read(package.root);
    } on DeputyException catch (e) {
      return DoctorCheck(
        'config',
        CheckStatus.fail,
        e.message,
        hint: e.hint,
        code: e.code,
      );
    }
    if (config == null) {
      return const DoctorCheck(
        'config',
        CheckStatus.warn,
        'There is no ${DeputyConfig.fileName}, so deputy uses the defaults '
            '(agent: claude, tests under test/sheriff).',
        hint: 'Run `deputy init` to write one with every default spelled out.',
      );
    }
    return DoctorCheck(
      'config',
      CheckStatus.ok,
      '${DeputyConfig.fileName}: agent ${config.agent.name}, tests under '
          '${config.tests}.',
    );
  }

  /// sheriff in the package: a dependency, resolved (`pubspec.lock` and
  /// `.dart_tool/package_config.json`), at the version this deputy was
  /// built with ([sheriffVersion]).
  ///
  /// With [agentRuns], a missing `pubspec.lock` blocks: verify resolves the
  /// tests from it after an agent ran.
  DoctorCheck sheriff({required bool agentRuns}) {
    final dependency = package.sheriff;
    final tool = package.tool;
    if (dependency == null) {
      return const DoctorCheck(
        'sheriff',
        CheckStatus.fail,
        'pubspec.yaml doesn\'t depend on sheriff, so the tests deputy checks '
            'can\'t import it.',
        hint: 'Run `deputy init`, which adds sheriff as a git dev-dependency.',
      );
    }
    final lockfile = VerifyTools.lockfilePath(package);
    if (!File(lockfile).existsSync()) {
      return DoctorCheck(
        'sheriff',
        agentRuns ? CheckStatus.fail : CheckStatus.warn,
        'There is no pubspec.lock at ${p.dirname(lockfile)}, so sheriff '
            'isn\'t resolved yet.'
            '${agentRuns ? ' After an agent runs, deputy runs the tests from '
                      'pubspec.lock.' : ''}',
        hint:
            'Run `$tool pub get`${agentRuns ? ' and commit pubspec.lock' : ''}. '
            'Then run `deputy doctor` again.',
        code: agentRuns ? ErrorCode.packageNoLockfile : null,
      );
    }
    final resolved = _resolveSheriff();
    if (resolved == null) {
      return DoctorCheck(
        'sheriff',
        CheckStatus.warn,
        'sheriff (${dependency.describe()}) isn\'t in '
            '.dart_tool/package_config.json, so it isn\'t resolved yet.',
        hint: 'Run `$tool pub get`. Then run `deputy doctor` again.',
      );
    }
    final (root, version) = resolved;
    _sheriffRoot = root;
    _sheriffVersion = version;
    if (version != sheriffVersion) {
      final ref = dependency.source == 'git' && dependency.ref != null
          ? dependency.ref!
          : SheriffSource.defaultRef;
      return DoctorCheck(
        'sheriff',
        CheckStatus.warn,
        'The package resolves sheriff ${version ?? '(no version)'} '
            '(${dependency.describe()}), and this deputy was built with sheriff '
            '$sheriffVersion. Its briefs show the API sheet of $sheriffVersion, '
            'which may not match.',
        hint:
            'Use a deputy and a sheriff from the same ref. Install the deputy '
            'for this sheriff: `dart pub global activate --source git '
            '${SheriffSource.url} --git-path deputy --git-ref $ref`. Or update '
            'sheriff: `$tool pub upgrade sheriff`.',
      );
    }
    return DoctorCheck(
      'sheriff',
      CheckStatus.ok,
      'sheriff $version resolves (${dependency.describe()}).',
    );
  }

  /// Where `.dart_tool/package_config.json` says sheriff is, and the version
  /// in its pubspec, or null when it doesn't list sheriff.
  (String, String?)? _resolveSheriff() {
    final base = VerifyTools.workspaceRoot(package) ?? package.root;
    final file = File(p.join(base, '.dart_tool', 'package_config.json'));
    if (!file.existsSync()) return null;
    try {
      final json = jsonDecode(file.readAsStringSync());
      if (json case {'packages': final List<Object?> packages}) {
        for (final entry in packages) {
          if (entry case {'name': 'sheriff', 'rootUri': final String rootUri}) {
            final root = p.fromUri(file.uri.resolve(rootUri));
            return (root, _pubspecVersion(root));
          }
        }
      }
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
    return null;
  }

  static String? _pubspecVersion(String root) {
    final file = File(p.join(root, 'pubspec.yaml'));
    if (!file.existsSync()) return null;
    return RegExp(
      r'^version:\s*(\S+)\s*$',
      multiLine: true,
    ).firstMatch(file.readAsStringSync())?.group(1);
  }

  /// A git work tree with nothing uncommitted outside `test/`: the
  /// precondition of a run with an agent (spec §6.1). It blocks only when
  /// the configured agent runs ([agentRuns]); `print` runs none.
  Future<DoctorCheck> git({required bool agentRuns}) async {
    try {
      await requireCleanWorkTree(
        processes,
        package.root,
        rerun: 'deputy doctor',
      );
    } on DeputyException catch (e) {
      return DoctorCheck(
        'git',
        agentRuns ? CheckStatus.fail : CheckStatus.warn,
        agentRuns
            ? e.message
            : '${e.message} Only a run with an agent needs this, and the '
                  'configured agent, print, runs none.',
        hint: e.hint,
        code: e.code,
      );
    }
    return const DoctorCheck(
      'git',
      CheckStatus.ok,
      'A git work tree with nothing uncommitted outside test/, so deputy can '
          'undo what an agent changes.',
    );
  }

  /// The configured agent's CLI: `claude --version` for Claude Code, the
  /// first word of `command` on `PATH` for a custom agent.
  Future<DoctorCheck> agent(DeputyConfig config) async {
    switch (config.agent) {
      case AgentName.print:
        return const DoctorCheck(
          'agent',
          CheckStatus.ok,
          'print: deputy writes the brief and runs no agent. Give the brief '
              'to yours.',
        );
      case AgentName.claude:
        return _tool(
          'agent',
          ['claude', '--version'],
          severity: CheckStatus.fail,
          notFound: ErrorCode.agentNotFound,
          failed: ErrorCode.agentFailed,
          describe: (output) => 'claude ${_firstLine(output)}',
          installHint:
              'Install Claude Code and put `claude` on PATH: `npm install -g '
              '@anthropic-ai/claude-code`, then run `claude` once to sign in. '
              'Or choose another agent in ${DeputyConfig.fileName}, e.g. '
              '`agent: print`, which writes the brief for any agent.',
        );
      case AgentName.custom:
        final CustomAdapter adapter;
        try {
          adapter = CustomAdapter.fromConfig(processes, config.command);
        } on DeputyException catch (e) {
          return DoctorCheck(
            'agent',
            CheckStatus.fail,
            e.message,
            hint: e.hint,
            code: e.code,
          );
        }
        final executable = adapter.words.first;
        final found = findExecutable(
          executable,
          environment: environment,
          workingDirectory: package.root,
          windows: windows,
        );
        if (found == null) {
          return DoctorCheck(
            'agent',
            CheckStatus.fail,
            'custom: `$executable`, the first word of `command` in '
                '${DeputyConfig.fileName}, is not on PATH.',
            hint:
                'Put `$executable` on PATH, or write its full path in '
                '`command`. deputy runs it without a shell, from the package '
                'root.',
            code: ErrorCode.agentNotFound,
          );
        }
        return DoctorCheck(
          'agent',
          CheckStatus.ok,
          'custom: `$executable` is on PATH.',
        );
    }
  }

  /// The sheriff skills in `.claude/skills/` and `.agents/skills/`, and
  /// whether they're the files the resolved sheriff ships. Missing or
  /// different skills never block a run: they only warn.
  ///
  /// This is a check of its own, apart from `init --skills` (ticket B12).
  DoctorCheck skills() {
    final installed = <String, List<String>>{
      for (final dir in skillDirectories.keys)
        dir: [
          for (final name in sheriffSkills)
            if (File(p.join(package.root, dir, name, 'SKILL.md')).existsSync())
              name,
        ],
    }..removeWhere((_, names) => names.isEmpty);
    final install = skillDirectories.entries
        .map(
          (e) =>
              '`dart run skills@ get -p sheriff --all --agent ${e.value}` '
              'for ${e.key}/',
        )
        .join(', and ');
    final hint =
        'Install them from the sheriff the package resolves: $install. It '
        'overwrites local edits to them.';
    if (installed.isEmpty) {
      return DoctorCheck(
        'skills',
        CheckStatus.warn,
        'The sheriff skills aren\'t installed: neither '
            '${skillDirectories.keys.map((d) => '$d/').join(' nor ')} has them. '
            'They teach an agent in its own session to write properties and '
            'drive deputy.',
        hint: hint,
      );
    }
    final where = installed.keys.map((d) => '$d/').join(' and ');
    final missing = [
      for (final MapEntry(key: dir, value: names) in installed.entries)
        for (final name in sheriffSkills)
          if (!names.contains(name)) '$dir/$name',
    ];
    final sheriffRoot = _sheriffRoot;
    if (sheriffRoot == null) {
      return DoctorCheck(
        'skills',
        CheckStatus.warn,
        'The sheriff skills are in $where, but sheriff doesn\'t resolve, so '
            'deputy can\'t tell whether they match its version.',
        hint: 'Fix the sheriff check first, then run `deputy doctor` again.',
      );
    }
    final differ = [
      for (final MapEntry(key: dir, value: names) in installed.entries)
        for (final name in names)
          if (!_sameFiles(
            p.join(sheriffRoot, 'skills', name),
            p.join(package.root, dir, name),
          ))
            '$dir/$name',
    ];
    if (missing.isNotEmpty || differ.isNotEmpty) {
      final version = _sheriffVersion ?? '(no version)';
      return DoctorCheck(
        'skills',
        CheckStatus.warn,
        [
          if (missing.isNotEmpty) 'Missing: ${missing.join(', ')}.',
          if (differ.isNotEmpty)
            '${differ.join(', ')} differ${differ.length == 1 ? 's' : ''} '
                'from the files sheriff $version ships: installed from '
                'another sheriff version, or edited.',
        ].join(' '),
        hint: hint,
      );
    }
    return DoctorCheck(
      'skills',
      CheckStatus.ok,
      'Installed in $where, the same files sheriff $_sheriffVersion ships.',
    );
  }

  /// The Lean toolchain (`lake --version`), only when the package has
  /// `proofs/`. Only `deputy prove` needs it, so it never blocks.
  Future<DoctorCheck> lean() async {
    if (!Directory(p.join(package.root, 'proofs')).existsSync()) {
      return const DoctorCheck(
        'lean',
        CheckStatus.skipped,
        'Not needed: the package has no proofs/ directory. Only `deputy '
            'prove` uses Lean.',
      );
    }
    return _tool(
      'lean',
      ['lake', '--version'],
      severity: CheckStatus.warn,
      describe: _firstLine,
      installHint:
          'Install Lean with elan, which reads the toolchain from '
          'proofs/lean-toolchain: `curl https://raw.githubusercontent.com/'
          'leanprover/elan/master/elan-init.sh -sSf | sh`. Only `deputy '
          'prove` needs it.',
    );
  }

  /// Runs [command] (a `--version` call) and reports what it printed, or
  /// why it didn't run, at [severity].
  Future<DoctorCheck> _tool(
    String id,
    List<String> command, {
    required CheckStatus severity,
    required String Function(String output) describe,
    required String installHint,
    ErrorCode notFound = ErrorCode.toolNotFound,
    ErrorCode failed = ErrorCode.toolFailed,
  }) async {
    final shown = '`${command.join(' ')}`';
    final ProcessOutput output;
    try {
      output = await processes.run(
        command.first,
        command.sublist(1),
        workingDirectory: package.root,
        timeout: timeout,
      );
    } on ProcessException catch (e) {
      return DoctorCheck(
        id,
        severity,
        '`${command.first}` could not be started: ${e.message}.',
        hint: installHint,
        code: notFound,
      );
    }
    if (output.timedOut) {
      return DoctorCheck(
        id,
        severity,
        '$shown didn\'t finish in ${timeout.inSeconds} seconds, so deputy '
        'stopped it.',
        hint:
            'Run $shown yourself to see what it waits for (a first run may '
            'download something, or ask a question). Then run `deputy '
            'doctor` again.',
        code: ErrorCode.toolTimedOut,
      );
    }
    if (output.exitCode != 0) {
      return DoctorCheck(
        id,
        severity,
        '$shown failed with exit code ${output.exitCode}: '
        '${_firstLine('${output.stderr}\n${output.stdout}')}',
        hint:
            'Run $shown yourself to see what it reports, and fix it. Then '
            'run `deputy doctor` again.',
        code: failed,
      );
    }
    return DoctorCheck(
      id,
      CheckStatus.ok,
      describe('${output.stdout}\n${output.stderr}'),
    );
  }
}

/// Whether the directory [installed] holds exactly the files of [source],
/// byte for byte. `skills get` copies a skill's directory as it is.
bool _sameFiles(String source, String installed) {
  Map<String, List<int>> files(String root) {
    final directory = Directory(root);
    if (!directory.existsSync()) return const {};
    return {
      for (final file
          in directory
              .listSync(recursive: true, followLinks: false)
              .whereType<File>())
        p.relative(file.path, from: root).replaceAll(r'\', '/'): file
            .readAsBytesSync(),
    };
  }

  final want = files(source);
  final have = files(installed);
  if (want.isEmpty || want.length != have.length) return false;
  for (final MapEntry(key: path, value: bytes) in want.entries) {
    final other = have[path];
    if (other == null || other.length != bytes.length) return false;
    for (var i = 0; i < bytes.length; i++) {
      if (other[i] != bytes[i]) return false;
    }
  }
  return true;
}

/// Where [name] would be started from: itself when it holds a path
/// separator (relative to [workingDirectory]), otherwise the first match on
/// `PATH` in [environment], trying `PATHEXT`'s extensions on [windows].
/// Null when there's none.
String? findExecutable(
  String name, {
  required Map<String, String> environment,
  required String workingDirectory,
  bool windows = false,
}) {
  final context = windows ? p.windows : p.posix;
  bool isFile(String path) {
    if (!FileSystemEntity.isFileSync(path)) return false;
    // Windows has no execute bits; elsewhere one of them must be set.
    return windows || File(path).statSync().mode & 0x49 != 0;
  }

  if (name.contains('/') || (windows && name.contains(r'\'))) {
    final path = context.isAbsolute(name)
        ? name
        : context.join(workingDirectory, name);
    return isFile(path) ? path : null;
  }
  final extensions = windows
      ? [
          '',
          for (final e
              in (environment['PATHEXT'] ?? '.COM;.EXE;.BAT;.CMD').split(';'))
            if (e.isNotEmpty) e.toLowerCase(),
        ]
      : [''];
  for (final dir in (environment['PATH'] ?? '').split(windows ? ';' : ':')) {
    if (dir.isEmpty) continue;
    for (final extension in extensions) {
      final candidate = context.join(dir, '$name$extension');
      if (isFile(candidate)) return candidate;
    }
  }
  return null;
}

/// The first non-empty line of [text], or `(no output)`.
String _firstLine(String text) {
  for (final line in text.split('\n')) {
    if (line.trim().isNotEmpty) return line.trim();
  }
  return '(no output)';
}
