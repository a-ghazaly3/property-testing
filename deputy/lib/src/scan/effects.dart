import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/source/line_info.dart';

/// What one body does that matters to scan: signs of an effect, the
/// functions it calls, and the fields of its own object it changes.
///
/// Every function, method, getter, operator and constructor in a scanned
/// file gets one, public or not, so purity can follow calls to private
/// helpers.
class Effects {
  Effects(this.element);

  /// The declaration the body belongs to.
  final ExecutableElement element;

  /// Signs of an effect, by spec §6.3's purity rules. Each holds a message
  /// like "calls `print`" and the line it was first seen on.
  final evidence = <String, int>{};

  /// The functions, methods, getters, operators and constructors the body
  /// uses, with the first line each is used on.
  final calls = <Element, int>{};

  /// The methods of the same object the body calls (`foo()`, `this.foo()`).
  final selfCalls = <Element>{};

  /// The instance fields of its own object the body assigns or changes in
  /// place, by name.
  final changedFields = <String>{};

  /// The evidence as text, e.g. "calls `print` (line 12)".
  List<String> get messages => [
    for (final MapEntry(key: message, value: line) in evidence.entries)
      '$message (line $line)',
  ];

  void add(String message, int line) =>
      evidence.putIfAbsent(message, () => line);
}

/// Methods of `dart:core` and `dart:collection` types that change the
/// receiver in place.
const _mutators = {
  'add', 'addAll', 'addEntries', 'addFirst', 'addLast', 'insert', //
  'insertAll', 'remove', 'removeAt', 'removeFirst', 'removeLast',
  'removeRange', 'removeWhere', 'removeAll', 'retainAll', 'retainWhere',
  'clear', 'sort', 'shuffle', 'fillRange', 'setAll', 'setRange',
  'replaceRange', 'putIfAbsent', 'update', 'updateAll', 'write', 'writeln',
  'writeAll', 'writeCharCode',
};

/// Libraries whose use counts as IO.
const _ioLibraries = {'dart:io', 'dart:html', 'dart:ffi', 'dart:isolate'};

/// Where a value a body changes lives.
enum _Place { local, parameter, field, self, topLevel, staticField }

typedef _Root = ({_Place place, String name});

/// Walks one body and fills in an [Effects].
class EffectVisitor extends RecursiveAstVisitor<void> {
  EffectVisitor(this.effects, this.lineInfo, {required this.isConstructor});

  final Effects effects;
  final LineInfo lineInfo;

  /// Constructors assign their own fields as a matter of course, so those
  /// assignments aren't effects.
  final bool isConstructor;

  int _line(AstNode node) => lineInfo.getLocation(node.offset).lineNumber;

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    _write(node.leftHandSide, node.writeElement, node);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    final op = node.operator.lexeme;
    if (op == '++' || op == '--') {
      _write(node.operand, node.writeElement, node);
    } else {
      _call(node.element, node);
    }
    super.visitPrefixExpression(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    final op = node.operator.lexeme;
    if (op == '++' || op == '--') {
      _write(node.operand, node.writeElement, node);
    }
    super.visitPostfixExpression(node);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    _call(node.element, node);
    super.visitBinaryExpression(node);
  }

  @override
  void visitIndexExpression(IndexExpression node) {
    if (node.inGetterContext()) _call(node.element, node);
    super.visitIndexExpression(node);
  }

