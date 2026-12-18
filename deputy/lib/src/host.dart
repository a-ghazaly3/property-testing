import 'dart:convert';
import 'dart:io' as io;

/// The outcome of a process deputy ran.
class ProcessOutput {
  const ProcessOutput(this.exitCode, {this.stdout = '', this.stderr = ''});

  final int exitCode;
  final String stdout;
  final String stderr;
}

/// Runs other tools (`dart`, `flutter`, `git`, agents). Tests pass a fake, so
/// they need no network and no SDK.
abstract interface class ProcessRunner {
  /// Runs [executable] with [arguments] in [workingDirectory] and waits for it.
  ///
  /// [stdin], when given, is written to the process's standard input, which is
  /// then closed. No shell is involved (except for `.bat` tools on Windows), so
  /// each argument reaches the process as it is.
  ///
  /// Throws [io.ProcessException] when [executable] can't be started, for
  /// example because it isn't on `PATH`.
  Future<ProcessOutput> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    String? stdin,
  });
}

/// Runs processes with `dart:io`.
class IoProcessRunner implements ProcessRunner {
  const IoProcessRunner();

  @override
  Future<ProcessOutput> run(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    String? stdin,
  }) async {
    if (stdin != null) {
      return _runWithStdin(executable, arguments, workingDirectory, stdin);
    }
    final result = await io.Process.run(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      // `dart` and `flutter` are batch files on Windows.
      runInShell: io.Platform.isWindows,
    );
    return ProcessOutput(
      result.exitCode,
      stdout: result.stdout as String,
      stderr: result.stderr as String,
    );
  }

  Future<ProcessOutput> _runWithStdin(
    String executable,
    List<String> arguments,
    String workingDirectory,
    String stdin,
  ) async {
    final process = await io.Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      runInShell: io.Platform.isWindows,
    );
    const decoder = Utf8Decoder(allowMalformed: true);
    final stdout = process.stdout.transform(decoder).join();
    final stderr = process.stderr.transform(decoder).join();
    try {
      process.stdin.write(stdin);
      await process.stdin.close();
    } on io.IOException {
      // The process exited without reading all of its input. Its exit code
      // and output say what happened.
    }
    return ProcessOutput(
      await process.exitCode,
      stdout: await stdout,
      stderr: await stderr,
    );
  }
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
  });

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
    );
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

  /// Whether `NO_COLOR` is set to a non-empty value (https://no-color.org).
  bool get noColor => (environment['NO_COLOR'] ?? '').isNotEmpty;
}
