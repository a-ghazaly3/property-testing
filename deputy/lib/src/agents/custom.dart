import 'dart:io';

import '../config.dart';
import '../errors.dart';
import '../host.dart';
import 'agent.dart';

/// The `custom` agent: runs `command` from `deputy.yaml`, with `{brief}` and
/// `{project}` replaced by the brief's path and the package root (spec §6.5).
///
/// deputy splits `command` into words once, the way a POSIX shell would
/// (quotes and backslashes work), and runs it without a shell. A path is
/// substituted into a word after the split, so it always stays one argument
/// and is never read as shell syntax, whatever characters it holds.
class CustomAdapter implements AgentAdapter {
  CustomAdapter._(this._processes, this.template, this.words);

  /// The adapter for `command` from `deputy.yaml`.
  ///
  /// Throws `agent.command_missing` when [command] is null, and
  /// `config.invalid_value` when it can't be split, or needs a shell.
  factory CustomAdapter.fromConfig(ProcessRunner processes, String? command) {
    if (command == null) {
      throw DeputyException(
        ErrorCode.agentCommandMissing,
        'The custom agent runs `command` from ${DeputyConfig.fileName}, and '
        'it sets none.',
        hint:
            'Set it in ${DeputyConfig.fileName}, e.g. `command: my-agent '
            '--prompt-file {brief}`. Or choose another agent: `--agent '
            'claude` or `--agent print`.',
      );
    }
    return CustomAdapter._(processes, command, splitCommand(command));
  }

  final ProcessRunner _processes;

  /// `command` as written in `deputy.yaml`.
  final String template;

  /// [template] split into words, placeholders not yet replaced.
  final List<String> words;

  static const placeholders = ['{brief}', '{project}'];

  @override
  String get name => 'custom';

  /// The command line for [briefPath] and [packageRoot].
  List<String> commandFor({
    required String briefPath,
    required String packageRoot,
  }) => [
    // One pass, so a path that holds `{project}` isn't substituted again.
    for (final word in words)
      word.replaceAllMapped(
        _placeholder,
        (m) => m[0] == '{brief}' ? briefPath : packageRoot,
      ),
  ];

  static final _placeholder = RegExp(r'\{brief\}|\{project\}');

  @override
  Future<AgentRun> run({
    required String briefPath,
    required String packageRoot,
    Stream<ProcessSignal>? signals,
  }) async {
    final command = commandFor(briefPath: briefPath, packageRoot: packageRoot);
    final ProcessOutput output;
    try {
      output = await _processes.run(
        command.first,
        command.sublist(1),
        workingDirectory: packageRoot,
        signals: signals,
      );
    } on ProcessException catch (e) {
      throw DeputyException(
        ErrorCode.agentNotFound,
        '`${command.first}`, the first word of `command` in '
        '${DeputyConfig.fileName}, could not be started: ${e.message}.',
        hint:
            'Put `${command.first}` on PATH, or write its full path in '
            '`command`. deputy runs it without a shell, from the package '
            'root.',
      );
    }
    final ok = output.exitCode == 0;
    return AgentRun(
      agent: name,
      status: ok ? AgentRunStatus.succeeded : AgentRunStatus.failed,
      command: command,
      exitCode: output.exitCode,
      summary: tail(output.stdout),
      error: ok
          ? null
          : tail(output.stderr) ??
                tail(output.stdout) ??
                'it exited with code ${output.exitCode}',
    );
  }
}

