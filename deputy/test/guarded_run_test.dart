import 'dart:async';
import 'dart:io';

import 'package:deputy/src/agents/agent.dart';
import 'package:deputy/src/agents/guarded_run.dart';
import 'package:deputy/src/errors.dart';
import 'package:deputy/src/git.dart';
import 'package:deputy/src/guard.dart';
import 'package:deputy/src/host.dart';
import 'package:test/test.dart';

import 'support.dart';

/// An agent that runs [body] in the package and returns a run with [status].
class _Agent implements AgentAdapter {
  _Agent(this.body, {this.status = AgentRunStatus.succeeded});

  final void Function(Directory package) body;
  final AgentRunStatus status;

  /// The signals runGuarded passed to the last run.
  Stream<ProcessSignal>? signals;

  @override
  String get name => 'custom';

  @override
  Future<AgentRun> run({
    required String briefPath,
    required String packageRoot,
    Stream<ProcessSignal>? signals,
  }) async {
    this.signals = signals;
    body(Directory(packageRoot));
    return AgentRun(
      agent: name,
      status: status,
      command: const ['fake-agent'],
      exitCode: status == AgentRunStatus.succeeded ? 0 : 1,
      costUsd: 0.25,
      error: status == AgentRunStatus.succeeded ? null : 'gave up',
    );
  }
}

/// An agent whose process starts only after a first signal, then gets a
/// second.
class _SignalledAgent implements AgentAdapter {
  _SignalledAgent(this.interrupts);

  final StreamController<ProcessSignal> interrupts;

  /// The signals its process got.
  final got = <ProcessSignal>[];

  @override
  String get name => 'custom';

  @override
  Future<AgentRun> run({
    required String briefPath,
    required String packageRoot,
    Stream<ProcessSignal>? signals,
  }) async {
    interrupts.add(ProcessSignal.sigterm);
    await pumpEventQueue();
    final process = signals!.listen(got.add);
    interrupts.add(ProcessSignal.sigint);
    await pumpEventQueue();
    await process.cancel();
    return AgentRun(
      agent: name,
      status: AgentRunStatus.failed,
      command: const ['fake-agent'],
      exitCode: -9,
      error: 'killed',
    );
  }
}

const _files = {
  'lib/cart.dart': 'int total() => 1;\n',
  '.gitignore': '.dart_tool/\n',
};

Future<GuardedRun> _run(
  Directory dir,
  AgentAdapter agent, {
  Stream<ProcessSignal> interrupts = const Stream.empty(),
  List<String>? log,
}) async => runGuarded(
  agent: agent,
  git: await requireCleanWorkTree(
    const IoProcessRunner(),
    dir.path,
    rerun: 'x',
  ),
  policy: GuardPolicy.generation(),
  briefPath: '${dir.path}/brief.md',
  target: 'lib/cart.dart',
  rerun: 'deputy generate lib/cart.dart',
  log: (log ?? []).add,
  interrupts: interrupts,
);

Future<GuardedRunException> _thrown(Future<Object?> body) async {
  try {
    await body;
  } on GuardedRunException catch (e) {
    return e;
  }
  fail('Expected a GuardedRunException.');
}

