import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:path/path.dart' as p;

/// The outcome of a process deputy ran.
class ProcessOutput {
  const ProcessOutput(
    this.exitCode, {
    this.stdout = '',
    this.stderr = '',
    this.timedOut = false,
  });

  final int exitCode;
  final String stdout;
  final String stderr;

  /// Whether the process ran past its timeout and was killed. [stdout] and
  /// [stderr] then hold what it wrote until then.
  final bool timedOut;
}

/// Runs other tools (`dart`, `flutter`, `git`, agents). Tests pass a fake, so
/// they need no network and no SDK.
abstract interface class ProcessRunner {
  /// Runs [executable] with [arguments] in [workingDirectory] and waits for it.
  ///
  /// [stdin], when given, is written to the process's standard input, which is
  /// then closed. No shell is involved, so each argument reaches the process
  /// as it is. (On Windows, a `.bat` or `.cmd` tool such as `flutter` can only
  /// run through `cmd.exe`, which reads `%` and `^` in arguments.)
  ///
  /// [environment] adds to (or overrides) deputy's own environment.
  ///
  /// [signals], when given, are passed on to the process while it runs: the
  /// first one as it is, every later one as SIGKILL, so a process that
  /// ignores the first still stops.
  ///
  /// With a [timeout], a process still running when it ends is stopped:
  /// SIGTERM, then SIGKILL after [IoProcessRunner.killGrace]. The result then
  /// has [ProcessOutput.timedOut] set.
  ///
  /// Once a signalled or stopped process has exited, deputy waits at most
  /// [signalledOutputWait] for the rest of its output, since a child it
  /// leaves running may hold the pipes open.
  ///
  /// Throws [io.ProcessException] when [executable] can't be started, for
  /// example because it isn't on `PATH`.
  Future<ProcessOutput> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    String? stdin,
    Map<String, String>? environment,
    Duration? timeout,
    Stream<io.ProcessSignal>? signals,
  });
}

/// How long [ProcessRunner.run] waits for the output of a process it passed
/// a signal to, once that process has exited.
const signalledOutputWait = Duration(seconds: 2);

/// Runs processes with `dart:io`.
class IoProcessRunner implements ProcessRunner {
  const IoProcessRunner();

  /// How long a process that ran past its timeout gets to exit after
  /// SIGTERM, before SIGKILL.
  static const killGrace = Duration(seconds: 5);

  @override
  Future<ProcessOutput> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    String? stdin,
    Map<String, String>? environment,
    Duration? timeout,
    Stream<io.ProcessSignal>? signals,
  }) async {
    if (stdin != null || signals != null || timeout != null) {
      return _start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        stdin: stdin,
        environment: environment,
        timeout: timeout,
        signals: signals,
      );
    }
    final result = await io.Process.run(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
      runInShell: _shell(executable),
    );
    return ProcessOutput(
      result.exitCode,
      stdout: result.stdout as String,
      stderr: result.stderr as String,
    );
  }

  Future<ProcessOutput> _start(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    required String? stdin,
    required Map<String, String>? environment,
    required Duration? timeout,
    required Stream<io.ProcessSignal>? signals,
  }) async {
    final process = await io.Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
      runInShell: _shell(executable),
    );
    final stdout = _Output(process.stdout);
    final stderr = _Output(process.stderr);
    var signalled = 0;
    final forwarding = signals?.listen((signal) {
      signalled++;
      process.kill(signalled == 1 ? signal : io.ProcessSignal.sigkill);
    });
    try {
      try {
        if (stdin != null) process.stdin.write(stdin);
        await process.stdin.close();
      } on io.IOException {
        // The process exited without reading all of its input. Its exit code
        // and output say what happened.
      }
      var timedOut = false;
      final exitCode = timeout == null
          ? await process.exitCode
          : await process.exitCode.timeout(
              timeout,
              onTimeout: () {
                timedOut = true;
                process.kill();
                return process.exitCode.timeout(
                  killGrace,
                  onTimeout: () {
                    process.kill(io.ProcessSignal.sigkill);
                    return process.exitCode;
                  },
                );
              },
            );
      final wait = signalled > 0 || timedOut ? signalledOutputWait : null;
      return ProcessOutput(
        exitCode,
        stdout: await stdout.text(wait),
        stderr: await stderr.text(wait),
        timedOut: timedOut,
      );
    } finally {
      await forwarding?.cancel();
    }
  }
}

/// A process's output stream, decoded as it arrives, so what came before a
/// cut-off is kept.
class _Output {
  _Output(Stream<List<int>> stream) {
    _subscription = stream
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(_text.write, onDone: _done.complete);
  }

  final _text = StringBuffer();
  final _done = Completer<void>();
  late final StreamSubscription<String> _subscription;

  /// Everything the stream carried, once it closes, or after [wait] when
  /// given.
  Future<String> text(Duration? wait) async {
    if (wait == null) {
      await _done.future;
    } else {
      await _done.future.timeout(wait, onTimeout: _subscription.cancel);
    }
    return _text.toString();
  }
}

