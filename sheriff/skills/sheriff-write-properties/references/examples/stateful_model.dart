// Pattern: a stateful model.
//
// Use it for a class whose methods change its state, where what one call
// returns depends on the calls before it: queues, caches, registries,
// editors. Write a model, a small and obviously correct version of the state
// in plain Dart, and let sheriff run random sequences of calls on both.
//
// It catches bugs that need a particular order of calls to show, such as an
// id that comes back to life or a size that goes stale, and shrinks them to the
// shortest sequence of steps that still fails.
//
// Run it with `dart test example/stateful_model.dart`.
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

// The code under test (the SUT). In a real package it lives in lib/.

/// Print jobs, printed in the order they were submitted.
final class PrintQueue {
  final _jobs = <int, String>{};
  var _nextId = 1;

  /// The number of jobs waiting.
  int get waiting => _jobs.length;

  /// Adds [document] to the end of the queue. Returns its job id: ids count
  /// up from 1 in the order jobs are submitted.
  int submit(String document) {
    _jobs[_nextId] = document;
    return _nextId++;
  }

  /// Takes job [id] off the queue. Returns false when it isn't waiting:
  /// already printed or already cancelled.
  bool cancel(int id) => _jobs.remove(id) != null;

  /// Prints the oldest waiting job and returns its document, or returns null
  /// when no job is waiting.
  String? printNext() => _jobs.isEmpty ? null : _jobs.remove(_jobs.keys.first);
}

// The model: the jobs as a plain list, oldest first. No map and no clever
// bookkeeping: it should be easy to believe.
final class QueueModel {
  var nextId = 1;
  final jobs = <({int id, String document})>[];

  // What the SUT's last call should have returned. Each action's update
  // works it out from the model, and its postcondition, which runs after
  // update, compares it with what the SUT did return.
  Object? expected;
}

final class PrintQueueBehaviour extends Behaviour<QueueModel, PrintQueue> {
  // A pool hands values from one step to later ones. `submit` adds the ids
  // the SUT returns, and `cancel` draws from them, so it cancels real jobs.
  final ids = Pool<int>('ids');

  // A fresh queue for every case, so cases don't leak into each other.
  @override
  Harness<PrintQueue> get harness => Harness(create: PrintQueue.new);

  @override
  QueueModel initial() => QueueModel();

  // List every pool here: sheriff empties them at the start of each case.
  @override
  List<Pool<Object?>> get pools => [ids];

  @override
  List<Action<QueueModel, PrintQueue>> get actions => [
        action(
          'submit',
          // Size: the queue never looks inside a document, so short ones
          // are enough to tell jobs apart.
          args: (t) =>
              t.draw(strings(alphabet: 'abc', maxLength: 3), label: 'doc'),
          run: (sut, document) {
            // Fill the pool in run: it holds what the SUT really returned.
            final id = sut.submit(document);
            ids.add(id);
            return id;
          },
          update: (model, document) {
            // "ids count up from 1 in the order jobs are submitted"
            final id = model.nextId++;
            model.jobs.add((id: id, document: document));
            model.expected = id;
          },
          postcondition: (model, _, result) => expect(result, model.expected),
        ),
        action(
          'cancel',
          // An empty pool has nothing to draw. The precondition says when
          // the action can run; until then sheriff picks other actions.
          precondition: (_) => !ids.isEmpty,
          // draw(), not consume(): the id stays in the pool, so a later
          // step can cancel the same job again, or after it printed.
          args: (t) => t.draw(ids.draw(), label: 'id'),
          run: (sut, id) => sut.cancel(id),
          update: (model, id) {
            model.expected = model.jobs.any((job) => job.id == id);
            model.jobs.removeWhere((job) => job.id == id);
          },
          postcondition: (model, _, result) => expect(result, model.expected),
        ),
        // No precondition: the doc says what an empty queue does.
        action(
          'printNext',
          run: (sut, _) => sut.printNext(),
          update: (model, _) => model.expected =
              model.jobs.isEmpty ? null : model.jobs.removeAt(0).document,
          postcondition: (model, _, result) => expect(result, model.expected),
        ),
      ];

  // Checked after every step, whatever the step was.
  @override
  List<Invariant<QueueModel, PrintQueue>> get properties => [
        Invariant(
          'the waiting count matches the model',
          (model, sut) => expect(sut.waiting, model.jobs.length),
        ),
      ];
}

void main() {
  group('PrintQueue', () {
    stateful('matches a list of jobs', PrintQueueBehaviour());
  });
}
