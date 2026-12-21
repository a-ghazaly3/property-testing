import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/line_info.dart';
import 'package:path/path.dart' as p;

import '../errors.dart';
import 'effects.dart';
import 'model.dart';
import 'patterns.dart';
import 'types.dart';

/// One executable scan analyzed: its element, effects and, once
/// [Scanner.scan] has followed calls, its purity.
class Body {
  Body(this.element, this.effects, this.line, {required this.isAsync});

  final ExecutableElement element;
  final Effects effects;
  final int line;

  /// Whether the body is `async` or `async*`.
  final bool isAsync;

  /// The evidence against purity, direct or through a call. Filled in by
  /// [Scanner.scan].
  final impurities = <String>[];

  /// Every instance field of its own object this body changes, directly or
  /// through methods of the same object it calls.
  final changedFields = <String>{};

  Purity get purity => impurities.isEmpty ? Purity.likely : Purity.unlikely;
  bool get isPure => impurities.isEmpty;
}

/// A class or enum scan found, with what the patterns need from it.
class ClassFacts {
  ClassFacts(this.element, this.line);

  final InterfaceElement element;
  final int line;

  /// Its public methods, getters and operators with bodies, by name.
  final members = <String, Body>{};

  /// Its public named constructors, by name.
  final constructors = <String, Body>{};

  /// `operator ==`, `hashCode` and `compareTo`, when it declares them.
  Body? equals, hash, compareTo;

  String get name => element.name ?? '';
}

/// What scan found in one file before the patterns run.
class UnitFacts {
  UnitFacts(this.path, this.lineInfo);

  /// Relative to the package root, with `/` separators.
  final String path;
  final LineInfo lineInfo;
  int analysisErrors = 0;

  /// Public top-level functions and getters, by name.
  final functions = <String, Body>{};

  /// Public classes and enums, in source order.
  final classes = <ClassFacts>[];
}

/// A file that doesn't parse: the first syntax error and how many there are.
class SyntaxError {
  SyntaxError(this.path, this.line, this.column, this.message, this.count);

  final String path;
  final int line;
  final int column;
  final String message;
  final int count;
}

/// Runs `package:analyzer` over Dart files and finds the declarations and
/// candidate properties in them (spec §6.3).
class Scanner {
  Scanner(this.packageRoot, {this.sdkPath});

  /// The absolute package root. Paths in the results are relative to it.
  final String packageRoot;

  /// The Dart SDK to read the `dart:` libraries from (`findDartSdk`), or
  /// null for the analyzer's default: the SDK of the running executable.
  final String? sdkPath;

  /// Scans [files], absolute paths of Dart files in the package, sorted.
  ///
  /// Throws `target.syntax_error` when a file doesn't parse.
  Future<List<FileScan>> scan(
    List<String> files, {
    required String tool,
  }) async {
    final collection = AnalysisContextCollection(
      includedPaths: files,
      sdkPath: sdkPath,
    );
    try {
      final units = <UnitFacts>[];
      final bodies = <Element, Body>{};
      final syntaxErrors = <SyntaxError>[];
      for (final file in files) {
        final context = collection.contextFor(file);
        final result = await context.currentSession.getResolvedUnit(file);
        if (result is! ResolvedUnitResult) {
          throw StateError('The analyzer could not resolve $file: $result');
        }
        final relative = _relative(file);
        final syntactic = result.diagnostics
            .where(
              (d) => d.diagnosticCode.type == DiagnosticType.SYNTACTIC_ERROR,
            )
            .toList();
        if (syntactic.isNotEmpty) {
          final first = syntactic.first;
          final location = result.lineInfo.getLocation(first.offset);
          syntaxErrors.add(
            SyntaxError(
              relative,
              location.lineNumber,
              location.columnNumber,
              first.message,
              syntactic.length,
            ),
          );
          continue;
        }
        final unit = UnitFacts(relative, result.lineInfo)
          ..analysisErrors = result.diagnostics
              .where((d) => d.severity == Severity.error)
              .length;
        _collect(result.unit, unit, bodies);
        units.add(unit);
      }
      if (syntaxErrors.isNotEmpty) throw _syntaxError(syntaxErrors, tool);
      _propagate(bodies.values);
      final types = TypeRules(changedInPlace: _changedInPlace(bodies.values));
      return [for (final unit in units) Patterns(unit, types).fileScan()];
    } finally {
      await collection.dispose();
    }
  }

