import 'dart:convert';

import 'errors.dart';
import 'host.dart';

/// The result of a command that ran to the end.
///
/// With `--json`, deputy prints [toJson] as one document after
/// `"schema": "deputy.<command>/1"`. Without it, deputy prints [toLines].
abstract interface class CommandResult {
  /// The command's name, used in the schema id `deputy.<command>/1`.
  String get command;

  /// The process exit code (spec §6.1).
  int get exitCode;

  /// The document's fields, after `schema`. The JSON Schema for them lives in
  /// `doc/schema/<command>-1.schema.json`.
  Map<String, Object?> toJson();

  /// The summary for a person.
  List<String> toLines(Style style);
}

/// The schema id of a document, e.g. `deputy.init/1`.
String schemaId(String document) => 'deputy.$document/1';

/// ANSI styling that does nothing unless colour is allowed (spec §10.2).
class Style {
  const Style({required this.enabled});

  final bool enabled;

  String bold(String text) => _wrap('1', text);
  String red(String text) => _wrap('31', text);
  String green(String text) => _wrap('32', text);
  String yellow(String text) => _wrap('33', text);
  String dim(String text) => _wrap('2', text);

  String _wrap(String code, String text) =>
      enabled ? '\x1B[${code}m$text\x1B[0m' : text;
}

/// Writes everything deputy prints, in one of two modes.
///
/// - **JSON** (`--json`): stdout gets exactly one JSON document, a result, an
///   error or help, and logs go to stderr. Nothing is coloured, and nothing
///   prompts.
/// - **Human**: stdout gets the summary, and stderr gets logs and errors.
///   Colour and prompts need stdout to be a terminal and `NO_COLOR` unset.
class Output {
  Output(this.host, {required this.json});

  final Host host;

  /// Whether `--json` was given.
  final bool json;

  var _documentWritten = false;

  /// Whether stdout has received its one JSON document yet.
  bool get documentWritten => _documentWritten;

  /// Whether output may be coloured or animated.
  bool get canStyle =>
      !json && host.stdoutIsTerminal && host.supportsAnsi && !host.noColor;

  /// Whether deputy may ask a person a question.
  bool get canPrompt =>
      !json && host.stdoutIsTerminal && host.stdinIsTerminal && !host.noColor;

  Style get style => Style(enabled: canStyle);

  /// Writes a log line to stderr, in both modes.
  void log(String line) => host.stderr.writeln(line);

  /// Throws `needs.terminal` unless deputy may prompt. Call it before the
  /// first side effect of a step that would ask a person something.
  void requireTerminal({required String step, required String hint}) {
    if (canPrompt) return;
    final why = json
        ? '--json was given'
        : host.noColor
        ? 'NO_COLOR is set'
        : 'stdin or stdout is not a terminal';
    throw DeputyException(
      ErrorCode.needsTerminal,
      '$step needs a person at an interactive terminal, and $why.',
      hint: hint,
    );
  }

  /// Prints a command's result.
  void result(CommandResult result) {
    if (json) {
      _document({'schema': schemaId(result.command), ...result.toJson()});
    } else {
      result.toLines(style).forEach(host.stdout.writeln);
    }
  }

  /// Prints an error: `{"error": {...}}` on stdout with `--json`, or
  /// `error[<code>]: …` and `hint: …` on stderr without.
  void error(DeputyException error, {String? command}) {
    if (json) {
      _document({
        'schema': schemaId('error'),
        'command': command,
        'error': {
          'code': error.code.code,
          'message': error.message,
          'hint': error.hint,
        },
      });
    } else {
      final s = style;
      host.stderr
        ..writeln(
          '${s.red(s.bold('error[${error.code.code}]'))}: '
          '${error.message}',
        )
        ..writeln('${s.bold('hint')}: ${error.hint}');
    }
  }

  /// Prints help text, as a `deputy.help/1` document with `--json`.
  void help(String usage, {String? command}) {
    if (json) {
      _document({
        'schema': schemaId('help'),
        'command': command,
        'usage': usage,
      });
    } else {
      host.stdout.writeln(usage);
    }
  }

  void _document(Map<String, Object?> document) {
    if (_documentWritten) {
      throw StateError('deputy wrote a second JSON document to stdout.');
    }
    _documentWritten = true;
    host.stdout.writeln(jsonEncode(document));
  }
}

/// [arg] as one word of a POSIX shell command: as it is when that's safe,
/// otherwise in single quotes.
String shellQuote(String arg) => RegExp(r'^[A-Za-z0-9_./:=@+-]+$').hasMatch(arg)
    ? arg
    : "'${arg.replaceAll("'", r"'\''")}'";
