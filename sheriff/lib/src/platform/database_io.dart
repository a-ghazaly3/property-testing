/// The failure database on the VM: one file per property, with one
/// reproduce string per line (spec §3.7). Reached through a conditional
/// import, so the rest of sheriff/lib never imports `dart:io`.
library;

import 'dart:io';

/// The most reproduce strings kept for one property. The oldest go first.
const _keep = 10;

File _file(String key, String? dir) => File(
      '${dir ?? '.dart_tool${Platform.pathSeparator}sheriff'
          '${Platform.pathSeparator}database'}${Platform.pathSeparator}$key',
    );

/// The reproduce strings saved under [key], oldest first. Empty when there
/// are none, or the file can't be read.
List<String> loadFailures(String key, String? dir) {
  try {
    final file = _file(key, dir);
    if (!file.existsSync()) return const [];
    return [
      for (final line in file.readAsLinesSync())
        if (line.trim().isNotEmpty) line.trim(),
    ];
  } on FileSystemException {
    return const [];
  }
}

/// Saves [reproduce] under [key], unless it's there already. Keeps the
/// newest [_keep]. Does nothing when the file can't be written.
void saveFailure(String key, String? dir, String reproduce) {
  final saved = loadFailures(key, dir);
  if (saved.contains(reproduce)) return;
  final kept = [...saved, reproduce];
  _write(key, dir, kept.sublist(kept.length > _keep ? kept.length - _keep : 0));
}

/// Removes [reproduce] from [key]. Does nothing when it isn't there or the
/// file can't be written.
void removeFailure(String key, String? dir, String reproduce) {
  final saved = loadFailures(key, dir);
  if (!saved.contains(reproduce)) return;
  _write(key, dir, [...saved]..remove(reproduce));
}

void _write(String key, String? dir, List<String> lines) {
  try {
    final file = _file(key, dir);
    if (lines.isEmpty) {
      if (file.existsSync()) file.deleteSync();
      return;
    }
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('${lines.join('\n')}\n');
  } on FileSystemException {
    // The database never fails a property.
  }
}
