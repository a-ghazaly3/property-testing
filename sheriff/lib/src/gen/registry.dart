import 'dart:typed_data';

import 'binary.dart';
import 'collections.dart';
import 'generator.dart';
import 'misuse.dart';
import 'numbers.dart';
import 'selection.dart';
import 'text.dart';
import 'time.dart';
import 'uri.dart';

/// The generator registered for [T] with [registerGenerator], or else
/// sheriff's default for [T].
///
/// ```dart
/// registerGenerator<Cart>(composite((t) => Cart(
///     t.draw(lists(items, maxLength: 5), label: 'items'))));
///
/// forAll2('a promo never raises the total', generatorFor<Cart>(),
///     generatorFor<Promo>(), (cart, promo) { ... });
/// ```
///
/// The defaults cover `bool`, `int`, `double`, `String`, `BigInt`,
/// `DateTime`, `Duration`, `Uri` and `Uint8List`, each also nullable and,
/// except `Uri` and `Uint8List`, as a `List`. A default is the generator's
/// call with no arguments, such as `integers()` for `int`. An enum has no
/// default: register `enums(E.values)`.
///
/// Throws a misuse error, with the [registerGenerator] call to add, when
/// [T] has neither.
Generator<T> generatorFor<T>() {
  final found = _registered[T] ?? _defaults[T];
  if (found != null) return found as Generator<T>;
  misuse(
    'generatorFor<$T>(): no generator is registered for $T, and sheriff '
        'has no default for it. Register one in main, before the '
        'properties that use it.',
    'registerGenerator<$T>(composite((t) => ...));',
  );
}

/// Makes [generator] the one [generatorFor] returns for [T], in place of
/// any earlier one or sheriff's default.
///
/// Call it in `main`, before declaring the properties that use [T].
void registerGenerator<T>(Generator<T> generator) {
  _registered[T] = generator;
}

final Map<Type, Generator<Object?>> _registered = {};

Type _type<T>() => T;

/// [base] as `T`, `T?` and, when [list] is `true`, `List<T>`.
Map<Type, Generator<Object?>> _forms<T extends Object>(
  Generator<T> base, {
  bool list = true,
}) =>
    {
      T: base,
      _type<T?>(): nullable<T>(base),
      if (list) _type<List<T>>(): lists<T>(base),
    };

final Map<Type, Generator<Object?>> _defaults = {
  ..._forms<bool>(booleans()),
  ..._forms<int>(integers()),
  ..._forms<double>(doubles()),
  ..._forms<String>(strings()),
  ..._forms<BigInt>(bigInts()),
  ..._forms<DateTime>(dateTimes()),
  ..._forms<Duration>(durations()),
  ..._forms<Uri>(uris(), list: false),
  ..._forms<Uint8List>(bytes(), list: false),
};
