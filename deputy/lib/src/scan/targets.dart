import 'dart:io';

import 'package:path/path.dart' as p;

import '../errors.dart';

/// Generated files a directory scan skips. Naming one explicitly scans it.
const generatedSuffixes = ['.g.dart', '.freezed.dart', '.mocks.dart'];

/// Turns the arguments of `deputy scan` (or [command]) into the Dart files
/// they name: absolute, normalized, without duplicates, sorted.
///
/// Paths are relative to [packageRoot], the directory deputy runs in. Each
/// must exist and be inside that package, not in a package nested in it. A
/// file must end in `.dart`, and a directory must hold at least one Dart
/// file. Directories are walked recursively, skipping hidden directories,
/// `build/`, nested packages and generated files.
List<String> resolveTargets(
  String packageRoot,
  List<String> arguments, {
  String command = 'scan',
}) {
  final root = p.normalize(p.absolute(packageRoot));
  final files = <String>{};
  for (final argument in arguments) {
    final path = p.normalize(p.join(root, argument));
    final type = FileSystemEntity.typeSync(path);
    if (type == FileSystemEntityType.notFound) {
      throw DeputyException(
        ErrorCode.targetNotFound,
        '`$argument` does not exist in $root.',
        hint: command == 'brief'
            ? 'Pass a Dart file, relative to the package root, e.g. '
                  '`deputy brief lib/cart.dart`.'
            : 'Pass Dart files or directories, relative to the package root, '
                  'e.g. `deputy $command lib/`.',
      );
    }
    _checkInPackage(root, path, argument, command);
    if (type == FileSystemEntityType.directory) {
      final found = _dartFiles(root, path);
      if (found.isEmpty) {
        throw DeputyException(
          ErrorCode.targetNoDartFiles,
          '`$argument` has no Dart files to scan. Directory scans skip '
          'hidden directories, build/, nested packages and generated files '
          '(${generatedSuffixes.join(', ')}).',
          hint: 'Pass a directory with Dart code, e.g. `deputy $command lib/`.',
        );
      }
      files.addAll(found);
    } else if (p.extension(path) != '.dart') {
      throw DeputyException(
        ErrorCode.targetNotDart,
        '`$argument` is not a Dart file.',
        hint: command == 'brief'
            ? 'Pass a .dart file, e.g. `deputy brief lib/cart.dart`.'
            : 'Pass .dart files or directories, e.g. `deputy $command lib/` '
                  'or `deputy $command lib/cart.dart`.',
      );
    } else {
      files.add(path);
    }
  }
  return files.toList()..sort();
}

/// Throws `target.outside_package` unless [path] belongs to the package at
/// [root]: inside it, and not inside a package nested in it.
void _checkInPackage(
  String root,
  String path,
  String argument,
  String command,
) {
  final owner = _packageOf(path);
  if (owner == root) return;
  final String where;
  final String hint;
  if (owner == null) {
    where = 'outside the package at $root';
    hint = 'Run deputy from the root of the package that holds it.';
  } else {
    final rel = p.relative(path, from: owner);
    final cd = p.relative(owner, from: root);
    where = p.isWithin(root, owner)
        ? 'in the package at $cd, nested in this one'
        : 'outside the package at $root, in the package at $owner';
    hint =
        'Run deputy from that package: '
        '`cd ${_quote(cd)} && deputy $command '
        '${_quote(rel == '.' ? 'lib/' : rel)}`.';
  }
  throw DeputyException(
    ErrorCode.targetOutsidePackage,
    '`$argument` is $where. deputy ${command == 'scan' ? 'scans' : 'works '
              'on'} the package it runs in.',
    hint: hint,
  );
}

/// The root of the package [path] belongs to: the nearest directory at or
/// above it with a `pubspec.yaml`.
String? _packageOf(String path) {
  var dir = FileSystemEntity.isDirectorySync(path) ? path : p.dirname(path);
  while (true) {
    if (File(p.join(dir, 'pubspec.yaml')).existsSync()) return dir;
    final parent = p.dirname(dir);
    if (parent == dir) return null;
    dir = parent;
  }
}

List<String> _dartFiles(String root, String directory) {
  final found = <String>[];
  void walk(Directory dir) {
    final entries = dir.listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final entry in entries) {
      final name = p.basename(entry.path);
      if (entry is Directory) {
        if (name.startsWith('.') || name == 'build') continue;
        if (File(p.join(entry.path, 'pubspec.yaml')).existsSync()) continue;
        walk(entry);
      } else if (entry is File &&
          name.endsWith('.dart') &&
          !generatedSuffixes.any(name.endsWith)) {
        found.add(p.normalize(entry.path));
      }
    }
  }

  walk(Directory(directory));
  return found;
}

String _quote(String arg) => RegExp(r'^[A-Za-z0-9_./:=@+-]+$').hasMatch(arg)
    ? arg
    : "'${arg.replaceAll("'", r"'\''")}'";
