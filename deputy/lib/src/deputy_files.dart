import 'dart:io';

import 'package:path/path.dart' as p;

import 'errors.dart';

/// Writes [content] to [path], one of deputy's own files under
/// `.dart_tool/deputy/` (a brief, the report, the triage file), relative to
/// the package [root].
///
/// `.dart_tool/` is outside the guard, so an earlier agent run may have
/// planted a link there. deputy never writes through one: a link at [path]
/// itself is deleted first, and a link anywhere along the directories to it
/// is `guard.link_planted` (exit 3), since following it could write
/// into `lib/` or outside the package.
void writeDeputyFile(String root, String path, String content) {
  final parts = p.posix.split(path);
  var dir = root;
  var relative = '';
  for (final part in parts.take(parts.length - 1)) {
    dir = p.join(dir, part);
    relative = relative.isEmpty ? part : '$relative/$part';
    switch (FileSystemEntity.typeSync(dir, followLinks: false)) {
      case FileSystemEntityType.directory:
        continue;
      case FileSystemEntityType.notFound:
        Directory(dir).createSync();
      case FileSystemEntityType.link:
        throw DeputyException(
          ErrorCode.guardLinkPlanted,
          '$relative is a link (to ${Link(dir).targetSync()}), so deputy '
          'won\'t write $path through it: it could lead into lib/ or out of '
          'the package. An earlier agent run may have planted it.',
          hint:
              'Remove the link (this doesn\'t touch what it points to): '
              '`rm -- $relative`. Then run deputy again.',
        );
      default:
        throw DeputyException(
          ErrorCode.guardLinkPlanted,
          '$relative is not a directory, so deputy can\'t write $path.',
          hint: 'Move $relative aside, then run deputy again.',
        );
    }
  }
  final file = p.join(root, path);
  if (FileSystemEntity.typeSync(file, followLinks: false) ==
      FileSystemEntityType.link) {
    Link(file).deleteSync();
  }
  File(file).writeAsStringSync(content);
}
