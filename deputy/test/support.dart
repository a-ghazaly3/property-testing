import 'dart:convert';
import 'dart:io';

import 'package:deputy/src/brief/skill_references.dart';
import 'package:deputy/src/cli.dart';
import 'package:deputy/src/host.dart';
import 'package:deputy/src/skills.dart';
import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:yaml_edit/yaml_edit.dart';

/// One process deputy asked to run.
class ProcessCall {
  ProcessCall(
    this.executable,
    this.arguments,
    this.workingDirectory, {
    this.stdin,
    this.signals,
    this.environment,
    this.timeout,
  });

  final String executable;
  final List<String> arguments;
  final String workingDirectory;

  /// What deputy wrote to the process's stdin, or null.
  final String? stdin;

  /// The signals deputy passes on to the process, or null.
  final Stream<ProcessSignal>? signals;

  /// The variables deputy added to the process's environment, or null.
  final Map<String, String>? environment;

  /// How long deputy let the process run, or null for no limit.
  final Duration? timeout;

  List<String> get command => [executable, ...arguments];
}

/// A [ProcessRunner] that runs nothing. By default it acts like a successful
/// `pub add`: it writes the dependency into pubspec.yaml, as pub would.
class FakeProcessRunner implements ProcessRunner {
  FakeProcessRunner({this.onRun});

  /// Replaces the default behaviour when set.
  final Future<ProcessOutput> Function(ProcessCall call)? onRun;

  final calls = <ProcessCall>[];

  @override
  Future<ProcessOutput> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    String? stdin,
    Stream<ProcessSignal>? signals,
    Map<String, String>? environment,
    Duration? timeout,
  }) async {
    final call = ProcessCall(
      executable,
      arguments,
      workingDirectory,
      stdin: stdin,
      signals: signals,
      environment: environment,
      timeout: timeout,
    );
    calls.add(call);
    if (onRun != null) return onRun!(call);
    return simulatePubAdd(call);
  }

  /// Runs [call] for real. Tests pass `git` through, on a temporary
  /// repository.
  static Future<ProcessOutput> real(ProcessCall call) =>
      const IoProcessRunner().run(
        call.executable,
        call.arguments,
        workingDirectory: call.workingDirectory,
        stdin: call.stdin,
        signals: call.signals,
        environment: call.environment,
        timeout: call.timeout,
      );

  /// Runs `git` for real, answers `dart` and `flutter` like a toolchain
  /// whose tests all pass ([passingTool]), and hands every other call to
  /// [agent].
  static FakeProcessRunner withGit(
    Future<ProcessOutput> Function(ProcessCall call) agent,
  ) => FakeProcessRunner(
    onRun: (call) => switch (call.executable) {
      'git' => real(call),
      'dart' || 'flutter' => passingTool(call),
      _ => agent(call),
    },
  );

  /// Answers a `dart` or `flutter` call from `verify` like a toolchain whose
  /// tests all pass: `test` replays the recorded passing stream.
  static Future<ProcessOutput> passingTool(ProcessCall call) async =>
      call.arguments.first == 'test'
      ? ProcessOutput(
          0,
          stdout: fixtureStream('passing', call.workingDirectory),
        )
      : const ProcessOutput(0);

  /// The calls that weren't to `git`, `dart` or `flutter`.
  List<ProcessCall> get agentCalls => calls
      .where((c) => !const {'git', 'dart', 'flutter'}.contains(c.executable))
      .toList();

  /// Does what `<tool> pub add dev:<name>@<json descriptor>` does to the
  /// pubspec.
  static Future<ProcessOutput> simulatePubAdd(ProcessCall call) async {
    final args = call.arguments;
    if (args.length != 3 || args[0] != 'pub' || args[1] != 'add') {
      return ProcessOutput(64, stderr: 'fake: unexpected command $args');
    }
    final match = RegExp(r'^dev:(\w+):(.*)$').firstMatch(args[2]);
    if (match == null) {
      return ProcessOutput(64, stderr: 'fake: bad argument ${args[2]}');
    }
    final file = File(p.join(call.workingDirectory, 'pubspec.yaml'));
    final editor = YamlEditor(file.readAsStringSync());
    final descriptor = jsonDecode(match[2]!) as Object;
    final devDeps = editor.parseAt([
      'dev_dependencies',
    ], orElse: () => wrapAsYamlNode(null));
    if (devDeps.value is Map) {
      editor.update(['dev_dependencies', match[1]!], descriptor);
    } else {
      editor.update(['dev_dependencies'], {match[1]!: descriptor});
    }
    file.writeAsStringSync(editor.toString());
    return const ProcessOutput(0, stdout: 'Changed 1 dependency!');
  }
}

