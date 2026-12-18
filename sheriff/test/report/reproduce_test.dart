import 'dart:convert';
import 'dart:typed_data';

import 'package:sheriff/src/core/choice.dart';
import 'package:sheriff/src/report/reproduce.dart';
import 'package:test/test.dart';

void main() {
  test('small choices encode to fixed sheriff1 strings', () {
    expect(encodeReproduce(const []), 'sheriff1:');
    expect(encodeReproduce([const IntegerChoice(0)]), 'sheriff1:AAA');
    expect(encodeReproduce([const IntegerChoice(1)]), 'sheriff1:AAI');
    expect(encodeReproduce([const IntegerChoice(-1)]), 'sheriff1:AAE');
    expect(encodeReproduce([const BooleanChoice(false)]), 'sheriff1:AQ');
    expect(encodeReproduce([const BooleanChoice(true)]), 'sheriff1:Ag');
    expect(decodeReproduce('sheriff1:'), isEmpty);
    expect(_values(decodeReproduce('sheriff1:AAA')), [0]);
    expect(_values(decodeReproduce('sheriff1:AAI')), [1]);
    expect(_values(decodeReproduce('sheriff1:AAE')), [-1]);
    expect(_values(decodeReproduce('sheriff1:AQ')), [false]);
    expect(_values(decodeReproduce('sheriff1:Ag')), [true]);
  });

  test('constraints and forcing are not stored', () {
    expect(
      encodeReproduce([const IntegerChoice(3, min: 0, max: 10)]),
      encodeReproduce([const IntegerChoice(3, min: 1, max: 4)]),
    );
    expect(
      encodeReproduce([const BooleanChoice(true, forced: true)]),
      encodeReproduce([const BooleanChoice(true)]),
    );
  });

  test('encode then decode keeps kinds and values', () {
    final choices = <Choice<Object>>[
      const IntegerChoice(0),
      const IntegerChoice(1),
      const IntegerChoice(-1),
      IntegerChoice(maxDrawableInt),
      IntegerChoice(minDrawableInt),
      const IntegerChoice(127),
      const IntegerChoice(128),
      const IntegerChoice(255),
      const IntegerChoice(256),
      const BooleanChoice(false),
      const BooleanChoice(true),
      const FloatChoice(0.0, allowNaN: true, allowInfinity: true),
      const FloatChoice(-0.0, allowNaN: true, allowInfinity: true),
      const FloatChoice(1.5, allowNaN: true, allowInfinity: true),
      const FloatChoice(double.infinity, allowNaN: true, allowInfinity: true),
      const FloatChoice(
        double.negativeInfinity,
        allowNaN: true,
        allowInfinity: true,
      ),
      const FloatChoice(double.nan, allowNaN: true, allowInfinity: true),
      const FloatChoice(double.maxFinite, allowNaN: true, allowInfinity: true),
      const FloatChoice(
        double.minPositive,
        allowNaN: true,
        allowInfinity: true,
      ),
    ];

    final decoded = decodeReproduce(encodeReproduce(choices));
    expect(decoded, hasLength(choices.length));
    for (var i = 0; i < choices.length; i++) {
      _expectSameValue(decoded[i], choices[i]);
    }
    expect(encodeReproduce(decoded), encodeReproduce(choices));
  });

  test('a string that is not sheriff1 names a string that is', () {
    expect(
      () => decodeReproduce('nope'),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          contains("reproduce: 'sheriff1:AA'"),
        ),
      ),
    );
    expect(() => decodeReproduce('sheriff1:!!!'), throwsArgumentError);
    final truncated = base64Url.encode(Uint8List.fromList([3, 1, 2, 3]));
    expect(
      () => decodeReproduce('sheriff1:${truncated.replaceAll('=', '')}'),
      throwsArgumentError,
    );
  });
}

List<Object> _values(List<Choice<Object>> choices) => [
      for (final choice in choices) choice.value,
    ];

void _expectSameValue(Choice<Object> actual, Choice<Object> expected) {
  expect(actual.kind, expected.kind);
  final value = expected.value;
  if (value is double && value.isNaN) {
    expect((actual.value as double).isNaN, isTrue);
    return;
  }
  if (value is double && value == 0 && value.isNegative) {
    final got = actual.value as double;
    expect(got, 0);
    expect(got.isNegative, isTrue);
    return;
  }
  expect(actual.value, expected.value);
}
