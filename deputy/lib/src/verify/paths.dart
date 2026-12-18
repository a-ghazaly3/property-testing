import 'dart:io';

import 'package:path/path.dart' as p;

/// [path] relative to the package at [root], with `/` separators.
///
/// A relative [path] is taken as relative to [root] already. An absolute one
/// may name the package through a link (macOS puts temporary directories
/// under `/private`), so it's also compared with [root]'s real path. Returns
/// null when [path] is outside the package.
String? packageRelative(String path, String root) {
  if (!p.isAbsolute(path)) return p.normalize(path).replaceAll(r'\', '/');
  for (final r in _roots(root)) {
    if (p.isWithin(r, path)) {
      return p.relative(path, from: r).replaceAll(r'\', '/');
    }
  }
  return null;
}

final _realRoots = <String, List<String>>{};

List<String> _roots(String root) => _realRoots.putIfAbsent(root, () {
  final roots = [p.normalize(root)];
  try {
    final real = Directory(root).resolveSymbolicLinksSync();
    if (real != roots.first) roots.add(real);
  } on FileSystemException {
    // The package isn't on disk (a recorded stream in a test).
  }
  return roots;
});