/// The skills a fake resolved sheriff ships (path → content, under
/// `skills/`).
const fakeSheriffSkills = {
  'sheriff-use-deputy/SKILL.md': '---\nname: sheriff-use-deputy\n---\n',
  'sheriff-write-properties/SKILL.md':
      '---\nname: sheriff-write-properties\n---\n',
  'sheriff-write-properties/references/api.md': '# API\n',
};

/// Makes [dir] resolve sheriff to a copy inside it (`third_party/sheriff/`,
/// as a path dependency would), whose `skills/` holds [skills], and returns
/// that `skills/` directory.
String resolveFakeSheriff(
  Directory dir, {
  Map<String, String> skills = fakeSheriffSkills,
}) {
  final root = p.join(dir.path, 'third_party', 'sheriff');
  writeFiles(dir, {
    for (final MapEntry(:key, :value) in skills.entries)
      'third_party/sheriff/skills/$key': value,
    '.dart_tool/package_config.json': jsonEncode({
      'configVersion': 2,
      'packages': [
        {
          'name': 'sheriff',
          'rootUri': '../third_party/sheriff',
          'packageUri': 'lib/',
        },
      ],
    }),
  });
  return p.join(root, 'skills');
}

/// A fake `skills get` and `pub add`. `pub add` acts like
/// [FakeProcessRunner.simulatePubAdd]. `skills get` copies the resolved
/// sheriff's skills (from `.dart_tool/package_config.json`, as
/// [resolveFakeSheriff] writes it) into the agent's directory, unless
/// [installs] is false or leaves that agent out: then it prints that it
/// found nothing and still exits 0, as the real one does.
///
/// With [dartRun] false, `dart run skills@` fails as it does on Dart 3.11.
/// With [activated] false, `dart pub global run skills` fails as it does
/// when the CLI isn't activated.
FakeProcessRunner skillsRunner({
  Set<String> installs = const {'claude', 'codex'},
  bool dartRun = true,
  bool activated = true,
  Future<ProcessOutput> Function(ProcessCall call)? onSkills,
}) => FakeProcessRunner(
  onRun: (call) async {
    final command = call.command;
    if (command.length > 2 && command[1] == 'pub' && command[2] == 'add') {
      return FakeProcessRunner.simulatePubAdd(call);
    }
    final String prefix;
    if (command.take(3).join(' ') == 'dart run skills@') {
      if (!dartRun) {
        return const ProcessOutput(
          255,
          stderr: 'Could not find package `skills@` or file `skills@`\n',
        );
      }
      prefix = 'dart run skills@';
    } else if (command.take(5).join(' ') == 'dart pub global run skills') {
      if (!activated) {
        return const ProcessOutput(65, stderr: 'No active package skills.\n');
      }
      prefix = 'dart pub global run skills';
    } else {
      return ProcessOutput(64, stderr: 'fake: unexpected command $command');
    }
    if (onSkills != null) return onSkills(call);
    final arguments = command.skip(prefix.split(' ').length).join(' ');
    final agent = RegExp(
      r'^get -p sheriff --all --agent (\w+)$',
    ).firstMatch(arguments)?[1];
    if (agent == null) {
      return ProcessOutput(64, stderr: 'fake: bad arguments $arguments');
    }
    final source = p.join(
      call.workingDirectory,
      'third_party',
      'sheriff',
      'skills',
    );
    if (!installs.contains(agent) ||
        !File(
          p.join(call.workingDirectory, '.dart_tool', 'package_config.json'),
        ).existsSync()) {
      return const ProcessOutput(
        0,
        stdout: 'None of the requested packages were found in dependencies.\n',
      );
    }
    final target = agent == 'claude' ? '.claude/skills' : '.agents/skills';
    final names = <String>{};
    for (final file in Directory(
      source,
    ).listSync(recursive: true).whereType<File>()) {
      final relative = p.relative(file.path, from: source);
      names.add(p.split(relative).first);
      File(p.join(call.workingDirectory, target, relative))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(file.readAsBytesSync());
    }
    final label = agent == 'claude' ? 'claude' : 'generic';
    return ProcessOutput(
      0,
      stdout:
          '${[for (final n in names) '  [$label] Installed $n'].join('\n')}\n'
          'Installed ${names.length} skill(s) for $label at $target.\n',
    );
  },
);

