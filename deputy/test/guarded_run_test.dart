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

  @override
  String get name => 'custom';

  @override
  Future<AgentRun> run({
    required String briefPath,
    required String packageRoot,
  }) async {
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

const _files = {
  'lib/cart.dart': 'int total() => 1;\n',
  '.gitignore': '.dart_tool/\n',
};

Future<GuardedRun> _run(
  Directory dir,
  AgentAdapter agent, {
  Stream<void> interrupts = const Stream.empty(),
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
    final interrupts = StreamController<void>();
    addTearDown(interrupts.close);
    final log = <String>[];
    final e = await _thrown(
      _run(
        dir,
        _Agent((d) {
          interrupts.add(null);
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
}
