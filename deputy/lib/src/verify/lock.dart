import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../errors.dart';
import '../git.dart' show lockFile;
import 'test_events.dart';

/// The functions that declare a sheriff property. A failed one is locked by
/// the source of its call, plus the top-level declarations in the same file
/// that the call uses, such as a stateful property's `Behaviour` class.
const propertyFunctions = {
  'property',
  'forAll1',
  'forAll2',
  'forAll3',
  'forAll4',
  'law1',
  'law2',
  'law3',
  'law4',
  'stateful',
};

/// What the lock holds about one failed property (spec §10.2).
class LockEntry {
  LockEntry({
    required this.id,
    required this.file,
    required this.name,
    required this.fingerprint,
    required this.source,
    this.wholeFile = false,
    this.property,
    this.kind,
    this.seed,
    this.reproduce,
    this.casesBeforeFailure,
  });

  /// The id `deputy approve` takes: 8 hex digits from the file and [name].
  final String id;

  /// The test file, relative to the package root with `/` separators.
  final String file;

  /// The test's full name: its groups' names and its description.
  final String name;

  /// The SHA-256 of the property's tokens ([PropertySource.fingerprint]).
  final String fingerprint;

  /// The property's source as it was locked, so `approve` can show the diff.
  final String source;

  /// Whether [fingerprint] covers the whole test file: deputy couldn't find
  /// the property's call in it (a helper function declares it).
  final bool wholeFile;

  /// The property's own description, from its record.
  final String? property;

  /// `property`, `forAll`, `law` or `stateful`.
  final String? kind;

  /// The seed of the run that failed, as 8 hex digits.
  final String? seed;

  /// The reproduce string of the failure.
  final String? reproduce;

  /// The `N` in `Falsified after N cases`: the replay runs at least this
  /// many cases, so it reaches the failing one whatever `SHERIFF_RUNS` the
  /// environment sets.
  final int? casesBeforeFailure;

  /// The `SHERIFF_RUNS` the replay uses: enough to reach the failing case,
  /// and never fewer than sheriff's default.
  int get replayRuns {
    final n = casesBeforeFailure ?? 0;
    return n > 100 ? n : 100;
  }

  /// The id of the property [name] in [file].
  static String idFor(String file, String name) =>
      sha256.convert(utf8.encode('$file\n$name')).toString().substring(0, 8);

  LockEntry withSource(PropertySource current) => LockEntry(
    id: id,
    file: file,
    name: name,
    fingerprint: current.fingerprint,
    source: current.source,
    wholeFile: current.wholeFile,
    property: property,
    kind: kind,
    seed: seed,
    reproduce: reproduce,
    casesBeforeFailure: casesBeforeFailure,
  );

  Map<String, Object?> toJson() => {
    'file': file,
    'name': name,
    'property': property,
    'kind': kind,
    'fingerprint': fingerprint,
    'scope': wholeFile ? 'file' : 'property',
    'seed': seed,
    'reproduce': reproduce,
    'casesBeforeFailure': casesBeforeFailure,
    'source': source,
  };

  static LockEntry fromJson(String id, Map<String, Object?> json) {
    String? string(String key) =>
        json[key] is String ? json[key]! as String : null;
    final file = string('file');
    final name = string('name');
    final fingerprint = string('fingerprint');
    if (file == null || name == null || fingerprint == null) {
      throw const FormatException('an entry needs file, name and fingerprint');
    }
    return LockEntry(
      id: id,
      file: file,
      name: name,
      fingerprint: fingerprint,
      source: string('source') ?? '',
      wholeFile: json['scope'] == 'file',
      property: string('property'),
      kind: string('kind'),
      seed: string('seed'),
      reproduce: string('reproduce'),
      casesBeforeFailure: json['casesBeforeFailure'] is int
          ? json['casesBeforeFailure']! as int
          : null,
    );
  }
}

/// `deputy.lock` at the package root: the properties that failed and may not
/// change until a person approves the change (spec §10.2, D28).
class PropertyLock {
  PropertyLock([Map<String, LockEntry>? entries]) : entries = entries ?? {};

  /// The schema id at the top of the file.
  static const schema = 'deputy.lock/1';

  final Map<String, LockEntry> entries;

  /// The test files that hold a locked property.
  Set<String> get files => {for (final e in entries.values) e.file};