/// What one run of deputy printed and returned.
class Run {
  Run(this.exitCode, this.stdout, this.stderr, this.calls);

  final int exitCode;
  final String stdout;
  final String stderr;
  final List<ProcessCall> calls;

  /// stdout as the one JSON document it must be with `--json`.
  Map<String, Object?> get json {
    final lines = stdout.trimRight().split('\n');
    expect(lines, hasLength(1), reason: 'stdout must be one JSON document');
    return jsonDecode(lines.single) as Map<String, Object?>;
  }

  /// The error object of a `deputy.error/1` document.
  Map<String, Object?> get error {
    final document = json;
    expect(document['schema'], 'deputy.error/1');
    return document['error'] as Map<String, Object?>;
  }
}

/// Runs deputy in memory, in [directory], with the given terminal and
/// environment. With `--json` in [args], the output is also checked against
/// its JSON Schema.
Future<Run> deputy(
  List<String> args, {
  String? directory,
  FakeProcessRunner? processes,
  bool terminal = false,
  bool stdinTerminal = false,
  Map<String, String> environment = const {},
  Stream<ProcessSignal> interrupts = const Stream.empty(),
  List<String> answers = const [],
}) async {
  final input = List.of(answers);
  final out = StringBuffer();
  final err = StringBuffer();
  final runner = processes ?? FakeProcessRunner();
  final code = await runDeputy(
    args,
    Host(
      stdout: out,
      stderr: err,
      workingDirectory: directory ?? Directory.current.path,
      processes: runner,
      stdoutIsTerminal: terminal,
      stdinIsTerminal: stdinTerminal,
      supportsAnsi: terminal,
      environment: environment,
      interrupts: interrupts,
      readLine: () => input.isEmpty ? null : input.removeAt(0),
    ),
  );
  final run = Run(code, out.toString(), err.toString(), runner.calls);
  if (wantsJson(args)) expectMatchesSchema(run.json);
  return run;
}

/// A fresh package in a temporary directory, deleted after the test.
Directory package(String pubspec, {String? deputyYaml}) {
  final dir = Directory.systemTemp.createTempSync('deputy_test_');
  addTearDown(() => dir.deleteSync(recursive: true));
  File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync(pubspec);
  if (deputyYaml != null) {
    File(p.join(dir.path, 'deputy.yaml')).writeAsStringSync(deputyYaml);
  }
  return dir;
}

/// Where the scan fixtures live, one small Dart file per pattern, reach tag
/// and purity case.
final scanFixtures = Directory(p.join('test', 'fixtures', 'scan'));

