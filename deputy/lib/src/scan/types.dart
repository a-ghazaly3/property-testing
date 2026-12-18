import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// The part of a type that keeps it from qualifying, e.g. `double` inside
/// `List<double>`, with a detail when the type's name alone doesn't say why.
typedef Culprit = ({String type, String? detail});

/// Decides whether types can be enumerated (exhaustive-ready) or modelled in
/// Lean (provable), by spec §6.3 and design §8.5.
///
/// Each check returns null when the type qualifies, or the [Culprit].
class TypeRules {
  TypeRules({this.changedInPlace = const {}});

  /// Classes whose own methods change their fields in place, with how, e.g.
  /// "field `_items` changed by `push`". Their `final` fields don't make them
  /// values, so they qualify for neither rule.
  final Map<InterfaceElement, String> changedInPlace;

  /// Null when [type] can be enumerated within bounds: `bool`, an enum,
  /// `int`, `String`, a `List` or `Set` of those, or a record, `final`-field
  /// class or sealed class built from them. `T?` qualifies when `T` does, and
  /// a type parameter when its bound does (an unbounded one is tested at a
  /// type you pick, such as `int`).
  Culprit? notEnumerable(DartType type) => _enumerable(type, {});

  /// Null when [type] is in design §8.5's supported subset: `bool`, enums,
  /// sealed classes, `int`, `BigInt`, `String`, `List`, `Set`, `Map`,
  /// records, classes with `final` fields and `T?`. `void` qualifies as a
  /// result type.
  Culprit? notInSubset(DartType type) => _subset(type, {});

  Culprit? _enumerable(DartType type, Set<InterfaceElement> visiting) {
    if (type is TypeParameterType) {
      final bound = type.bound;
      return _isTop(bound) ? null : _enumerable(bound, visiting);
    }
    if (type.isDartCoreNull) return null;
    if (type is RecordType) {
      return _fields(type, (t) => _enumerable(t, visiting));
    }
    if (type is! InterfaceType) return _named(type);
    if (type.isDartCoreBool || type.isDartCoreInt || type.isDartCoreString) {
      return null;
    }
    if (type.isDartCoreList || type.isDartCoreSet) {
      return _enumerable(type.typeArguments.single, visiting);
    }
    final element = type.element;
    if (element is EnumElement) return null;
    if (element is! ClassElement || element.library.isInSdk) {
      return _named(type);
    }
    if (!visiting.add(element)) return (type: _show(type), detail: 'recursive');
    try {
      return _class(element, (t) => _enumerable(t, visiting));
    } finally {
      visiting.remove(element);
    }
  }

  Culprit? _subset(DartType type, Set<InterfaceElement> visiting) {
    if (type is TypeParameterType) {
      final bound = type.bound;
      return _isTop(bound) ? null : _subset(bound, visiting);
    }
    if (type is VoidType || type.isDartCoreNull) return null;
    if (type is RecordType) {
      return _fields(type, (t) => _subset(t, visiting));
    }
    if (type is! InterfaceType) return _named(type);
    if (type.isDartCoreBool || type.isDartCoreInt || type.isDartCoreString) {
      return null;
    }
    if (type.isDartCoreList ||
        type.isDartCoreSet ||
        type.isDartCoreMap ||
        _isBigInt(type)) {
      for (final argument in type.typeArguments) {
        final culprit = _subset(argument, visiting);
        if (culprit != null) return culprit;
      }
      return null;
    }
    final element = type.element;
    if (element is EnumElement) return null;
    if (element is! ClassElement || element.library.isInSdk) {
      return _named(type);
    }
    // A recursive class is an inductive type in Lean, so it qualifies.
    if (!visiting.add(element)) return null;
    try {
      return _class(element, (t) => _subset(t, visiting));
    } finally {
      visiting.remove(element);
    }
  }

  static Culprit? _fields(RecordType type, Culprit? Function(DartType) check) {
    for (final field in [...type.positionalFields, ...type.namedFields]) {
      final culprit = check(field.type);
      if (culprit != null) return culprit;
    }
    return null;
  }

  /// A class the package declares qualifies when it's sealed and each direct
  /// subtype qualifies, or when it's concrete and its instance fields are all
  /// final and qualify.
  Culprit? _class(ClassElement element, Culprit? Function(DartType) check) {
    if (element.isSealed) {
      for (final subtype in directSubtypes(element)) {
        final culprit = check(subtype.thisType);
        if (culprit != null) return culprit;
      }
      return null;
    }
    final name = '`${element.name}`';
    if (element.isAbstract) return (type: name, detail: 'abstract');
    for (final field in instanceFields(element)) {
      if (!field.isFinal && !field.isConst) {
        return (type: name, detail: 'mutable field `${field.name}`');
      }
      final culprit = check(field.type);
      if (culprit != null) return culprit;
    }
    final changed = changedInPlace[element];
    if (changed != null) return (type: name, detail: changed);
    return null;
  }

  /// The classes, enums and mixins in [sealed]'s library that name it as a
  /// direct supertype (classes, then enums, then mixins): the cases a switch
  /// over it has to cover.
  ///
  /// analyzer 14.8 has this as `ClassElement.directSubtypesOfSealed`, but it
  /// needs Dart 3.13, and deputy supports Dart 3.11 (D32).
  static List<InterfaceElement> directSubtypes(ClassElement sealed) {
    final library = sealed.library;
    bool names(InterfaceType? type) => type?.element == sealed;
    return [
      for (final candidate in <InterfaceElement>[
        ...library.classes,
        ...library.enums,
        ...library.mixins,
      ])
        if (candidate != sealed &&
            (names(candidate.supertype) ||
                candidate.interfaces.any(names) ||
                candidate.mixins.any(names) ||
                (candidate is MixinElement &&
                    candidate.superclassConstraints.any(names))))
          candidate,
    ];
  }

  /// The instance fields [element] declares or inherits from the package's
  /// superclasses and mixins, not counting getters and setters.
  static List<FieldElement> instanceFields(InterfaceElement element) {
    final fields = <FieldElement>[];
    final seen = <InterfaceElement>{};
    void collect(InterfaceElement e) {
      if (!seen.add(e) || e.library.isInSdk) return;
      fields.addAll(e.fields.where(isStorage));
      final supertype = e.supertype;
      if (supertype != null) collect(supertype.element);
      for (final mixin in e.mixins) {
        collect(mixin.element);
      }
    }

    collect(element);
    return fields;
  }

  /// Whether [field] holds a value in each instance: written as a field or
  /// declared by a primary constructor, not induced by a getter.
  static bool isStorage(FieldElement field) =>
      !field.isStatic &&
      !field.isOriginGetterSetter &&
      !field.isOriginEnumValues &&
      !field.isEnumConstant &&
      !field.isAbstract &&
      !field.isExternal;

  static bool _isTop(DartType type) =>
      type is DynamicType || type.isDartCoreObject;

  static bool _isBigInt(InterfaceType type) =>
      type.element.name == 'BigInt' && type.element.library.isDartCore;

  static Culprit _named(DartType type) => type is InvalidType
      ? (type: 'a type the analyzer could not resolve', detail: null)
      : (type: _show(type), detail: null);

  static String _show(DartType type) => '`${type.getDisplayString()}`';
}