  @override
  void visitAwaitExpression(AwaitExpression node) {
    effects.add('awaits', _line(node));
    super.visitAwaitExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final element = node.methodName.element?.baseElement;
    final target = node.realTarget;
    if (element is MethodElement && _isMutator(element)) {
      _change(target == null ? _self : _root(target), node);
    }
    if (target == null || target is ThisExpression) {
      final owner = effects.element.enclosingElement;
      if (element != null &&
          owner is InterfaceElement &&
          element.enclosingElement == owner) {
        effects.selfCalls.add(element);
      }
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitConstructorName(ConstructorName node) {
    _call(node.element, node);
    super.visitConstructorName(node);
  }

  @override
  void visitNamedType(NamedType node) {
    _usesLibrary(node.element, node);
    super.visitNamedType(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final element = node.element;
    if (element is PropertyAccessorElement && node.inGetterContext()) {
      final variable = element.variable;
      if (!variable.isFinal && !variable.isConst) {
        if (variable is TopLevelVariableElement) {
          effects.add(
            'reads non-final top-level variable `${variable.name}`',
            _line(node),
          );
        } else if (variable is FieldElement && variable.isStatic) {
          effects.add(
            'reads non-final static field '
            '`${variable.enclosingElement.name}.${variable.name}`',
            _line(node),
          );
        }
      }
    }
    _usesLibrary(element, node);
    _call(element, node);
    super.visitSimpleIdentifier(node);
  }

  /// Records a use of a function, method, getter or constructor.
  void _call(Element? element, AstNode node) {
    if (element is ExecutableElement) {
      effects.calls.putIfAbsent(element.baseElement, () => _line(node));
    }
  }

  /// Records uses of IO, the clock, `Random`, `print` and `dart:async`.
  void _usesLibrary(Element? element, AstNode node) {
    if (element == null) return;
    final uri = element.library?.uri.toString();
    if (uri == null) return;
    final owner = element is InterfaceElement
        ? element
        : element.enclosingElement is InterfaceElement
        ? element.enclosingElement as InterfaceElement
        : null;
    final name = element.name;
    final line = _line(node);
    if (_ioLibraries.contains(uri)) {
      effects.add('uses $uri (`${owner?.name ?? name}`)', line);
    } else if (uri == 'dart:async') {
      effects.add('uses `${owner?.name ?? name}`', line);
    } else if (uri == 'dart:math' && owner?.name == 'Random') {
      effects.add('uses `Random`', line);
    } else if (uri == 'dart:core') {
      if (element is TopLevelFunctionElement && name == 'print') {
        effects.add('calls `print`', line);
      } else if (element is ConstructorElement &&
          owner?.name == 'DateTime' &&
          (name == 'now' || name == 'timestamp')) {
        effects.add('calls `DateTime.$name`', line);
      } else if (owner?.name == 'Stopwatch') {
        effects.add('uses `Stopwatch`', line);
      }
    } else if (uri.startsWith('package:flutter/') && name == 'debugPrint') {
      effects.add('calls `debugPrint`', line);
    }
  }

  /// An assignment, `++` or `--` to [target], which writes [writeElement].
  void _write(Expression target, Element? writeElement, AstNode node) {
    final lhs = target.unParenthesized;
    switch (lhs) {
      case SimpleIdentifier():
        _assign(_rootOf(writeElement), node);
      case IndexExpression():
        _change(_root(lhs.realTarget), node);
      case PropertyAccess(realTarget: ThisExpression()):
        _assign(_rootOf(writeElement), node);
      case PropertyAccess():
        _change(_root(lhs.realTarget), node);
      case PrefixedIdentifier(:final prefix):
        final prefixElement = prefix.element;
        if (prefixElement is PrefixElement ||
            prefixElement is InterfaceElement) {
          _assign(_rootOf(writeElement), node);
        } else {
          _change(_root(prefix), node);
        }
      default:
        break;
    }
  }

  /// A variable itself is assigned.
  void _assign(_Root? root, AstNode node) {
    if (root == null) return;
    final line = _line(node);
    switch (root.place) {
      case _Place.topLevel:
        effects.add('assigns top-level variable `${root.name}`', line);
      case _Place.staticField:
        effects.add('assigns static field `${root.name}`', line);
      case _Place.field:
        if (isConstructor) return;
        effects.changedFields.add(root.name);
        effects.add('assigns field `${root.name}`', line);
      case _Place.self || _Place.parameter || _Place.local:
        break;
    }
  }

  /// The value a variable holds is changed in place.
  void _change(_Root? root, AstNode node) {
    if (root == null) return;
    final line = _line(node);
    switch (root.place) {
      case _Place.topLevel:
        effects.add('changes top-level variable `${root.name}`', line);
      case _Place.staticField:
        effects.add('changes static field `${root.name}`', line);
      case _Place.field:
        if (isConstructor) return;
        effects.changedFields.add(root.name);
        effects.add('changes field `${root.name}`', line);
      case _Place.self:
        if (isConstructor) return;
        effects.changedFields.add('this');
        effects.add('changes `this`', line);
      case _Place.parameter:
        effects.add('changes parameter `${root.name}`', line);
      case _Place.local:
        break;
    }
  }

  static const _Root _self = (place: _Place.self, name: 'this');

  /// Where the value [expression] reads lives, or null when it's a fresh
  /// value, such as a call's result.
  _Root? _root(Expression expression) {
    final e = expression.unParenthesized;
    switch (e) {
      case ThisExpression():
        return _self;
      case SimpleIdentifier():
        return _rootOf(e.element);
      case PrefixedIdentifier(:final prefix, :final identifier):
        final prefixElement = prefix.element;
        if (prefixElement is PrefixElement ||
            prefixElement is InterfaceElement) {
          return _rootOf(identifier.element);
        }
        return _root(prefix);
      case PropertyAccess(realTarget: ThisExpression(), :final propertyName):
        return _rootOf(propertyName.element);
      case PropertyAccess(:final realTarget):
        return _root(realTarget);
      case IndexExpression(:final realTarget):
        return _root(realTarget);
      default:
        return null;
    }
  }

  _Root? _rootOf(Element? element) {
    switch (element) {
      case PropertyAccessorElement(:final variable):
        if (variable is TopLevelVariableElement) {
          return (place: _Place.topLevel, name: variable.name ?? '');
        }
        if (variable is FieldElement) {
          if (variable.isStatic) {
            return (
              place: _Place.staticField,
              name: '${variable.enclosingElement.name}.${variable.name}',
            );
          }
          return (place: _Place.field, name: variable.name ?? '');
        }
        return null;
      case FieldElement():
        return element.isStatic
            ? (
                place: _Place.staticField,
                name: '${element.enclosingElement.name}.${element.name}',
              )
            : (place: _Place.field, name: element.name ?? '');
      case TopLevelVariableElement():
        return (place: _Place.topLevel, name: element.name ?? '');
      case FormalParameterElement():
        return (place: _Place.parameter, name: element.name ?? '');
      case LocalVariableElement():
        return (place: _Place.local, name: element.name ?? '');
      default:
        return null;
    }
  }

  static bool _isMutator(MethodElement method) {
    final uri = method.library.uri.toString();
    return (uri == 'dart:core' || uri == 'dart:collection') &&
        _mutators.contains(method.name);
  }
}