/// A fresh package whose `lib/` holds copies of the scan fixtures [names]
/// (all of them when null), deleted after the test.
///
/// Scanning a copy keeps each test's `.dart_tool/deputy/scan.json` apart.
/// The fixtures import only `dart:` libraries, so the copy needs no
/// `pub get`.
Directory fixturePackage([List<String>? names]) {
  final dir = package('name: fixtures\nenvironment:\n  sdk: ^3.5.0\n');
  final lib = Directory(p.join(dir.path, 'lib'))..createSync();
  for (final file in scanFixtures.listSync().whereType<File>()) {
    final name = p.basename(file.path);
    if (names == null || names.contains(name)) {
      file.copySync(p.join(lib.path, name));
    }
  }
  return dir;
}

/// Runs `git` [args] in [dir], with a fixed identity and no hooks or
/// signing from the user's own configuration. Fails the test when git fails.
String git(Directory dir, List<String> args) {
  final result = Process.runSync('git', [
    '-c',
    'user.name=deputy test',
    '-c',
    'user.email=deputy@example.com',
    '-c',
    'commit.gpgsign=false',
    '-c',
    'core.hooksPath=${p.join(dir.path, '.no-hooks')}',
    ...args,
  ], workingDirectory: dir.path);
  if (result.exitCode != 0) {
    fail('git ${args.join(' ')} failed: ${result.stderr}');
  }
  return result.stdout as String;
}

/// The `pubspec.lock` [gitPackage] commits: a package with no dependencies.
const pubspecLock = '''
# Generated by pub
# See https://dart.dev/tools/pub/glossary#lockfile
packages: {}
sdks:
  dart: ">=3.5.0 <4.0.0"
''';

/// A package with [files] (path → content) in a fresh git repository, all
/// committed, deleted after the test. It has a `pubspec.lock` unless
/// [lockfile] is false: an agent runs only on a package that has one.
Directory gitPackage(
  Map<String, String> files, {
  String pubspec = 'name: my_app\nenvironment:\n  sdk: ^3.5.0\n',
  String? deputyYaml,
  bool lockfile = true,
}) {
  final dir = package(pubspec, deputyYaml: deputyYaml);
  writeFiles(dir, {if (lockfile) 'pubspec.lock': pubspecLock, ...files});
  git(dir, ['init', '-q']);
  git(dir, ['add', '-A']);
  git(dir, ['commit', '-q', '-m', 'Before deputy']);
  return dir;
}

/// Writes [files] (path → content) into [dir], creating directories.
void writeFiles(Directory dir, Map<String, String> files) {
  files.forEach((path, content) {
    File(p.join(dir.path, path))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
  });
}

/// The content of [path] in [dir], or null when there's no such file.
String? readFile(Directory dir, String path) {
  final file = File(p.join(dir.path, path));
  return file.existsSync() ? file.readAsStringSync() : null;
}

const dartPubspec = '''
name: my_app
environment:
  sdk: ^3.5.0

dependencies:
  path: ^1.9.0

dev_dependencies:
  test: ^1.25.6
''';

const flutterPubspec = '''
name: my_flutter_app
environment:
  sdk: ^3.5.0

dependencies:
  flutter:
    sdk: flutter

dev_dependencies:
  flutter_test:
    sdk: flutter

flutter:
  uses-material-design: true
''';

final _schemas = <String, JsonSchema>{};

/// The JSON Schema in doc/schema/ for a schema id like `deputy.init/1`.
JsonSchema schemaFor(String id) {
  final match = RegExp(r'^deputy\.([a-z]+)/(\d+)$').firstMatch(id);
  if (match == null) fail('Not a deputy schema id: $id');
  return _schemas.putIfAbsent(id, () {
    final file = File(
      p.join('doc', 'schema', '${match[1]}-${match[2]}.schema.json'),
    );
    return JsonSchema.create(
      jsonDecode(file.readAsStringSync()),
      refProvider: _localSchemas,
    );
  });
}

/// Where the schemas' `$id`s point. A `$ref` to another schema there reads
/// the local file in doc/schema/.
const _schemaBase =
    'https://github.com/a-ghazaly3/property-testing/blob/main/deputy/doc/schema/';

