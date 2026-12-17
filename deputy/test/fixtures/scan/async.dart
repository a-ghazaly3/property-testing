// Async (spec §6.3): Future, Stream, await and async bodies aren't pure.
import 'dart:async';

Future<int> fetchCount() async => 42;

Future<String> fetchName() async {
  final count = await fetchCount();
  return 'item $count';
}

Future<int> later(int value) => Future.value(value);

Stream<int> countTo(int n) async* {
  for (var i = 1; i <= n; i++) {
    yield i;
  }
}

/// Synchronous, but schedules work with a Timer.
void remindLater(void Function() reminder) =>
    Timer(const Duration(seconds: 1), reminder);

/// A sync generator is fine.
Iterable<int> evens(int n) sync* {
  for (var i = 0; i < n; i += 2) {
    yield i;
  }
}
