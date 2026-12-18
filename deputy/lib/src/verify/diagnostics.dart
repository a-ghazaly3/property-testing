import 'paths.dart';

/// One error the analyzer reported in a test file.
class Diagnostic {
  Diagnostic({
    required this.severity,
    required this.code,
    required this.file,
    required this.line,
    required this.column,
    required this.message,
  });

  /// `error`, `warning` or `info`.
  final String severity;

  /// The analyzer's code in lower case, e.g. `invalid_assignment`.
  final String code;

  /// Relative to the package root, with `/` separators.
  final String file;

  final int line;
  final int column;
  final String message;

  bool get isError => severity == 'error';

  Map<String, Object?> toJson() => {
    'file': file,
    'line': line,
    'column': column,
    'code': code,
    'message': message,
  };

  @override
  String toString() => '$file:$line:$column: $message ($code)';
}

/// Reads `dart analyze --format=machine` output: one diagnostic per line,
/// `SEVERITY|TYPE|CODE|FILE|LINE|COLUMN|LENGTH|MESSAGE`, with `|` and `\` in
/// a field escaped by a backslash. Other lines are skipped.
List<Diagnostic> parseMachineDiagnostics(
  String output, {
  required String packageRoot,
}) => [
  for (final line in output.split('\n'))
    if (_machineLine(line.trimRight(), packageRoot) case final Diagnostic d) d,
];

Diagnostic? _machineLine(String line, String root) {
  final fields = <String>[];
  final field = StringBuffer();
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == r'\' && i + 1 < line.length) {
      field.write(line[++i]);
    } else if (c == '|') {
      fields.add(field.toString());
      field.clear();
    } else {
      field.write(c);
    }
  }
  fields.add(field.toString());
  if (fields.length < 8) return null;
  final severity = fields[0].toLowerCase();
  if (!const {'error', 'warning', 'info'}.contains(severity)) return null;
  final lineNumber = int.tryParse(fields[4]);
  final column = int.tryParse(fields[5]);
  if (lineNumber == null || column == null) return null;
  return Diagnostic(
    severity: severity,
    code: fields[2].toLowerCase(),
    file: _relative(fields[3], root),
    line: lineNumber,
    column: column,
    message: fields.sublist(7).join('|'),
  );
}

/// Reads `flutter analyze` output, which has no machine format: lines like
/// `  error • <message> • test/x_test.dart:6:19 • invalid_assignment`.
/// Other lines are skipped.
List<Diagnostic> parseFlutterDiagnostics(
  String output, {
  required String packageRoot,
}) {
  final diagnostics = <Diagnostic>[];
  final location = RegExp(r'^(.*):(\d+):(\d+)$');
  for (final line in output.split('\n')) {
    final parts = line.trim().split(' • ');
    if (parts.length < 4) continue;
    final severity = parts.first.toLowerCase();
    if (!const {'error', 'warning', 'info'}.contains(severity)) continue;
    final where = location.firstMatch(parts[parts.length - 2]);
    if (where == null) continue;
    diagnostics.add(
      Diagnostic(
        severity: severity,
        code: parts.last,
        file: _relative(where[1]!, packageRoot),
        line: int.parse(where[2]!),
        column: int.parse(where[3]!),
        message: parts.sublist(1, parts.length - 2).join(' • '),
      ),
    );
  }
  return diagnostics;
}

String _relative(String path, String root) =>
    packageRelative(path, root) ?? path;