final _localSchemas = RefProvider.sync((String ref) {
  if (!ref.startsWith(_schemaBase)) return null;
  final name = Uri.parse(ref).pathSegments.last;
  return jsonDecode(File(p.join('doc', 'schema', name)).readAsStringSync())
      as Map<String, dynamic>;
});

/// Checks [document] against the schema its `schema` field names.
void expectMatchesSchema(Map<String, Object?> document) {
  expect(document.keys.first, 'schema', reason: '"schema" must come first');
  final result = schemaFor(document['schema'] as String).validate(document);
  expect(
    result.isValid,
    isTrue,
    reason: '${result.errors.join('\n')}\n${jsonEncode(document)}',
  );
}

/// The recorded test-event stream [name] from `test/fixtures/verify/`, with
/// the package root it was recorded in, [streamRoot], replaced by [root].
String fixtureStream(
  String name,
  String root, {
  String streamRoot = '/home/me/cart',
}) => File(
  p.join('test', 'fixtures', 'verify', '$name.jsonl'),
).readAsStringSync().replaceAll(streamRoot, p.normalize(root));

/// Fake `dart` and `flutter` tools for `verify`, in the package at [dir].
///
/// `format` and `pub get` succeed (or `pub get` returns [pub]). Each
/// `analyze` takes the next of [analyses] (output, with `{root}` replaced
/// by the package root, and exit code), and is clean once they run out.
/// Each `test` takes the next of [testOutputs], then of [tests] (a recorded
/// stream's name and the exit code it was recorded with). `git` runs for
/// real, and every other command is the [agent].
class FakeTools {
  FakeTools(
    this.dir, {
    List<(String, int)> analyses = const [],
    List<(String, int)> tests = const [],
    List<ProcessOutput> testOutputs = const [],
    this.pub = const ProcessOutput(0, stdout: 'Got dependencies!'),
    this.agent,
    this.before,
    this.streamRoot = '/home/me/cart',
  }) : _analyses = List.of(analyses),
       _tests = [
         ...testOutputs,
         for (final (name, exitCode) in tests)
           ProcessOutput(
             exitCode,
             stdout: fixtureStream(name, dir.path, streamRoot: streamRoot),
           ),
       ];

  final Directory dir;
  final ProcessOutput pub;
  final Future<ProcessOutput> Function(ProcessCall call)? agent;

  /// Called before each `dart` or `flutter` call is answered.
  final void Function(ProcessCall call)? before;

  /// The package root the recorded streams name.
  final String streamRoot;

  final List<(String, int)> _analyses;
  final List<ProcessOutput> _tests;

  late final FakeProcessRunner runner = FakeProcessRunner(onRun: _run);

  Future<ProcessOutput> _run(ProcessCall call) async {
    if (call.executable == 'git') return FakeProcessRunner.real(call);
    if (call.executable != 'dart' && call.executable != 'flutter') {
      if (agent == null) {
        return ProcessOutput(127, stderr: 'fake: no agent for ${call.command}');
      }
      return agent!(call);
    }
    before?.call(call);
    switch (call.arguments.first) {
      case 'format':
        return const ProcessOutput(0, stdout: 'Formatted 1 file.');
      case 'analyze':
        if (_analyses.isEmpty) return const ProcessOutput(0);
        final (output, exitCode) = _analyses.removeAt(0);
        return ProcessOutput(
          exitCode,
          stdout: output.replaceAll('{root}', p.normalize(dir.path)),
        );
      case 'pub':
        return pub;
      case 'test':
        if (_tests.isEmpty) {
          return const ProcessOutput(70, stderr: 'fake: no test run left');
        }
        return _tests.removeAt(0);
    }
    return ProcessOutput(
      64,
      stderr: 'fake: unexpected command ${call.command}',
    );
  }
}

/// `.dart_tool/deputy/report.json` in [dir], checked against its schema.
Map<String, Object?> readReport(Directory dir) {
  final json =
      jsonDecode(readFile(dir, '.dart_tool/deputy/report.json')!)
          as Map<String, Object?>;
  expectMatchesSchema(json);
  return json;
}