  /// Reads `deputy.lock` in [root]. No file is an empty lock.
  ///
  /// Throws `lock.invalid` (exit 3) when the file isn't a lock deputy
  /// wrote.
  static PropertyLock read(String root) {
    final file = File(p.join(root, lockFile));
    if (!file.existsSync()) return PropertyLock();
    try {
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map<String, Object?> || json['schema'] != schema) {
        throw FormatException('it doesn\'t start with "schema": "$schema"');
      }
      final properties = json['properties'];
      if (properties is! Map<String, Object?>) {
        throw const FormatException('it has no "properties" object');
      }
      return PropertyLock({
        for (final MapEntry(:key, :value) in properties.entries)
          key: value is Map<String, Object?>
              ? LockEntry.fromJson(key, value)
              : throw FormatException('entry $key is not an object'),
      });
    } on FormatException catch (e) {
      throw DeputyException(
        ErrorCode.lockInvalid,
        '$lockFile is not a property lock deputy can read: ${e.message}. '
        'Someone, or an agent, edited it by hand.',
        hint:
            'Bring back the committed lock with `git checkout -- $lockFile`, '
            'then run deputy again. Review the change with `git diff '
            '$lockFile` first.',
      );
    }
  }

  /// Writes the lock to [root], or deletes the file when the lock is empty.
  void write(String root) {
    final file = File(p.join(root, lockFile));
    if (entries.isEmpty) {
      if (file.existsSync()) file.deleteSync();
      return;
    }
    final ids = entries.keys.toList()..sort();
    final json = {
      'schema': schema,
      'note':
          'Written by deputy. Each entry is a property that failed. Fix the '
          'code under test, not the property: verify removes an entry once '
          'its property passes unchanged. A changed property needs a person '
          'to run `deputy approve <id>`.',
      'properties': {for (final id in ids) id: entries[id]!.toJson()},
    };
    file.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(json)}\n',
    );
  }
}

/// A property's source in its test file, and its fingerprint.
class PropertySource {
  PropertySource._(this.source, this.fingerprint, {required this.wholeFile});

  /// The source text: the declarations the property uses, then its call.
  final String source;

  /// The SHA-256 of the tokens, joined by spaces, so formatting and
  /// comments don't change it.
  final String fingerprint;

  /// Whether this is the whole file, because deputy couldn't find the call.
  final bool wholeFile;
}

/// Finds the property [name] in the Dart [content] of a test file.
///
/// It looks for a call to one of [propertyFunctions] whose description,
/// with the descriptions of the `group` calls around it, is [name]. When
/// [line] is given (the `root_line` of the test's events), a call on that
/// line whose name isn't a plain string, so it can't be compared, matches
/// too.
/// Returns null when neither finds it.
PropertySource? findProperty(
  String content, {
  required String name,
  int? line,
}) {
  final unit = parseString(content: content, throwIfDiagnostics: false).unit;
  final finder = _PropertyFinder(name, line == null ? null : (unit, line));
  unit.accept(finder);
  final call = finder.byName ?? finder.byLine;
  if (call == null) return null;
  return _sourceOf(unit, content, call);
}

/// The whole file [content] as a [PropertySource]: the fallback when the
/// property's call can't be found when it is locked.
PropertySource wholeFileSource(String content) {
  final unit = parseString(content: content, throwIfDiagnostics: false).unit;
  return PropertySource._(
    content,
    _hash([_tokens(unit.beginToken, unit.endToken)]),
    wholeFile: true,
  );
}

/// [entry]'s property as the test file holds it now, or null when it's
/// gone: the file was deleted, or the property was removed or renamed.
///
/// [test] is the property's test from this run, when it ran: its line
/// finds a property whose description isn't a plain string.
PropertySource? currentSource(
  String root,
  LockEntry entry, {
  TestOutcome? test,
}) {
  final file = File(p.join(root, entry.file));
  if (!file.existsSync()) return null;
  final content = file.readAsStringSync();
  if (entry.wholeFile) return wholeFileSource(content);
  return findProperty(content, name: entry.name, line: test?.line);
}

/// The source to lock for [test], a property that failed: its call, or the
/// whole file when the call can't be found. Null when the file is gone.
PropertySource? sourceToLock(String root, TestOutcome test) {
  final file = File(p.join(root, test.file!));
  if (!file.existsSync()) return null;
  final content = file.readAsStringSync();
  return findProperty(content, name: test.name, line: test.line) ??
      wholeFileSource(content);
}

