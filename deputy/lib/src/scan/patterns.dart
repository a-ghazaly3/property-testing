import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import 'model.dart';
import 'scanner.dart';
import 'types.dart';

/// Round-trip name pairs, forward first: the forward function's inputs are
/// the ones a property generates (spec §6.3).
const _roundTrips = [
  ('encode', 'decode'),
  ('toJson', 'fromJson'),
  ('serialize', 'deserialize'),
  ('format', 'parse'),
  ('compress', 'decompress'),
  ('encrypt', 'decrypt'),
];

/// Lower-case pieces of a name that suggest idempotence. `dedup` also
/// matches `dedupe` and `deduplicate`, and the `-is-` spellings are British.
const _idempotentNames = [
  'normaliz', 'normalis', 'sanitiz', 'sanitis', 'canonical', 'trim', //
  'dedup', 'sort',
];

/// Words of a name that suggest commutativity.
const _commutativeWords = {'add', 'merge', 'union', 'combine', 'max', 'min'};

/// One input a property would generate, with how `why` refers to it.
typedef _Input = ({String label, DartType type});

/// Applies spec §6.3's patterns and reach rules to one file's facts.
class Patterns {
  Patterns(this.unit, this.types);

  final UnitFacts unit;
  final TypeRules types;

  final _declarations = <Declaration>[];
  final _candidates = <(int, Candidate)>[];

  /// Each listed body's [Declaration.name].
  final _names = <Body, String>{};

  /// Bodies that already have a candidate other than invariant.
  final _covered = <Body>{};

  FileScan fileScan() {
    for (final MapEntry(key: name, value: body) in unit.functions.entries) {
      _declare(body, name);
    }
    for (final cls in unit.classes) {
      _declarations.add(
        Declaration(
          name: cls.name,
          kind: cls.element is EnumElement
              ? DeclarationKind.enum_
              : DeclarationKind.class_,
          line: cls.line,
          signature: cls.element.displayString(),
        ),
      );
      for (final MapEntry(key: name, value: body) in cls.members.entries) {
        _declare(body, '${cls.name}.$name');
      }
    }

    _scope(unit.functions, const {}, null);
    for (final cls in unit.classes) {
      _scope(cls.members, cls.constructors, cls);
      _equality(cls);
      _ordering(cls);
      _modelBased(cls);
    }
    for (final body in _names.keys.toList()) {
      if (body.element is ConstructorElement) continue;
      if (body.isPure && !_covered.contains(body)) _invariant(body);
    }

    // List.sort isn't stable, so ties keep the order they were found in.
    final declarations = _stableSort(
      _declarations,
      (a, b) => a.line.compareTo(b.line),
    );
    final candidates = _stableSort(_candidates, (a, b) {
      final byLine = a.$1.compareTo(b.$1);
      return byLine != 0
          ? byLine
          : a.$2.pattern.index.compareTo(b.$2.pattern.index);
    });
    return FileScan(
      path: unit.path,
      analysisErrors: unit.analysisErrors,
      declarations: declarations,
      candidates: [for (final (_, c) in candidates) c],
    );
  }