/// One property in a made-up test-event stream.
class StreamProperty {
  const StreamProperty(
    this.file,
    this.groups,
    this.description,
    this.line, {
    this.failed = false,
  });

  final String file;
  final String groups;
  final String description;
  final int line;
  final bool failed;

  String get name => '$groups $description';

  StreamProperty failing() =>
      StreamProperty(file, groups, description, line, failed: true);
}

/// A `dart test --reporter json` stream in which [properties] ran.
ProcessOutput propertyStream(
  Directory dir,
  List<StreamProperty> properties, {
  int exitCode = 0,
}) {
  final root = p.normalize(dir.path);
  final events = <Map<String, Object?>>[
    {'protocolVersion': '0.1.2', 'type': 'start', 'time': 0},
  ];
  var id = 0;
  for (final prop in properties) {
    final suite = id++;
    events
      ..add({
        'suite': {'id': suite, 'platform': 'vm', 'path': prop.file},
        'type': 'suite',
      })
      ..add({
        'test': {
          'id': id,
          'name': 'loading ${prop.file}',
          'suiteID': suite,
          'groupIDs': [],
          'line': null,
          'url': null,
        },
        'type': 'testStart',
      })
      ..add({
        'testID': id,
        'result': 'success',
        'hidden': true,
        'type': 'testDone',
      });
    final test = ++id;
    id++;
    final record = {
      'schema': 1,
      'property': prop.description,
      'kind': 'forAll',
      'status': prop.failed ? 'failed' : 'passed',
      'verdict': prop.failed ? null : 'tested',
      'wording': prop.failed
          ? null
          : 'held on 100 random cases (seed 00000396). With 95% confidence, '
                'fewer than 3.0% of generated inputs break it.',
      'evidence': {
        'cases': prop.failed ? 0 : 100,
        'invalid': 0,
        'seed': '00000396',
        'platform': 'vm',
        'exhaustive': null,
      },
      'failure': prop.failed
          ? {
              'error': 'Expected: [-1] Actual: [1]',
              'errorType': 'TestFailure',
              'counterexample': [
                {'label': 'xs', 'value': '[-1]'},
              ],
              'steps': null,
              'notes': [],
              'casesBeforeFailure': 1,
              'shrinks': 3,
              'reproduce': 'sheriff1:AgABAQ',
            }
          : null,
      'statistics': {'collect': {}, 'classify': {}, 'cover': []},
      'healthCheck': null,
    };
    events
      ..add({
        'test': {
          'id': test,
          'name': prop.name,
          'suiteID': suite,
          'groupIDs': [],
          'line': 408,
          'url': 'package:sheriff/src/api/property.dart',
          'root_line': prop.line,
          'root_column': 5,
          'root_url': 'file://$root/${prop.file}',
        },
        'type': 'testStart',
      })
      ..add({
        'testID': test,
        'messageType': 'print',
        'message': 'SHERIFF/1 ${jsonEncode(record)}',
        'type': 'print',
      })
      ..add({
        'testID': test,
        'result': prop.failed ? 'failure' : 'success',
        'hidden': false,
        'type': 'testDone',
      });
  }
  events.add({'success': exitCode == 0, 'type': 'done'});
  return ProcessOutput(exitCode, stdout: events.map(jsonEncode).join('\n'));
}

/// The directory of [dir]'s fake sheriff, as its pubspec names it.
String fakeSheriffPath(Directory dir) => p.join(dir.path, '.sheriff');

/// A fake sheriff checkout in [parent]/.sheriff: a pubspec with [version],
/// and both skills, each with a reference file.
Directory fakeSheriff(Directory parent, {String version = sheriffVersion}) {
  final dir = Directory(p.join(parent.path, '.sheriff'));
  writeFiles(dir, {
    'pubspec.yaml': 'name: sheriff\nversion: $version\n',
    for (final name in sheriffSkillNames) ...{
      'skills/$name/SKILL.md': '---\nname: $name\n---\n# $name\n',
      'skills/$name/references/api.md': '# $name API\n',
    },
  });
  return dir;
}

