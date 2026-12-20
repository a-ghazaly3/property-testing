// Runs real processes (`sleep`, `sh`), so it needs a POSIX system.
@TestOn('!windows')
library;

import 'dart:io';

import 'package:deputy/src/host.dart';
import 'package:test/test.dart';

void main() {
  group('IoProcessRunner', () {
    const runner = IoProcessRunner();
    const timeout = Duration(seconds: 1);

    test('returns the output of a process that finishes in time', () async {
      final result = await runner.run(
        'sh',
        ['-c', 'echo out; echo err >&2; exit 3'],
        workingDirectory: Directory.systemTemp.path,
        timeout: const Duration(seconds: 30),
      );
      expect(result.timedOut, isFalse);
      expect(result.exitCode, 3);
      expect(result.stdout, 'out\n');
      expect(result.stderr, 'err\n');
    });

    test('stops a process that runs past its timeout with SIGTERM', () async {
      final clock = Stopwatch()..start();
      final result = await runner.run(
        'sleep',
        ['30'],
        workingDirectory: Directory.systemTemp.path,
        timeout: timeout,
      );
      clock.stop();
      expect(result.timedOut, isTrue);
      expect(result.exitCode, -ProcessSignal.sigterm.signalNumber);
      expect(clock.elapsed, lessThan(timeout + IoProcessRunner.killGrace));
    });

    test('kills a process that ignores SIGTERM', () async {
      final clock = Stopwatch()..start();
      // An ignored signal stays ignored across exec, so sleep ignores it.
      final result = await runner.run(
        'sh',
        ['-c', 'trap "" TERM; exec sleep 30'],
        workingDirectory: Directory.systemTemp.path,
        timeout: timeout,
      );
      clock.stop();
      expect(result.timedOut, isTrue);
      expect(result.exitCode, -ProcessSignal.sigkill.signalNumber);
      expect(clock.elapsed, lessThan(timeout + IoProcessRunner.killGrace * 2));
    });
  });
}