  static List<T> _stableSort<T>(List<T> items, int Function(T, T) compare) {
    final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])]
      ..sort((a, b) {
        final c = compare(a.$2, b.$2);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    return [for (final (_, item) in indexed) item];
  }

  void _declare(Body body, String name) {
    final element = body.element;
    final kind = switch (element) {
      ConstructorElement() => DeclarationKind.constructor,
      GetterElement() => DeclarationKind.getter,
      MethodElement(isOperator: true) => DeclarationKind.operator,
      MethodElement() => DeclarationKind.method,
      _ => DeclarationKind.function,
    };
    final signature = element.displayString();
    _names[body] = name;
    _declarations.add(
      Declaration(
        name: name,
        kind: kind,
        line: body.line,
        signature:
            element.isStatic && element.enclosingElement is InterfaceElement
            ? 'static $signature'
            : signature,
        purity: body.purity,
        impurities: body.impurities,
      ),
    );
  }

  void _add(
    Pattern pattern,
    List<Body> bodies,
    String patternWhy, {
    required int line,
    required List<_Input> inputs,
    List<Body> checked = const [],
    List<DartType> results = const [],
    List<String>? names,
  }) {
    final reach = _reach(inputs, checked, results);
    _candidates.add((
      line,
      Candidate(
        pattern: pattern,
        declarations: names ?? [for (final b in bodies) _names[b]!],
        reach: reach.reach,
        provable: reach.provable,
        why: '$patternWhy ${reach.why}',
      ),
    ));
  }

  // --- Patterns over a scope: top-level functions, or one class. ---

  void _scope(
    Map<String, Body> members,
    Map<String, Body> constructors,
    ClassFacts? cls,
  ) {
    final all = {...members, ...constructors};
    for (final MapEntry(key: name, value: body) in members.entries) {
      _roundTrip(name, body, all, cls);
      _idempotence(name, body, cls);
      _commutativity(name, body, cls);
      _comparator(name, body);
    }
  }

  void _roundTrip(
    String name,
    Body forward,
    Map<String, Body> scope,
    ClassFacts? cls,
  ) {
    if (forward.element is GetterElement) return;
    final words = _words(name);
    for (final (there, back) in _roundTrips) {
      final at = _find(words, _words(there));
      if (at < 0) continue;
      final partnerWords = [
        ...words.sublist(0, at),
        ..._words(back),
        ...words.sublist(at + _words(there).length),
      ];
      for (final MapEntry(key: otherName, value: backward) in scope.entries) {
        if (backward == forward || !_same(_words(otherName), partnerWords)) {
          continue;
        }
        if (!_names.containsKey(backward)) {
          _declare(backward, '${cls!.name}.$otherName');
        }
        _covered
          ..add(forward)
          ..add(backward);
        _add(
          Pattern.roundTrip,
          [forward, backward],
          'Names pair `$name` with `$otherName`: undoing one with the '
          'other should give the input back.',
          line: forward.line,
          inputs: _inputs(forward),
          checked: [forward, backward],
          results: [
            forward.element.returnType,
            backward.element.returnType,
            for (final p in backward.element.formalParameters) p.type,
          ],
        );
      }
    }
  }

  void _idempotence(String name, Body body, ClassFacts? cls) {
    final lower = name.toLowerCase();
    if (!_idempotentNames.any(lower.contains)) return;
    final element = body.element;
    final returns = element.returnType;
    final positional = element.formalParameters
        .where((p) => p.isPositional)
        .toList();
    final self = cls != null && !element.isStatic ? cls.element.thisType : null;
    final String law;
    if (positional.isNotEmpty && _sameType(positional.first.type, returns)) {
      law =
          'it returns the type it takes, so applying it twice should equal '
          'applying it once.';
    } else if (self != null &&
        _sameType(returns, self) &&
        element.formalParameters.every((p) => !p.isRequired)) {
      law =
          'it returns a `${cls!.name}`, so applying it twice should equal '
          'applying it once.';
    } else if (self != null &&
        returns is VoidType &&
        element.formalParameters.every((p) => !p.isRequired)) {
      law = 'calling it twice should leave the same state as calling it once.';
    } else {
      return;
    }
    _covered.add(body);
    _add(
      Pattern.idempotence,
      [body],
      'Its name suggests idempotence, and $law',
      line: body.line,
      inputs: _inputs(body),
      checked: [body],
      results: [returns],
    );
  }

  void _commutativity(String name, Body body, ClassFacts? cls) {
    if (!_words(name).any(_commutativeWords.contains)) return;
    final element = body.element;
    if (element is! MethodElement && element is! TopLevelFunctionElement) {
      return;
    }
    final returns = element.returnType;
    final positional = element.formalParameters
        .where((p) => p.isPositional)
        .toList();
    final String law;
    if (cls != null && !element.isStatic) {
      final self = cls.element.thisType;
      if (positional.isEmpty ||
          !_sameType(positional.first.type, self) ||
          !_sameType(returns, self)) {
        return;
      }
      law = 'a.$name(b) should equal b.$name(a).';
    } else {
      if (positional.length < 2 ||
          !_sameType(positional[0].type, positional[1].type) ||
          !_sameType(positional[0].type, returns)) {
        return;
      }
      law = '$name(a, b) should equal $name(b, a).';
    }
    final t = returns.getDisplayString();
    _covered.add(body);
    _add(
      Pattern.commutativity,
      [body],
      'Named `$name` with type ($t, $t) → $t: $law',
      line: body.line,
      inputs: _inputs(body),
      checked: [body],
      results: [returns],
    );
  }

  /// A comparator function, `(T, T) → int` named `compare…`, suggests an
  /// ordering too (design §7.1: "comparators and sorting").
  void _comparator(String name, Body body) {
    if (!_words(name).contains('compare')) return;
    final element = body.element;
    if (element is! TopLevelFunctionElement &&
        !(element is MethodElement && element.isStatic)) {
      return;
    }
    final positional = element.formalParameters
        .where((p) => p.isPositional)
        .toList();
    if (positional.length < 2 ||
        !_sameType(positional[0].type, positional[1].type) ||
        !element.returnType.isDartCoreInt) {
      return;
    }
    _covered.add(body);
    _add(
      Pattern.ordering,
      [body],
      'A comparator: `$name` should be a total order (antisymmetric and '
      'transitive).',
      line: body.line,
      inputs: _inputs(body),
      checked: [body],
      results: [element.returnType],
    );
  }

  // --- Class-level patterns. ---

  void _equality(ClassFacts cls) {
    final equals = cls.equals;
    if (equals == null) return;
    final hash = cls.hash;
    _add(
      Pattern.equality,
      const [],
      hash == null
          ? 'Overrides == but not hashCode: equal values may get different '
                'hash codes, and == should be an equivalence.'
          : 'Overrides == and hashCode: == should be an equivalence, and '
                'equal values should have equal hash codes.',
      names: [cls.name],
      line: cls.line,
      inputs: [(label: 'values of `${cls.name}`', type: cls.element.thisType)],
      checked: [equals, ?hash],
    );
  }

  void _ordering(ClassFacts cls) {
    final comparable = cls.element.allSupertypes.any(
      (t) => t.element.name == 'Comparable' && t.element.library.isDartCore,
    );
    final compareTo = cls.compareTo;
    if (!comparable && compareTo == null) return;
    _add(
      Pattern.ordering,
      const [],
      '${comparable ? 'Implements `Comparable`' : 'Declares `compareTo`'}: '
      'compareTo should be a total order (antisymmetric and transitive).',
      names: [cls.name],
      line: cls.line,
      inputs: [(label: 'values of `${cls.name}`', type: cls.element.thisType)],
      checked: [?compareTo],
    );
  }

  void _modelBased(ClassFacts cls) {
    final element = cls.element;
    if (element is! ClassElement || element.isAbstract) return;
    final mutable = {
      for (final f in TypeRules.instanceFields(element))
        if (!f.isFinal && !f.isConst) f.name ?? '',
    };
    final changers = <String, Body>{};
    for (final MapEntry(key: name, value: body) in cls.members.entries) {
      final e = body.element;
      if (e is! MethodElement || e.isStatic || e.isOperator) continue;
      final fields = body.changedFields.difference(const {'this'});
      if (fields.isEmpty) continue;
      changers[name] = body;
      mutable.addAll(fields);
    }
    if (mutable.isEmpty || changers.length < 2) return;
    final fields = (mutable.toList()..sort()).map((f) => '`$f`').toList();
    final methods = changers.keys.map((m) => '`$m`').toList();
    final inputs = [
      for (final MapEntry(key: method, value: body) in changers.entries)
        for (final p in body.element.formalParameters)
          (label: '`${p.name}` of `$method`', type: p.type),
    ];
    // Behaviours aren't proven in v0.1 (mutation is outside design §8.5's
    // subset), so the reach is exhaustive-ready or tested-only: stateful
    // exhaustive draws each action's arguments.
    final notEnumerable = _firstCulprit(inputs, types.notEnumerable);
    final argumentTypes = {
      for (final i in inputs) '`${i.type.getDisplayString()}`',
    }.toList();
    final String reachWhy;
    if (notEnumerable != null) {
      reachWhy = 'Not enumerable: ${_show(notEnumerable)}.';
    } else if (argumentTypes.isEmpty) {
      reachWhy = 'Its actions take no arguments.';
    } else {
      reachWhy =
          'Action arguments ${_list(argumentTypes)} can be enumerated within '
          'bounds.';
    }
    _candidates.add((
      cls.line,
      Candidate(
        pattern: Pattern.modelBased,
        declarations: [cls.name],
        reach: notEnumerable == null ? Reach.exhaustiveReady : Reach.testedOnly,
        provable: false,
        why:
            'Mutable ${fields.length == 1 ? 'field' : 'fields'} '
            '${_list(fields)}, changed by ${_list(methods)}: test it with a '
            'Behaviour against a model. $reachWhy',
      ),
    ));
  }

  void _invariant(Body body) {
    _add(
      Pattern.invariant,
      [body],
      'Pure, and no other pattern fits: check what always holds of its '
      'result.',
      line: body.line,
      inputs: _inputs(body),
      checked: [body],
      results: [body.element.returnType],
    );
  }

  // --- Reach. ---

  /// The inputs a property about [body] generates: the receiver of an
  /// instance member, then the parameters.
  static List<_Input> _inputs(Body body) {
    final element = body.element;
    final owner = element.enclosingElement;
    return [
      if (owner is InterfaceElement &&
          !element.isStatic &&
          element is! ConstructorElement)
        (label: '`this`', type: owner.thisType),
      for (final p in element.formalParameters)
        (label: '`${p.name}`', type: p.type),
    ];
  }

  /// The reach tag (spec §6.3), checked in the spec's order, and its reason.
  ///
  /// [checked] are the bodies that must be pure for a proof, and [results]
  /// the types besides [inputs] that must be in the subset.
  ({Reach reach, bool provable, String why}) _reach(
    List<_Input> inputs,
    List<Body> checked,
    List<DartType> results,
  ) {
    final notEnumerable = _firstCulprit(inputs, types.notEnumerable);
    String? notProvable;
    for (final body in checked) {
      if (!body.isPure) {
        notProvable = 'impure, ${body.impurities.first}';
        break;
      }
    }
    if (notProvable == null) {
      final culprit = _firstCulprit([
        ...inputs,
        for (final type in results) (label: 'the result', type: type),
      ], types.notInSubset);
      if (culprit != null) notProvable = _show(culprit);
    }
    final provable = notProvable == null;

    if (notEnumerable == null) {
      final types = {for (final i in inputs) '`${i.type.getDisplayString()}`'};
      final enumerable = types.isEmpty
          ? 'It takes no inputs, so one case covers it.'
          : '${_list(types.toList())} can be enumerated within bounds.';
      return (
        reach: Reach.exhaustiveReady,
        provable: provable,
        why: provable
            ? '$enumerable Also provable.'
            : '$enumerable Not provable: $notProvable.',
      );
    }
    final notEnumerableText = _show(notEnumerable);
    if (provable) {
      return (
        reach: Reach.provable,
        provable: true,
        why:
            'Provable: synchronous, and every type is in the proof subset. '
            'Not enumerable: $notEnumerableText.',
      );
    }
    return (
      reach: Reach.testedOnly,
      provable: false,
      why: notProvable == notEnumerableText
          ? 'Neither enumerable nor provable: $notEnumerableText.'
          : 'Not enumerable: $notEnumerableText. Not provable: $notProvable.',
    );
  }

  static ({Culprit culprit, String label})? _firstCulprit(
    List<_Input> inputs,
    Culprit? Function(DartType) rule,
  ) {
    for (final input in inputs) {
      final culprit = rule(input.type);
      if (culprit != null) return (culprit: culprit, label: input.label);
    }
    return null;
  }

  /// "`double` in `price`", or "`Cart` in `this` (mutable field `items`)".
  static String _show(({Culprit culprit, String label}) found) {
    final (:culprit, :label) = found;
    return '${culprit.type} in $label'
        '${culprit.detail == null ? '' : ' (${culprit.detail})'}';
  }

  // --- Names and types. ---

  /// The lower-case words of a camelCase or snake_case name:
  /// `cartToJSON` → `cart`, `to`, `json`.
  static List<String> _words(String name) =>
      RegExp(r'[A-Z]+(?![a-z])|[A-Z]?[a-z]+|[0-9]+')
          .allMatches(name)
          .map((m) => m[0]!.toLowerCase())
          .toList();

  /// Where [needle] starts in [words], or -1.
  static int _find(List<String> words, List<String> needle) {
    for (var i = 0; i + needle.length <= words.length; i++) {
      if (_same(words.sublist(i, i + needle.length), needle)) return i;
    }
    return -1;
  }

  static bool _same(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameType(DartType a, DartType b) =>
      a == b || a.getDisplayString() == b.getDisplayString();

  /// `a`, `a and b`, `a, b and c`.
  static String _list(List<String> items) => items.length <= 1
      ? items.join()
      : '${items.sublist(0, items.length - 1).join(', ')} and ${items.last}';
}
