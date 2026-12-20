import 'dart:io';

import 'package:path/path.dart' as p;

import '../errors.dart';
import '../git.dart';

/// The test files `deputy verify` runs: relative to [packageRoot], with `/`
/// separators, without duplicates, sorted.
///
/// Each of [arguments] is a Dart file or a directory in the package, and a
/// directory stands for every `_test.dart` file under it (skipping hidden
/// directories, `build/` and nested packages). Without arguments, verify
/// runs the `_test.dart` files under [tests], the `tests` directory from
/// `deputy.yaml`.
///
/// With [underTest] (an agent fixes compile errors, and may change only
/// `test/`), every file must be under `test/`.
List<String> resolveTestFiles(
  String packageRoot,
  List<String> arguments, {
  required String tests,
  required bool underTest,
}) {
  final root = p.normalize(p.absolute(packageRoot));
  final files = <String>{};
  if (arguments.isEmpty) {
    final directory = p.normalize(p.join(root, tests));
    if (Directory(directory).existsSync()) {
      files.addAll(_testFiles(root, directory));
    }
    if (files.isEmpty) {
      throw DeputyException(
        ErrorCode.verifyNoTests,
        'There are no test files (`*_test.dart`) under `$tests`, where '
        'deputy.yaml says generated tests go.',
        hint:
            'Let an agent write properties first: `deputy generate '
            'lib/<file>.dart`. Or name the test files: `deputy verify '
            'test/<file>_test.dart`.',
      );
    }
  }
  for (final argument in arguments) {
    final path = p.normalize(p.join(root, argument));
    final type = FileSystemEntity.typeSync(path);
    if (type == FileSystemEntityType.notFound) {
      throw DeputyException(
        ErrorCode.targetNotFound,
        '`$argument` does not exist in $root.',
        hint:
            'Pass test files or directories, relative to the package root, '
            'e.g. `deputy verify test/sheriff/`.',
      );
    }
    if (!p.isWithin(root, path) || _inNestedPackage(root, path)) {
      throw DeputyException(
        ErrorCode.targetOutsidePackage,
        '`$argument` is outside the package at $root.',
        hint:
            'Run deputy from the package that holds the tests, e.g. '
            '`cd ${p.dirname(path)} && deputy verify`.',
      );
    }
    if (type == FileSystemEntityType.directory) {
      final found = _testFiles(root, path);
      if (found.isEmpty) {
        throw DeputyException(
          ErrorCode.verifyNoTests,
          '`$argument` has no test files (`*_test.dart`).',
          hint:
              'Pass a directory with tests, e.g. `deputy verify test/`, or a '
              'test file.',
        );
      }
      files.addAll(found);
    } else if (p.extension(path) != '.dart') {
      throw DeputyException(
        ErrorCode.targetNotDart,
        '`$argument` is not a Dart file.',
        hint:
            'Pass test files or directories, e.g. '
            '`deputy verify test/sheriff/cart_test.dart`.',
      );
    } else {
      files.add(_relative(root, path));
    }
  }
  if (underTest) {
    final outside = [
      for (final f in files)
        if (!isWithin('test', f)) f,
    ];
    if (outside.isNotEmpty) {
      throw DeputyException(
        ErrorCode.usageInvalid,
        'With --agent, the test files must be under test/, the only place an '
        'agent may change: ${outside.join(', ')}.',
        hint:
            'Move them under test/, or run `deputy verify` without --agent '
            'and fix compile errors yourself.',
      );
    }
  }
  return files.toList()..sort();
}

/// The `_test.dart` files under [directory], relative to [root].
List<String> _testFiles(String root, String directory) {
  final found = <String>[];
  void walk(Directory dir) {
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final entry in entries) {
      final name = p.basename(entry.path);
      if (entry is Directory) {
        if (name.startsWith('.') ||
            (name == 'build' && p.equals(dir.path, root)) ||
            File(p.join(entry.path, 'pubspec.yaml')).existsSync()) {
          continue;
        }
        walk(entry);
      } else if (entry is File && name.endsWith('_test.dart')) {
        found.add(_relative(root, entry.path));
      }
    }
  }

  walk(Directory(directory));
  return found;
}

/// Whether [path] is in a package nested in the one at [root].
bool _inNestedPackage(String root, String path) {
  var dir = FileSystemEntity.isDirectorySync(path) ? path : p.dirname(path);
  while (p.isWithin(root, dir)) {
    if (File(p.join(dir, 'pubspec.yaml')).existsSync()) return true;
    dir = p.dirname(dir);
  }
  return false;
}

String _relative(String root, String path) =>
    p.relative(path, from: root).replaceAll(r'\', '/');
