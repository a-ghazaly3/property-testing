import 'dart:typed_data';

import '../core/case.dart';
import '../core/test_case.dart';
import 'generator.dart';
import 'sizing.dart';

/// A generator of byte arrays of [minLength] to [maxLength] bytes.
///
/// Each byte is drawn from 0 to 255, favouring 0, 1, 254 and 255. A
/// missing [maxLength] means no limit. Random cases start short and grow
/// longer as the run goes on, as `lists` do.
///
/// - **Shrinks toward** shorter arrays, then zero bytes.
/// - **Bounds** read like `bytes up to 16`.
///
/// ```dart
/// final payload = t.draw(bytes(maxLength: 64), label: 'payload');
/// ```
///
/// Throws an [ArgumentError] when [minLength] is negative or greater than
/// [maxLength].
Generator<Uint8List> bytes({int minLength = 0, int? maxLength}) {
  checkLength(
    name: 'bytes',
    minLength: minLength,
    maxLength: maxLength,
    nonNegativeFix: 'bytes(minLength: 0)',
    swappedFix: maxLength == null
        ? 'bytes(minLength: 0)'
        : 'bytes(minLength: $maxLength, maxLength: $minLength)',
  );
  return _Bytes(minLength, maxLength);
}

final class _Bytes extends Generator<Uint8List> {
  const _Bytes(this._minLength, this._maxLength);

  final int _minLength;
  final int? _maxLength;

  @override
  Uint8List generate(TestCase t) {
    final c = ConcreteTestCase.of(t);
    if (_maxLength == null) c.noteUnboundedDraw('give `maxLength`');
    final out = <int>[];
    while (drawAnother(
      c,
      length: out.length,
      minLength: _minLength,
      maxLength: _maxLength,
    )) {
      out.add(c.drawInteger(min: 0, max: 255));
    }
    return Uint8List.fromList(out);
  }

  @override
  String get bounds => lengthBounds('bytes', _minLength, _maxLength);
}
