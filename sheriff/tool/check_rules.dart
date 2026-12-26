// Checks two design rules on sheriff's library code (CLAUDE.md, spec §5):
//
// 1. No file under `lib/` imports or exports `dart:io`, except
//    `lib/src/platform/env_io.dart` and `lib/src/platform/database_io.dart`,
//    which sit behind conditional imports.
// 2. No file under `lib/` uses `Random` from `dart:math`. Every random
//    decision goes through the test case as a recorded choice (design §3.1).
//
// Usage, from `sheriff/`:
//
//     dart run tool/check_rules.dart [lib-dir]
//
// Prints nothing and exits 0 when both rules hold. Otherwise prints one line
// per violation, with the fix, to stderr and exits 1.
import 'dart:io';

/// The only files allowed to import `dart:io`, relative to the lib
/// directory. Each sits behind a conditional import.
const _ioAllowed = {
  'src/platform/env_io.dart',
  'src/platform/database_io.dart',
};

void main(List<String> args) {
  final libDir = Directory(args.isEmpty ? 'lib' : args.first);
  if (!libDir.existsSync()) {
    stderr.writeln('check_rules: ${libDir.path} does not exist. Run it from '
        'sheriff/: `dart run tool/check_rules.dart`.');
    exitCode = 2;
    return;
  }

  final violations = <String>[];
  final files = libDir
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  for (final file in files) {
    final relative = _relative(file.path, libDir.path);
    final source = _stripComments(file.readAsStringSync());
    for (final directive in _directives(source)) {
      if (directive.uris.contains('dart:io') &&
          !_ioAllowed.contains(relative)) {
        final line = _lineOf(source, directive.offset);
        violations.add(
            '${file.path}:$line: imports dart:io. sheriff/lib must run on the '
            'VM, JS and wasm. Move the code that needs dart:io into a '
            'platform file such as lib/src/platform/env_io.dart, and reach it '
            'through a conditional import:\n'
            "    import 'package:sheriff/src/platform/env.dart'\n"
            "        if (dart.library.io) 'package:sheriff/src/platform/env_io.dart';");
      }
      final randomAt = directive.uris.first == 'dart:math'
          ? _mathRandomUse(directive, source)
          : null;
      if (randomAt != null) {
        final line = _lineOf(source, randomAt);
        violations.add('${file.path}:$line: uses Random from dart:math. Draw '
            'from the test case instead, so the choice is recorded and '
            'replayable (design §3.1):\n'
            "    final n = tc.draw(integers(min: 0, max: 9), label: 'n');");
      }
    }
  }

  for (final v in violations) {
    stderr.writeln(v);
  }
  if (violations.isNotEmpty) exitCode = 1;
}

/// An `import` or `export` directive: its URIs (the first is the main one,
/// the rest come from `if (...)` configurations) and its combinators.
class _Directive {
  _Directive(this.offset, this.uris, this.text);

  final int offset;
  final List<String> uris;
  final String text;

  bool get isExport => text.startsWith('export');
}

final _directivePattern =
    RegExp(r'^[ \t]*(?:import|export)\b[^;]*;', multiLine: true);
final _uriPattern = RegExp(r'''(?:'([^']*)'|"([^"]*)")''');

List<_Directive> _directives(String source) => [
      for (final m in _directivePattern.allMatches(source))
        if (_uriPattern.allMatches(m[0]!).toList() case final uris
            when uris.isNotEmpty)
          _Directive(
            m.start,
            [for (final u in uris) u[1] ?? u[2]!],
            m[0]!.trim(),
          ),
    ];

/// Where a `dart:math` directive brings `Random` into use: the offset of the
/// first use, or of the directive itself when it shows or exports `Random`.
/// Null when it doesn't.
int? _mathRandomUse(_Directive directive, String source) {
  // Drop the URIs so `show` and `hide` lists are all that's left to read.
  final rest = directive.text.replaceAll(_uriPattern, "''");
  List<String> names(String keyword) => [
        for (final m in RegExp('\\b$keyword\\b([\\w\\s,]*)').allMatches(rest))
          ...m[1]!.split(RegExp(r'[\s,]+')).where((n) => n.isNotEmpty),
      ];
  final shown = names('show');
  final hidden = names('hide');

  if (hidden.contains('Random')) return null;
  if (shown.isNotEmpty) {
    return shown.contains('Random') ? directive.offset : null;
  }
  // `export 'dart:math';` hands Random to every user of the library.
  if (directive.isExport) return directive.offset;

  final prefix = RegExp(r'\bas\s+(\w+)').firstMatch(rest)?[1];
  final use = prefix == null
      ? RegExp(r'(?<![\w$.])Random(?![\w$])')
      : RegExp('(?<![\\w\$.])${RegExp.escape(prefix)}\\s*\\.\\s*Random'
          r'(?![\w$])');
  return use.firstMatch(source)?.start;
}

/// Replaces comments with spaces (keeping newlines, so offsets and line
/// numbers still match) and leaves string literals alone.
String _stripComments(String source) {
  final out = StringBuffer();
  var i = 0;
  while (i < source.length) {
    if (source.startsWith('//', i)) {
      while (i < source.length && source[i] != '\n') {
        out.write(' ');
        i++;
      }
    } else if (source.startsWith('/*', i)) {
      var depth = 0;
      do {
        if (source.startsWith('/*', i)) {
          depth++;
          out.write('  ');
          i += 2;
        } else if (source.startsWith('*/', i)) {
          depth--;
          out.write('  ');
          i += 2;
        } else {
          out.write(source[i] == '\n' ? '\n' : ' ');
          i++;
        }
      } while (depth > 0 && i < source.length);
    } else if (source[i] == "'" || source[i] == '"') {
      final raw = i > 0 && source[i - 1] == 'r';
      final quote =
          source.startsWith(source[i] * 3, i) ? source[i] * 3 : source[i];
      out.write(quote);
      i += quote.length;
      while (i < source.length && !source.startsWith(quote, i)) {
        if (!raw && source[i] == r'\' && i + 1 < source.length) {
          out.write(source.substring(i, i + 2));
          i += 2;
        } else {
          out.write(source[i]);
          i++;
        }
      }
      if (i < source.length) {
        out.write(quote);
        i += quote.length;
      }
    } else {
      out.write(source[i]);
      i++;
    }
  }
  return out.toString();
}

int _lineOf(String source, int offset) =>
    '\n'.allMatches(source.substring(0, offset)).length + 1;

String _relative(String path, String root) {
  final normalized = path.replaceAll(r'\', '/');
  var prefix = root.replaceAll(r'\', '/');
  if (!prefix.endsWith('/')) prefix = '$prefix/';
  return normalized.startsWith(prefix)
      ? normalized.substring(prefix.length)
      : normalized;
}