/// Whether [executable] must run through the shell: only on Windows, and
/// only for a batch file (`flutter.bat`), which nothing else can start.
bool _shell(String executable) =>
    io.Platform.isWindows &&
    needsWindowsShell(
      executable,
      path: io.Platform.environment['PATH'] ?? '',
      pathExt: io.Platform.environment['PATHEXT'] ?? '',
      exists: (file) => io.File(file).existsSync(),
    );

/// Whether Windows would start [executable] from a `.bat` or `.cmd` file,
/// searching [path] with the extensions in [pathExt] the way `cmd.exe` does.
bool needsWindowsShell(
  String executable, {
  required String path,
  required String pathExt,
  required bool Function(String file) exists,
}) {
  const batch = {'.bat', '.cmd'};
  final context = p.windows;
  final extension = context.extension(executable).toLowerCase();
  if (extension.isNotEmpty) return batch.contains(extension);
  final extensions = [
    for (final e in (pathExt.isEmpty ? '.COM;.EXE;.BAT;.CMD' : pathExt).split(
      ';',
    ))
      if (e.isNotEmpty) e.toLowerCase(),
  ];
  final directories = executable.contains(RegExp(r'[\\/]'))
      ? ['']
      : [
          for (final d in path.split(';'))
            if (d.isNotEmpty) d,
        ];
  for (final directory in directories) {
    for (final e in extensions) {
      final candidate = directory.isEmpty
          ? '$executable$e'
          : context.join(directory, '$executable$e');
      if (exists(candidate)) return batch.contains(e);
    }
  }
  return false;
}

/// Everything deputy takes from the process it runs in: output streams,
/// terminal detection, environment, working directory and process running.
///
/// [Host.io] is the real one. Tests build their own, so they control whether
/// there's a terminal and what each tool returns.
class Host {
  Host({
    required this.stdout,
    required this.stderr,
    required this.workingDirectory,
    required this.processes,
    this.stdoutIsTerminal = false,
    this.stdinIsTerminal = false,
    this.supportsAnsi = false,
    this.environment = const {},
    this.interrupts = const Stream.empty(),
    String? Function()? readLine,
  }) : readLine = readLine ?? _noInput;

  static String? _noInput() => null;

  /// The host for a real run of `deputy`.
  factory Host.io() {
    bool hasTerminal(bool Function() check) {
      try {
        return check();
      } on io.StdoutException {
        return false;
      } on io.StdinException {
        return false;
      }
    }

    return Host(
      stdout: io.stdout,
      stderr: io.stderr,
      workingDirectory: io.Directory.current.path,
      processes: const IoProcessRunner(),
      stdoutIsTerminal: hasTerminal(() => io.stdout.hasTerminal),
      stdinIsTerminal: hasTerminal(() => io.stdin.hasTerminal),
      supportsAnsi: hasTerminal(() => io.stdout.supportsAnsiEscapes),
      environment: io.Platform.environment,
      interrupts: _signals(),
      readLine: io.stdin.readLineSync,
    );
  }

  /// Ctrl-C (SIGINT), and SIGTERM where there is one. While something
  /// listens, the signal doesn't end deputy.
  static Stream<io.ProcessSignal> _signals() {
    final subscriptions = <StreamSubscription<io.ProcessSignal>>[];
    late final StreamController<io.ProcessSignal> controller;
    controller = StreamController<io.ProcessSignal>.broadcast(
      onListen: () {
        subscriptions.add(
          io.ProcessSignal.sigint.watch().listen(controller.add),
        );
        if (!io.Platform.isWindows) {
          subscriptions.add(
            io.ProcessSignal.sigterm.watch().listen(controller.add),
          );
        }
      },
      onCancel: () async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
        subscriptions.clear();
      },
    );
    return controller.stream;
  }

  /// Where results go: one JSON document with `--json`, a summary without.
  final StringSink stdout;

  /// Where logs, warnings and (without `--json`) errors go.
  final StringSink stderr;

  /// The directory deputy was started in. Commands treat it as the package root.
  final String workingDirectory;

  final ProcessRunner processes;

  final bool stdoutIsTerminal;
  final bool stdinIsTerminal;

  /// Whether stdout understands ANSI escapes (colour).
  final bool supportsAnsi;

  final Map<String, String> environment;

  /// Fires on Ctrl-C (and SIGTERM), with the signal. Listening stops the
  /// signal from ending deputy, so the guard can check an agent run before
  /// deputy exits.
  final Stream<io.ProcessSignal> interrupts;

  /// Reads one line a person typed on stdin, or null at the end of input.
  /// Only for a step that may prompt (`Output.canPrompt`).
  final String? Function() readLine;

  /// Whether `NO_COLOR` is set to a non-empty value (https://no-color.org).
  bool get noColor => (environment['NO_COLOR'] ?? '').isNotEmpty;
}
