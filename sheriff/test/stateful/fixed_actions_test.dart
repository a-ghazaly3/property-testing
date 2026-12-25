// initialActions and finalActions (0.2; kiri_check's Initialize and
// Finalize).
import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/stateful/stateful.dart';
import 'package:test/test.dart';

final class Account {
  bool open = false;
  int balance = 0;
  final List<String> log = [];
}

final class AccountModel {
  bool open = false;
  int balance = 0;
}

final class AccountBehaviour extends Behaviour<AccountModel, Account> {
  AccountBehaviour({this.buggyClose = false, this.skipOpen = false});

  final bool buggyClose;
  final bool skipOpen;

  @override
  Harness<Account> get harness => Harness(create: Account.new);

  @override
  AccountModel initial() => AccountModel();

  @override
  List<Action<AccountModel, Account>> get initialActions => [
        action('open',
            precondition: (_) => !skipOpen,
            args: (t) => t.draw(integers(min: 0, max: 5), label: 'deposit'),
            run: (sut, deposit) => sut
              ..log.add('open')
              ..open = true
              ..balance = deposit,
            update: (model, deposit) => model
              ..open = true
              ..balance = deposit),
      ];

  @override
  List<Action<AccountModel, Account>> get actions => [
        action('deposit',
            precondition: (model) => model.open,
            args: (t) => t.draw(integers(min: 1, max: 9), label: 'amount'),
            run: (sut, amount) => sut
              ..log.add('deposit')
              ..balance += amount,
            update: (model, amount) => model.balance += amount),
        action('look', run: (sut, _) => sut.log.add('look')),
      ];

  @override
  List<Action<AccountModel, Account>> get finalActions => [
        action('close',
            run: (sut, _) {
              sut.log.add('close');
              final paidOut = buggyClose && sut.balance > 20 ? 20 : sut.balance;
              sut.open = false;
              return paidOut;
            },
            postcondition: (model, _, paidOut) =>
                expect(paidOut, model.balance, reason: 'paid out')),
      ];

  @override
  List<Invariant<AccountModel, Account>> get properties => [
        Invariant('balance matches',
            (model, sut) => expect(sut.balance, model.balance)),
      ];
}

void main() {
  test('initial actions run first and final actions last, in every case',
      () async {
    final logs = <List<String>>[];
    final behaviour = _Logging(logs);
    await runStateful(
      description: 'fixed steps',
      behaviour: behaviour,
      settings: const Settings(seed: 1, runs: 30, maxSteps: 5),
      overrides: const SheriffOverrides(),
    );
    expect(logs, hasLength(30));
    for (final log in logs) {
      expect(log.first, 'open');
      expect(log.last, 'close');
      expect(log.where((e) => e == 'open' || e == 'close'), hasLength(2));
      expect(log.length, lessThanOrEqualTo(7));
    }
  });

  test('a fixed action whose precondition is false is skipped', () async {
    await runStateful(
      description: 'no open',
      behaviour: AccountBehaviour(skipOpen: true),
      settings: const Settings(seed: 1, runs: 20),
      overrides: const SheriffOverrides(),
    );
  });

  test('a failing final action is reported with every step, shrunk', () async {
    try {
      await runStateful(
        description: 'buggy close',
        behaviour: AccountBehaviour(buggyClose: true),
        settings: const Settings(seed: 1, runs: 200, maxSteps: 10),
        overrides: const SheriffOverrides(),
      );
      fail('did not fail');
    } on PropertyFailure catch (failure) {
      final message = failure.message!;
      expect(message, contains('1. open(deposit: '));
      expect(message, contains('close()'));
      expect(message, contains('postcondition of close failed at step'));
      // 21 paid in, the fewest deposits that reach it, then close.
      final steps = RegExp(r'^  \d+\. ', multiLine: true).allMatches(message);
      expect(steps.length, lessThanOrEqualTo(5));
    }
  });
}

final class _Logging extends AccountBehaviour {
  _Logging(this.logs);

  final List<List<String>> logs;

  @override
  Harness<Account> get harness => Harness(
        create: Account.new,
        dispose: (sut) => logs.add(sut.log),
      );
}
