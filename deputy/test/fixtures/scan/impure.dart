// Impure (spec §6.3): each function has one sign of an effect.
import 'dart:io';
import 'dart:math';

var counter = 0;

class Registry {
  static int created = 0;
  static final List<String> names = [];
}

int nextId() => counter++;

int currentCount() => counter;

int registryCount() => Registry.created;

void register(String name) => Registry.names.add(name);

void greet(String name) => print('Hello, $name');

String readConfig(String path) => File(path).readAsStringSync();

int secondsSinceEpoch() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

int rollDie() => Random().nextInt(6) + 1;

void sortInPlace(List<int> numbers) => numbers.sort();

/// Impure only through the private helper it calls.
void logTwice(String message) {
  _log(message);
  _log(message);
}

void _log(String message) => stderr.writeln(message);

int timeIt(void Function() work) {
  final watch = Stopwatch()..start();
  work();
  return watch.elapsedMicroseconds;
}
