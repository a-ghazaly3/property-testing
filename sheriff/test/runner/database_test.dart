// The failure database (0.2, P6; spec §3.7). It writes files, so it runs on
// the VM only.
@TestOn('vm')
library;

import 'dart:io';

import 'package:sheriff/sheriff.dart';
import 'package:sheriff/src/platform/overrides.dart';
import 'package:sheriff/src/runner/runner.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late SheriffOverrides overrides;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('sheriff_db_');
    overrides = SheriffOverrides(database: true, databaseDir: dir.path);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<PropertyFailure?> run(
    void Function(TestCase t) body, {
    required int seed,
    Settings? settings,
    SheriffOverrides? using,
  }) async {
    try {
      await runProperty(
        description: 'saved failures',
        declarer: 'property',
        settings: settings ?? Settings(seed: seed),
        overrides: using ?? overrides,
        body: body,
      );
      return null;
    } on PropertyFailure catch (failure) {
      return failure;
    }
  }

  List<String> saved() => [
        for (final file in dir.listSync().whereType<File>())
          ...file.readAsLinesSync().where((l) => l.isNotEmpty),
      ];

  void rare(TestCase t) {
    final n = t.draw(integers(min: 0, max: 100000), label: 'n');
    if (n % 9973 == 17) throw StateError('rare');
  }

  test('a failure is saved, and replayed first on the next run', () async {
    // Find a seed whose run hits the rare failure.
    PropertyFailure? first;
    var seed = 0;
    for (; seed < 200 && first == null; seed++) {
      first = await run(rare,
          seed: seed, settings: Settings(seed: seed, runs: 1000));
    }
    expect(first, isNotNull, reason: 'no seed below 200 found it');
    expect(saved(), hasLength(1));
    expect(saved().single, startsWith('sheriff1:'));

    final again = await run(rare, seed: 987654321);
    expect(again, isNotNull);
    expect(again!.message, contains('Falsified after 1 case'));
    expect(again.message, contains('n = 17'));
  });

  test('a saved failure that now passes is removed', () async {
    await run((t) {
      if (t.draw(integers(min: 0, max: 10), label: 'n') > 5) {
        throw StateError('big');
      }
    }, seed: 1);
    expect(saved(), hasLength(1));
    await run((t) => t.draw(integers(min: 0, max: 10), label: 'n'), seed: 1);
    expect(saved(), isEmpty);
  });

  test('a string that no longer decodes is removed', () async {
    // The key is a hash, so let a failure create the property's file, then
    // put a string that doesn't decode in front of the saved one.
    await run((t) {
      if (t.draw(booleans(), label: 'b')) throw StateError('true');
    }, seed: 1);
    final file = dir.listSync().whereType<File>().single;
    file.writeAsStringSync('sheriff1:@@@\n${file.readAsStringSync()}');
    await run((t) => t.draw(booleans(), label: 'b'), seed: 1);
    expect(file.existsSync(), isFalse);
  });

  test('is off when overrides turn it off, and with database: false', () async {
    void fails(TestCase t) {
      if (t.draw(booleans(), label: 'b')) throw StateError('true');
    }

    await run(fails, seed: 1, using: const SheriffOverrides());
    await run(
      fails,
      seed: 1,
      settings: const Settings(seed: 1, database: false),
    );
    expect(saved(), isEmpty);
  });

  test('SHERIFF_DB parsing', () {
    expect(parseOverrides(filesAvailable: true).database, isTrue);
    expect(parseOverrides(filesAvailable: true).databaseDir, isNull);
    expect(parseOverrides(database: 'off', filesAvailable: true).database,
        isFalse);
    expect(
        parseOverrides(database: '0', filesAvailable: true).database, isFalse);
    expect(
        parseOverrides(database: '/tmp/db', filesAvailable: true).databaseDir,
        '/tmp/db');
    expect(parseOverrides(database: 'on').database, isFalse,
        reason: 'no files on this platform');
  });
}