/// Splits [command] into words like a POSIX shell, without expanding
/// anything: whitespace separates words, `'…'` keeps everything literally,
/// `"…"` keeps everything but `\"`, `\\`, `\$` and `` \` ``, and a backslash
/// outside quotes keeps the next character.
///
/// Throws `config.invalid_value` for an unclosed quote, for characters that
/// only a shell understands (`|`, `&`, `;`, `<`, `>`, `(`, `)`, `$`, `` ` ``,
/// `*`, and `~` at the start of a word) outside quotes, and for a placeholder
/// in a word that is a script for another program, where a path could be
/// read as code: a word that holds spaces or shell characters (quoted), or
/// the word after `-c` or `-e` (`sh -c {brief}`, `python -c`, `node -e`).
List<String> splitCommand(String command) {
  final words = <String>[];
  final word = StringBuffer();
  var inWord = false;
  var hasSpace = false;
  void finish() {
    if (!inWord) return;
    final text = word.toString();
    final placeholder = CustomAdapter.placeholders
        .where(text.contains)
        .firstOrNull;
    final afterFlag = words.isNotEmpty && _scriptFlag.hasMatch(words.last);
    final script =
        hasSpace ||
        text.replaceAll(_placeholders, '').contains(_shellCharacters);
    if (placeholder != null && (script || afterFlag)) {
      throw _invalid(
        command,
        afterFlag && !script
            ? 'passes $placeholder as the code after `${words.last}`. The '
                  'program would run the path as code'
            : 'puts $placeholder inside the script `$text`. Another program '
                  'would read that text as code, and the path in it too',
        hint:
            'Make $placeholder an argument of its own, and refer to it from '
            'the script: `command: sh -c \'my-agent --prompt-file "\$1"\' '
            'sh $placeholder`.'
            '${afterFlag && !script ? ' If `${words.last}` isn\'t code here, '
                      'use the flag\'s long form.' : ''}',
      );
    }
    words.add(text);
    word.clear();
    inWord = false;
    hasSpace = false;
  }

  const special = '|&;<>()\$`*';
  var i = 0;
  while (i < command.length) {
    final c = command[i];
    if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
      finish();
      i++;
    } else if (c == "'") {
      inWord = true;
      final end = command.indexOf("'", i + 1);
      if (end < 0) throw _unclosed(command, "'");
      final text = command.substring(i + 1, end);
      hasSpace |= text.contains(RegExp(r'\s'));
      word.write(text);
      i = end + 1;
    } else if (c == '"') {
      inWord = true;
      i++;
      var closed = false;
      while (i < command.length) {
        final d = command[i];
        if (d == '"') {
          closed = true;
          i++;
          break;
        }
        if (d == r'\' &&
            i + 1 < command.length &&
            r'"\$`'.contains(command[i + 1])) {
          word.write(command[i + 1]);
          i += 2;
          continue;
        }
        if (d == r'$' || d == '`') {
          throw _needsShell(command, d);
        }
        hasSpace |= RegExp(r'\s').hasMatch(d);
        word.write(d);
        i++;
      }
      if (!closed) throw _unclosed(command, '"');
    } else if (c == r'\') {
      inWord = true;
      if (i + 1 < command.length) {
        // `cat\ {brief}` is one word with a space in it: a script.
        hasSpace |= RegExp(r'\s').hasMatch(command[i + 1]);
        word.write(command[i + 1]);
      }
      i += 2;
    } else if (special.contains(c) || (c == '~' && !inWord)) {
      throw _needsShell(command, c);
    } else {
      inWord = true;
      word.write(c);
      i++;
    }
  }
  finish();
  if (words.isEmpty) {
    throw _invalid(command, 'is empty', hint: _example);
  }
  return words;
}

/// A flag whose next word is code: `sh -c`, `bash -lc`, `python -c`,
/// `node -e`, `perl -e`, `cmd /c`.
final _scriptFlag = RegExp(r'^(-[A-Za-z]*[ce]|/[cC])$');

/// Characters that make a word with a placeholder a script: they mean
/// something to a shell or an interpreter, and a plain argument such as
/// `--prompt-file={brief}` has none of them.
final _shellCharacters = RegExp(r'[|&;<>()$`*?\[\]!#~"\x27]');

final _placeholders = RegExp(r'\{brief\}|\{project\}');

const _example =
    'Write the command that runs your agent, e.g. `command: my-agent '
    '--prompt-file {brief}`.';

DeputyException _invalid(
  String command,
  String problem, {
  required String hint,
}) => DeputyException(
  ErrorCode.configInvalidValue,
  '${DeputyConfig.fileName}: `command` is "$command": it $problem.',
  hint: hint,
);

DeputyException _unclosed(String command, String quote) => _invalid(
  command,
  'has a $quote that is never closed',
  hint: 'Close the quote. $_example',
);

DeputyException _needsShell(String command, String character) => _invalid(
  command,
  'uses ${_code(character)}, which only a shell understands. deputy runs `command` '
  'without a shell, so a path can never be read as shell syntax',
  hint:
      'Quote the ${_code(character)} if it is meant literally. To use a shell, run '
      'one yourself and pass the paths as arguments: `command: sh -c '
      '\'my-agent --prompt-file "\$1" | tee agent.log\' sh {brief}`.',
);

/// [character] as Markdown code, also when it's a backtick.
String _code(String character) => character == '`' ? '`` ` ``' : '`$character`';