PropertySource _sourceOf(CompilationUnit unit, String content, AstNode call) {
  // What a name in the call can refer to: the file's top-level
  // declarations, then the locals declared before the call in the blocks
  // around it (`main`, a `group` body), the inner ones winning.
  final scope = <String, AstNode>{};
  for (final d in unit.declarations) {
    for (final name in _names(d)) {
      scope[name] = d;
    }
  }
  final blocks = [
    for (AstNode? n = call.parent; n != null; n = n.parent)
      if (n is Block) n,
  ];
  for (final block in blocks.reversed) {
    for (final statement in block.statements) {
      if (statement.containsOffset(call.offset)) break;
      switch (statement) {
        case VariableDeclarationStatement(:final variables):
          for (final v in variables.variables) {
            scope[v.name.lexeme] = statement;
          }
        case FunctionDeclarationStatement(:final functionDeclaration):
          scope[functionDeclaration.name.lexeme] = statement;
        default:
      }
    }
  }
  // Those the call uses, and those they use in turn.
  final used = <AstNode>{};
  final queue = <AstNode>[call];
  while (queue.isNotEmpty) {
    final node = queue.removeLast();
    for (final name in _References.of(node)) {
      final d = scope[name];
      if (d != null && !d.containsOffset(call.offset) && used.add(d)) {
        queue.add(d);
      }
    }
  }
  final nodes = [
    ...used.toList()..sort((a, b) => a.offset.compareTo(b.offset)),
    call,
  ];
  // The file's directives decide what every name means (an import swapped
  // for a fake), and library annotations such as `@Skip` decide whether
  // the property runs at all.
  final directives = [
    for (final d in unit.directives) ...[
      for (final a in d.metadata) _tokens(a.beginToken, a.endToken),
      _tokens(d.firstTokenAfterCommentAndMetadata, d.endToken),
    ],
  ];
  return PropertySource._(
    [
      if (unit.directives.isNotEmpty)
        content.substring(
          unit.directives.first.offset,
          unit.directives.last.end,
        ),
      for (final n in nodes) content.substring(n.offset, n.end),
    ].join('\n\n'),
    _hash([
      ...directives,
      for (final n in nodes) _tokens(n.beginToken, n.endToken),
    ]),
    wholeFile: false,
  );
}

/// The names [node] refers to: identifiers and type names, but not
/// argument labels (`settings:`), names after a `.` (`x.length`, a cascade),
/// nor the names [node] declares itself (a closure's `(xs)`, a local), so a
/// top-level declaration with the same name isn't counted as used.
class _References extends RecursiveAstVisitor<void> {
  final _used = <String>{};
  final _declared = <String>{};

  static Set<String> of(AstNode node) {
    final visitor = _References();
    node.accept(visitor);
    return visitor._used.difference(visitor._declared);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final parent = node.parent;
    final member = switch (parent) {
      Label() => true,
      PropertyAccess(:final propertyName) => propertyName == node,
      PrefixedIdentifier(:final identifier) => identifier == node,
      MethodInvocation(:final methodName, :final target, :final isCascaded) =>
        methodName == node && (target != null || isCascaded),
      _ => false,
    };
    if (!member) _used.add(node.name);
  }

  @override
  void visitNamedType(NamedType node) {
    _used.add(node.name.lexeme);
    super.visitNamedType(node);
  }

  @override
  void visitFormalParameterList(FormalParameterList node) {
    for (final parameter in node.parameters) {
      if (parameter.name case final name?) _declared.add(name.lexeme);
    }
    super.visitFormalParameterList(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    _declared.add(node.name.lexeme);
    super.visitVariableDeclaration(node);
  }

  @override
  void visitFunctionDeclarationStatement(FunctionDeclarationStatement node) {
    _declared.add(node.functionDeclaration.name.lexeme);
    super.visitFunctionDeclarationStatement(node);
  }
}

extension on AstNode {
  bool containsOffset(int o) => offset <= o && o < end;
}

Iterable<String> _names(CompilationUnitMember d) => switch (d) {
  ClassDeclaration() => [d.namePart.typeName.lexeme],
  MixinDeclaration() => [d.name.lexeme],
  EnumDeclaration() => [d.namePart.typeName.lexeme],
  ExtensionTypeDeclaration() => [d.namePart.typeName.lexeme],
  ExtensionDeclaration(:final name?) => [name.lexeme],
  FunctionDeclaration() => [d.name.lexeme],
  TypeAlias() => [d.name.lexeme],
  TopLevelVariableDeclaration() => [
    for (final v in d.variables.variables) v.name.lexeme,
  ],
  _ => const [],
};

String _tokens(Token begin, Token end) {
  final lexemes = <String>[];
  for (Token? t = begin; t != null && !t.isEof; t = t.next) {
    lexemes.add(t.lexeme);
    if (t == end) break;
  }
  return lexemes.join(' ');
}

String _hash(List<String> parts) =>
    sha256.convert(utf8.encode(parts.join('\n'))).toString();

class _PropertyFinder extends RecursiveAstVisitor<void> {
  _PropertyFinder(this.name, this.line);

