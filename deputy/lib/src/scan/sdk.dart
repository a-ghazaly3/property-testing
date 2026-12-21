import 'dart:io';

import 'package:path/path.dart' as p;

import '../errors.dart';

/// The Dart SDK that `package:analyzer` reads `dart:core` and the other
/// `dart:` libraries from, for `scan`.
///
/// The analyzer looks next to the running executable by default. That works
/// under `dart run`, where the executable is the SDK's `dart`, but not for a
/// deputy built with `dart compile exe` (spec §10.4), whose executable can
/// sit anywhere. So this looks, in order:
///
/// 1. next to the running executable ([resolvedExecutable]);
/// 2. in `DART_SDK`, when [environment] sets it. A `DART_SDK` that isn't an
///    SDK (CI often sets it to a version) is passed to [warn] and skipped;
/// 3. in the Flutter SDK that fvm pins for the package at [packageRoot]:
///    `.fvm/flutter_sdk/bin/cache/dart-sdk`;
/// 4. through `dart` on `PATH`, following links: `<sdk>/bin/dart`, a
///    Flutter SDK's `bin/dart`, whose Dart SDK is `bin/cache/dart-sdk`, or
///    Homebrew's, whose SDK is `libexec/`;
/// 5. through `flutter` on `PATH`, the same way.
///
/// Throws `tool.not_found` (exit 4) when none of them holds an SDK.
String findDartSdk({
  required Map<String, String> environment,
  String? packageRoot,
  String? resolvedExecutable,
  bool windows = false,
  void Function(String message)? warn,
}) {
  final executable = resolvedExecutable ?? Platform.resolvedExecutable;
  final dartSdk = environment['DART_SDK'] ?? '';
  if (dartSdk.isNotEmpty && !isDartSdk(dartSdk)) {
    warn?.call(
      'deputy: warning: DART_SDK is "$dartSdk", which isn\'t a Dart SDK '
      '(no lib/_internal/ in it), so scan ignores it.',
    );
  }
  final candidates = <String>[
    p.dirname(p.dirname(executable)),
    if (dartSdk.isNotEmpty) dartSdk,
    if (packageRoot != null)
      p.join(packageRoot, '.fvm', 'flutter_sdk', 'bin', 'cache', 'dart-sdk'),
    for (final bin in _onPath('dart', environment, windows: windows)) ...[
      p.dirname(bin),
      p.join(bin, 'cache', 'dart-sdk'),
      // Homebrew's `bin/dart` is a script that runs `libexec/bin/dart`.
      p.join(p.dirname(bin), 'libexec'),
    ],
    for (final bin in _onPath('flutter', environment, windows: windows))
      p.join(bin, 'cache', 'dart-sdk'),
  ];
  for (final candidate in candidates) {
    if (isDartSdk(candidate)) return p.normalize(p.absolute(candidate));
  }
  throw DeputyException(
    ErrorCode.toolNotFound,
    'deputy could not find the Dart SDK that `scan` reads the `dart:` '
    'libraries from.',
    hint:
        'Set DART_SDK to the Dart SDK directory, the one that holds '
        '`bin/dart` and `lib/_internal/`: `export DART_SDK=/path/to/dart-sdk`. '
        'With Flutter, it is `bin/cache/dart-sdk` under the Flutter root: '
        '`export DART_SDK=/path/to/flutter/bin/cache/dart-sdk`.',
  );
}

/// Whether [directory] is a Dart SDK the analyzer can read.
bool isDartSdk(String directory) => File(
  p.join(directory, 'lib', '_internal', 'allowed_experiments.json'),
).existsSync();

/// The directories holding [name] on `PATH`, with links resolved, in `PATH`
/// order.
Iterable<String> _onPath(
  String name,
  Map<String, String> environment, {
  required bool windows,
}) sync* {
  final path = environment['PATH'] ?? '';
  final names = windows ? ['$name.exe', '$name.bat'] : [name];
  for (final directory in path.split(windows ? ';' : ':')) {
    if (directory.isEmpty) continue;
    for (final file in names) {
      final candidate = File(p.join(directory, file));
      if (!candidate.existsSync()) continue;
      try {
        yield p.dirname(candidate.resolveSymbolicLinksSync());
      } on FileSystemException {
        continue;
      }
    }
  }
}