void main() {
  test('returns the run and the report', () async {
    final dir = gitPackage(_files);
    final (:run, :report) = await _run(
      dir,
      _Agent((d) => writeFiles(d, {'test/cart_test.dart': '// new\n'})),
    );
    expect(run.costUsd, 0.25);
    expect(report.clean, isTrue);
    expect(report.allowed.single.path, 'test/cart_test.dart');
  });

  test('a git failure before the run is a GuardedRunException', () async {
    final dir = gitPackage(_files);
    final processes = FakeProcessRunner(
      onRun: (call) async => call.arguments.contains('for-each-ref')
          ? const ProcessOutput(128, stderr: 'fatal: broken refs\n')
          : FakeProcessRunner.real(call),
    );
    var ran = false;
    final e = await _thrown(
      runGuarded(
        agent: _Agent((_) => ran = true),
        git: await requireCleanWorkTree(processes, dir.path, rerun: 'x'),
        policy: GuardPolicy.generation(),
        briefPath: '${dir.path}/brief.md',
        target: 'lib/cart.dart',
        rerun: 'deputy generate lib/cart.dart',
        log: (_) {},
      ),
    );
    expect(e.code, ErrorCode.toolFailed);
    expect(e.message, contains('fatal: broken refs'));
    expect(e.run, isNull);
    expect(e.report, isNull);
    expect(ran, isFalse);
  });

  group('an error in the agent adapter that is not deputy\'s', () {
    test('passes through once the guard has checked', () async {
      final dir = gitPackage(_files);
      await expectLater(
        _run(
          dir,
          _Agent((d) {
            writeFiles(d, {'test/cart_test.dart': '// half\n'});
            throw StateError('adapter bug');
          }),
        ),
        throwsA(isA<StateError>()),
      );
      expect(readFile(dir, 'test/cart_test.dart'), '// half\n');
    });

    test('loses to a violation, which is undone', () async {
      final dir = gitPackage(_files);
      final e = await _thrown(
        _run(
          dir,
          _Agent((d) {
            writeFiles(d, {'lib/cart.dart': '// broken\n'});
            throw StateError('adapter bug');
          }),
        ),
      );
      expect(e.code, ErrorCode.guardOutsideTest);
      expect(e.run, isNull);
      expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
    });
  });

  test('a violation carries the run and the report', () async {
    final dir = gitPackage(_files);
    final e = await _thrown(
      _run(dir, _Agent((d) => writeFiles(d, {'lib/cart.dart': '// broken\n'}))),
    );
    expect(e.code, ErrorCode.guardOutsideTest);
    expect(e.exitCode, 3);
    expect(e.run!.costUsd, 0.25);
    expect(e.report!.violations.single.change.path, 'lib/cart.dart');
    expect(readFile(dir, 'lib/cart.dart'), _files['lib/cart.dart']);
  });

  test('a failed agent carries the run and the report', () async {
    final dir = gitPackage(_files);
    final e = await _thrown(
      _run(
        dir,
        _Agent(
          (d) => writeFiles(d, {'test/cart_test.dart': '// half\n'}),
          status: AgentRunStatus.failed,
        ),
      ),
    );
    expect(e.code, ErrorCode.agentFailed);
    expect(e.run!.error, 'gave up');
    expect(e.report!.allowed.single.path, 'test/cart_test.dart');
  });

  test('an interrupt waits for the agent, then the guard checks', () async {
    final dir = gitPackage(_files);
    final interrupts = StreamController<ProcessSignal>();
    addTearDown(interrupts.close);
    final log = <String>[];
    final e = await _thrown(
      _run(
        dir,
        _Agent((d) {
          interrupts.add(ProcessSignal.sigint);
          writeFiles(d, {'test/cart_test.dart': '// half\n'});
        }),
        interrupts: interrupts.stream,
        log: log,
      ),
    );
    expect(e.code, ErrorCode.agentFailed);
    expect(e.message, endsWith('it was interrupted'));
    expect(e.run!.status, AgentRunStatus.failed);
    expect(e.report!.allowed.single.path, 'test/cart_test.dart');
    expect(log.first, startsWith('deputy: interrupted.'));
    // The subscription ends with the run, so the next signal ends deputy.
    expect(interrupts.hasListener, isFalse);
  });

  test(
    'passes each signal on, even one from before the agent started',
    () async {
      final dir = gitPackage(_files);
      final interrupts = StreamController<ProcessSignal>();
      addTearDown(interrupts.close);
      final log = <String>[];
      final agent = _SignalledAgent(interrupts);
      final e = await _thrown(
        _run(dir, agent, interrupts: interrupts.stream, log: log),
      );
      expect(agent.got, [ProcessSignal.sigterm, ProcessSignal.sigint]);
      expect(e.code, ErrorCode.agentFailed);
      expect(e.message, endsWith('it was interrupted'));
      expect(log, [
        startsWith('deputy: interrupted. Passing the signal on to the agent'),
        startsWith('deputy: interrupted again. Killing the agent'),
      ]);
    },
  );

  test('a signal during the check stops deputy too', () async {
    final dir = gitPackage(_files);
    final interrupts = StreamController<ProcessSignal>();
    addTearDown(interrupts.close);
    final log = <String>[];
    final agent = _Agent((d) {
      writeFiles(d, {'test/cart_test.dart': '// done\n'});
    });
    final run = _run(dir, agent, interrupts: interrupts.stream, log: log);
    // The agent has run by the time the guard's git calls are under way.
    await Future<void>.delayed(Duration.zero);
    while (agent.signals == null) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    interrupts.add(ProcessSignal.sigint);
    final e = await _thrown(run);
    expect(e.code, ErrorCode.agentFailed);
    expect(e.message, endsWith('it was interrupted'));
    expect(log.first, startsWith('deputy: interrupted. The guard is checking'));
  });
}
