@TestOn('vm && !windows')
library;

import 'dart:io';

import 'package:deputy/src/errors.dart';
import 'package:deputy/src/scan/sdk.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;

  setUp(() {
    // Resolved, since the SDK found through PATH is (macOS's /var is a
    // link to /private/var).
    final temp = Directory.systemTemp.createTempSync('deputy_sdk_');
    addTearDown(() => temp.deleteSync(recursive: true));
    root = Directory(temp.resolveSymbolicLinksSync());
  });

  /// Makes a directory the analyzer would accept as an SDK, at [path] under
  /// the temporary root, with an executable `bin/<tool>` when [tool] is set.
  String sdk(String path, {String? tool}) {
    final dir = p.join(root.path, path);
    File(p.join(dir, 'lib', '_internal', 'allowed_experiments.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    if (tool != null) {
      File(p.join(dir, 'bin', tool)).createSync(recursive: true);
    }
    return dir;
  }

  /// A compiled deputy, outside any SDK.
  String exe() {
    final file = File(p.join(root.path, 'tools', 'bin', 'deputy'))
      ..createSync(recursive: true);
    return file.path;
  }

  test('the SDK of the running executable comes first', () {
    final dart = sdk('dart-sdk', tool: 'dart');
    expect(
      findDartSdk(
        environment: const {},
        resolvedExecutable: p.join(dart, 'bin', 'dart'),
      ),
      p.normalize(dart),
    );
  });

  test('a compiled deputy uses DART_SDK', () {
    final dart = sdk('custom-sdk');
    expect(
      findDartSdk(environment: {'DART_SDK': dart}, resolvedExecutable: exe()),
      p.normalize(dart),
    );
  });

  test('a compiled deputy follows dart on PATH, through a link', () {
    final dart = sdk('dart-sdk', tool: 'dart');
    final links = Directory(p.join(root.path, 'links'))..createSync();
    Link(p.join(links.path, 'dart')).createSync(p.join(dart, 'bin', 'dart'));
    expect(
      findDartSdk(
        environment: {'PATH': '/nonexistent:${links.path}'},
        resolvedExecutable: exe(),
      ),
      p.normalize(dart),
    );
  });

  test("a compiled deputy finds a Flutter SDK's Dart SDK", () {
    final flutter = p.join(root.path, 'flutter');
    File(p.join(flutter, 'bin', 'dart')).createSync(recursive: true);
    final dart = sdk(p.join('flutter', 'bin', 'cache', 'dart-sdk'));
    expect(
      findDartSdk(
        environment: {'PATH': p.join(flutter, 'bin')},
        resolvedExecutable: exe(),
      ),
      p.normalize(dart),
    );
  });

  test("a DART_SDK that isn't an SDK is skipped, with a warning", () {
    final dart = sdk('dart-sdk', tool: 'dart');
    final warnings = <String>[];
    expect(
      findDartSdk(
        environment: {'DART_SDK': '3.11.0', 'PATH': p.join(dart, 'bin')},
        resolvedExecutable: exe(),
        warn: warnings.add,
      ),
      p.normalize(dart),
    );
    expect(warnings.single, contains('DART_SDK is "3.11.0"'));
  });

  test('a DART_SDK that is an SDK gives no warning', () {
    final dart = sdk('custom-sdk');
    final warnings = <String>[];
    findDartSdk(
      environment: {'DART_SDK': dart},
      resolvedExecutable: exe(),
      warn: warnings.add,
    );
    expect(warnings, isEmpty);
  });

  test("the package's fvm Flutter SDK comes before PATH", () {
    final package = p.join(root.path, 'app');
    final fvm = sdk(
      p.join('app', '.fvm', 'flutter_sdk', 'bin', 'cache', 'dart-sdk'),
    );
    final other = sdk('dart-sdk', tool: 'dart');
    expect(
      findDartSdk(
        environment: {'PATH': p.join(other, 'bin')},
        packageRoot: package,
        resolvedExecutable: exe(),
      ),
      p.normalize(fvm),
    );
  });

  test('no SDK anywhere is tool.not_found', () {
    expect(
      () => findDartSdk(
        environment: {'PATH': p.join(root.path, 'empty')},
        resolvedExecutable: exe(),
      ),
      throwsA(
        isA<DeputyException>()
            .having((e) => e.code, 'code', ErrorCode.toolNotFound)
            .having(
              (e) => e.hint,
              'hint',
              allOf(
                contains('export DART_SDK=/path/to/dart-sdk'),
                contains('bin/cache/dart-sdk'),
                contains('lib/_internal/'),
              ),
            ),
      ),
    );
  });
}