String packageConfig(String sheriffRoot) => jsonEncode({
  'configVersion': 2,
  'packages': [
    {
      'name': 'sheriff',
      'rootUri': Uri.directory(sheriffRoot).toString(),
      'packageUri': 'lib/',
    },
  ],
});

/// A committed package that passes every check with [doctorTools]: sheriff
/// as a path dependency on a fake sheriff, resolved, a `deputy.yaml`, and
/// the skills copied into each of [skills].
///
/// The fake sheriff lives in `.sheriff/` inside the package, which
/// `.gitignore` leaves out, with `.dart_tool/`.
Directory readyPackage({
  String deputyYaml = 'agent: claude\n',
  bool flutter = false,
  bool sheriff = true,
  bool lockfile = true,
  bool resolved = true,
  String sheriffAt = sheriffVersion,
  List<String> skills = const ['.claude/skills', '.agents/skills'],
}) {
  final dir = gitPackage(
    {
      '.gitignore': '.dart_tool/\n.sheriff/\n',
      'lib/cart.dart': 'int total() => 1;\n',
    },
    pubspec: 'name: my_app\nenvironment:\n  sdk: ^3.5.0\n',
    deputyYaml: deputyYaml,
    lockfile: lockfile,
  );
  final fake = fakeSheriff(dir, version: sheriffAt);
  final pubspec = StringBuffer('name: my_app\nenvironment:\n  sdk: ^3.5.0\n');
  if (flutter) {
    pubspec.write('dependencies:\n  flutter:\n    sdk: flutter\n');
  }
  if (sheriff) {
    pubspec.write('dev_dependencies:\n  sheriff:\n    path: ${fake.path}\n');
  }
  writeFiles(dir, {
    'pubspec.yaml': pubspec.toString(),
    if (resolved) '.dart_tool/package_config.json': packageConfig(fake.path),
    for (final target in skills)
      for (final name in sheriffSkillNames) ...{
        '$target/$name/SKILL.md': readFile(fake, 'skills/$name/SKILL.md')!,
        '$target/$name/references/api.md': readFile(
          fake,
          'skills/$name/references/api.md',
        )!,
      },
  });
  git(dir, ['add', '-A']);
  git(dir, ['commit', '-qm', 'Set up for deputy']);
  return dir;
}

/// Tools for doctor: `git` runs for real, and `dart`, `flutter`, `claude`
/// and `lake` answer `--version` like installed ones, unless [answers]
/// replaces the answer or [missing] leaves the tool off PATH.
FakeProcessRunner doctorTools({
  Map<String, ProcessOutput> answers = const {},
  Set<String> missing = const {},
}) => FakeProcessRunner(
  onRun: (call) async {
    if (call.executable == 'git') return FakeProcessRunner.real(call);
    if (missing.contains(call.executable)) {
      throw ProcessException(
        call.executable,
        call.arguments,
        'No such file or directory',
        2,
      );
    }
    final answer = answers[call.executable] ?? _installed[call.executable];
    if (answer == null) {
      return ProcessOutput(64, stderr: 'fake: unexpected ${call.command}');
    }
    return answer;
  },
);

const _installed = {
  'dart': ProcessOutput(
    0,
    stdout:
        'Dart SDK version: 3.11.0 (stable) (Tue Dec 1 00:00:00 2026 +0000) '
        'on "macos_arm64"\n',
  ),
  'flutter': ProcessOutput(
    0,
    stdout:
        '{\n  "frameworkVersion": "3.41.9",\n  "channel": "stable",\n'
        '  "dartSdkVersion": "3.11.0"\n}\n',
  ),
  'claude': ProcessOutput(0, stdout: '2.1.0 (Claude Code)\n'),
  'lake': ProcessOutput(
    0,
    stdout: 'Lake version 5.0.0 (Lean version 4.26.0)\n',
  ),
};