  final String name;
  final (CompilationUnit, int)? line;
  final _groups = <String?>[];

  MethodInvocation? byName;
  MethodInvocation? byLine;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final method = node.methodName.name;
    final description = _description(node);
    if (node.target == null && propertyFunctions.contains(method)) {
      final plain = description != null && !_groups.contains(null);
      if (plain) {
        final full = [
          ..._groups.cast<String>(),
          description,
        ].where((s) => s.isNotEmpty).join(' ');
        if (full == name) byName ??= node;
      }
      // By line only when the name can't be read from the source: a call
      // with a plain name that differs is another property.
      if (line case (final unit, final wanted) when !plain) {
        final at = unit.lineInfo.getLocation(node.methodName.offset);
        if (at.lineNumber == wanted) byLine ??= node;
      }
    }
    if (node.target == null && method == 'group') {
      _groups.add(description);
      super.visitMethodInvocation(node);
      _groups.removeLast();
      return;
    }
    super.visitMethodInvocation(node);
  }

  /// The first argument as a plain string, or null.
  static String? _description(MethodInvocation node) {
    final args = node.argumentList.arguments;
    if (args.isEmpty) return null;
    final first = args.first;
    return first is SimpleStringLiteral || first is AdjacentStrings
        ? (first as StringLiteral).stringValue
        : null;
  }
}

/// A locked property that changed, or was removed or renamed, since it
/// failed: `property.changed_after_failure` (exit 3).
class LockViolation {
  LockViolation(this.entry, this.current);

  final LockEntry entry;

  /// The property as it is now, or null when it's gone.
  final PropertySource? current;

  bool get removed => current == null;

  Map<String, Object?> toJson() => {
    'id': entry.id,
    'file': entry.file,
    'name': entry.name,
    'removed': removed,
  };
}

/// What `verify` did with `deputy.lock`.
class LockSummary {
  const LockSummary({
    this.locked = const [],
    this.added = const [],
    this.cleared = const [],
    this.changed = const [],
  });

  /// Every entry in the lock after the run, those [added] included.
  final List<LockEntry> locked;

  /// The properties that failed for the first time and were locked.
  final List<LockEntry> added;

  /// The properties that passed unchanged, also with the seed that failed,
  /// so the bug is fixed and the entry was removed.
  final List<LockEntry> cleared;

  /// The locked properties that changed since they failed.
  final List<LockViolation> changed;

  /// The error for [changed], or null when there's none.
  DeputyException? error() {
    if (changed.isEmpty) return null;
    final what = [
      for (final v in changed)
        '"${v.entry.name}" in ${v.entry.file} (id ${v.entry.id}) '
            '${v.removed ? 'was removed or renamed' : 'changed'}',
    ].join('; ');
    final ids = [for (final v in changed) v.entry.id];
    final files = {for (final v in changed) v.entry.file}.toList()..sort();
    return DeputyException(
      ErrorCode.propertyChangedAfterFailure,
      '${changed.length == 1 ? 'A property' : 'Properties'} locked in '
      '$lockFile after failing ${changed.length == 1 ? 'has' : 'have'} '
      'changed since: $what. A failed property is the spec: fix the code '
      'under test, not the property.',
      // Not `git checkout`: the file may be untracked, and checking it out
      // would also drop other new properties in it.
      hint:
          'To drop the change, put the property back as $lockFile stores it '
          '(each entry\'s `source`, under `properties.<id>`) in '
          '${files.join(', ')}, then run deputy again. If the change is '
          'intended, a person must review it and run '
          '${ids.map((id) => '`deputy approve $id`').join(', ')} in their own '
          'terminal.',
    );
  }

  Map<String, Object?> toJson() => {
    'locked': [
      for (final e in locked)
        {
          'id': e.id,
          'file': e.file,
          'name': e.name,
          'seed': e.seed,
          'reproduce': e.reproduce,
        },
    ],
    'added': [for (final e in added) e.id],
    'cleared': [
      for (final e in cleared) {'id': e.id, 'file': e.file, 'name': e.name},
    ],
    'changed': [for (final v in changed) v.toJson()],
  };
}