  String _relative(String file) =>
      p.posix.joinAll(p.split(p.relative(file, from: packageRoot)));

  static DeputyException _syntaxError(List<SyntaxError> errors, String tool) {
    final first = errors.first;
    final message = first.message.endsWith('.')
        ? first.message
        : '${first.message}.';
    final more = [
      if (first.count > 1)
        '${first.count - 1} more syntax error${first.count == 2 ? '' : 's'} '
            'in it.',
      if (errors.length > 1)
        '${errors.length - 1} more file${errors.length == 2 ? '' : 's'} '
            'that ${errors.length == 2 ? 'doesn\'t' : 'don\'t'} parse.',
    ];
    return DeputyException(
      ErrorCode.targetSyntaxError,
      [
        '${first.path} doesn\'t parse. Line ${first.line}, column '
            '${first.column}: $message',
        ...more,
      ].join(' '),
      hint:
          'Fix the syntax, then run deputy scan again. `$tool analyze '
          '${first.path}` lists every error.',
    );
  }

  /// Walks [unit]: every executable gets a [Body] in [bodies], and the public
  /// declarations go into [facts].
  void _collect(
    CompilationUnit unit,
    UnitFacts facts,
    Map<Element, Body> bodies,
  ) {
    Body? analyze(
      ExecutableElement? element,
      AstNode? body,
      AstNode nameNode, {
      List<AstNode> extra = const [],
      bool isConstructor = false,
    }) {
      if (element == null || body == null) return null;
      if (element.isAbstract || element.isExternal) return null;
      final effects = Effects(element);
      final visitor = EffectVisitor(
        effects,
        facts.lineInfo,
        isConstructor: isConstructor,
      );
      for (final node in [...extra, body]) {
        node.accept(visitor);
      }
      final fragment = element.firstFragment;
      final line = facts.lineInfo
          .getLocation(fragment.nameOffset ?? nameNode.offset)
          .lineNumber;
      final result = Body(
        element,
        effects,
        line,
        isAsync: fragment.isAsynchronous,
      );
      bodies[element.baseElement] = result;
      return result;
    }

    for (final declaration in unit.declarations) {
      switch (declaration) {
        case FunctionDeclaration():
          if (declaration.isSetter) continue;
          final element = declaration.declaredFragment?.element;
          final body = analyze(
            element,
            declaration.functionExpression.body,
            declaration,
          );
          if (body != null && element!.isPublic) {
            facts.functions[element.name ?? ''] = body;
          }
        case ClassDeclaration():
          _collectClass(
            declaration.declaredFragment?.element,
            declaration.body.members,
            declaration,
            facts,
            analyze,
          );
        case EnumDeclaration():
          _collectClass(
            declaration.declaredFragment?.element,
            declaration.body.members,
            declaration,
            facts,
            analyze,
          );
        case MixinDeclaration():
          _collectClass(
            null,
            declaration.body.members,
            declaration,
            facts,
            analyze,
          );
        case ExtensionDeclaration():
          _collectClass(
            null,
            declaration.body.members,
            declaration,
            facts,
            analyze,
          );
        case ExtensionTypeDeclaration():
          _collectClass(
            null,
            declaration.body.members,
            declaration,
            facts,
            analyze,
          );
        default:
          break;
      }
    }
  }

  /// Analyzes the members of a class-like declaration. Only public classes
  /// and enums ([element] not null and public) are listed in [facts].
  void _collectClass(
    InterfaceElement? element,
    List<ClassMember> members,
    AstNode node,
    UnitFacts facts,
    Body? Function(
      ExecutableElement? element,
      AstNode? body,
      AstNode nameNode, {
      List<AstNode> extra,
      bool isConstructor,
    })
    analyze,
  ) {
    final listed = element != null && element.isPublic;
    final ClassFacts? cls;
    if (listed) {
      final offset = element.firstFragment.nameOffset ?? node.offset;
      cls = ClassFacts(element, facts.lineInfo.getLocation(offset).lineNumber);
      facts.classes.add(cls);
    } else {
      cls = null;
    }
    for (final member in members) {
      switch (member) {
        case MethodDeclaration():
          if (member.isSetter) continue;
          final memberElement = member.declaredFragment?.element;
          final body = analyze(memberElement, member.body, member);
          if (body == null || cls == null || !memberElement!.isPublic) {
            continue;
          }
          final name = memberElement.name ?? '';
          switch (name) {
            case '==':
              cls.equals = body;
            case 'hashCode':
              cls.hash = body;
            case 'compareTo':
              cls.compareTo = body;
            case 'toString' || 'noSuchMethod':
              break;
            default:
              cls.members[name] = body;
          }
        case ConstructorDeclaration():
          final ctor = member.declaredFragment?.element;
          final body = analyze(
            ctor,
            member.body,
            member,
            extra: member.initializers,
            isConstructor: true,
          );
          if (body != null &&
              cls != null &&
              ctor!.isPublic &&
              (ctor.name ?? 'new') != 'new' &&
              ctor.name!.isNotEmpty) {
            cls.constructors[ctor.name!] = body;
          }
        default:
          break;
      }
    }
  }

  /// Follows calls between bodies until nothing changes: a body that calls
  /// an impure one is impure, and a method that calls a method of the same
  /// object that changes fields changes them too.
  static void _propagate(Iterable<Body> all) {
    final byElement = {for (final body in all) body.element.baseElement: body};
    for (final body in all) {
      if (body.isAsync) {
        body.impurities.add('is async (line ${body.line})');
      }
      final returns = body.element.returnType;
      if (!body.isAsync &&
          (returns.isDartAsyncFuture ||
              returns.isDartAsyncFutureOr ||
              returns.isDartAsyncStream)) {
        body.impurities.add(
          'returns `${returns.getDisplayString()}` (line ${body.line})',
        );
      }
      body.impurities.addAll(body.effects.messages);
      body.changedFields.addAll(body.effects.changedFields);
    }
    var changed = true;
    while (changed) {
      changed = false;
      for (final body in all) {
        if (body.isPure) {
          for (final MapEntry(key: callee, value: line)
              in body.effects.calls.entries) {
            final target = byElement[callee];
            if (target != null && target != body && !target.isPure) {
              body.impurities.add(
                'calls `${_displayName(target.element)}` (line $line), which '
                'is impure',
              );
              changed = true;
              break;
            }
          }
        }
        for (final callee in body.effects.selfCalls) {
          final target = byElement[callee];
          if (target == null) continue;
          if (body.changedFields.addNew(target.changedFields)) changed = true;
        }
      }
    }
  }

  /// The classes whose instance methods change their own fields, each with
  /// the first field and method found.
  static Map<InterfaceElement, String> _changedInPlace(Iterable<Body> all) {
    final changed = <InterfaceElement, String>{};
    for (final body in all) {
      final element = body.element;
      final owner = element.enclosingElement;
      if (owner is! InterfaceElement ||
          element.isStatic ||
          element is ConstructorElement ||
          body.changedFields.isEmpty) {
        continue;
      }
      final field = (body.changedFields.toList()..sort()).first;
      changed.putIfAbsent(
        owner,
        () => field == 'this'
            ? '`${element.name}` changes it in place'
            : 'field `$field` changed by `${element.name}`',
      );
    }
    return changed;
  }

  static String _displayName(ExecutableElement element) {
    final owner = element.enclosingElement;
    final name = element is ConstructorElement
        ? (element.name == null || element.name == 'new' ? '' : element.name!)
        : element.name ?? '';
    if (owner is InterfaceElement) {
      return name.isEmpty ? '${owner.name}' : '${owner.name}.$name';
    }
    return name;
  }
}

extension on Set<String> {
  /// Adds [others] and says whether anything was new.
  bool addNew(Iterable<String> others) {
    final before = length;
    addAll(others);
    return length != before;
  }
}
