// generatorFor and registerGenerator (0.2, P5; spec §2.4, D42).
import 'dart:typed_data';

import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

final class Coin {
  const Coin(this.cents);
  final int cents;
}

final class Unregistered {}

enum Side { heads, tails }

void main() {
  test('core types have defaults, also nullable and as lists', () {
    expect(generatorFor<int>().bounds, integers().bounds);
    expect(generatorFor<bool>().bounds, booleans().bounds);
    expect(generatorFor<String>().bounds, strings().bounds);
    expect(generatorFor<List<int>>().example(seed: 1), isA<List<int>>());
    expect(generatorFor<int?>().example(seed: 1), anyOf(isNull, isA<int>()));
    expect(generatorFor<DateTime>().example(seed: 1), isA<DateTime>());
    expect(generatorFor<Uint8List>().example(seed: 1), isA<Uint8List>());
    expect(generatorFor<Uri>().example(seed: 1), isA<Uri>());
  });

  test('a registered generator is returned, in place of any default', () {
    registerGenerator<Coin>(
        integers(min: 1, max: 99).map((cents) => Coin(cents)));
    final coin = generatorFor<Coin>().example(seed: 3);
    expect(coin.cents, inInclusiveRange(1, 99));

    registerGenerator<Side>(enums(Side.values));
    expect(Side.values, contains(generatorFor<Side>().example(seed: 1)));
  });

  test('a type with neither is a misuse error that gives the call to add', () {
    expect(
      generatorFor<Unregistered>,
      throwsA(isA<ArgumentError>().having((e) => e.message, 'message',
          contains('registerGenerator<Unregistered>(composite((t) => ...));'))),
    );
  });

  forAll2('works in forAll, as glados types do', generatorFor<int>(),
      generatorFor<List<bool>>(), (n, flags) {
    expect(n, isA<int>());
    expect(flags, isA<List<bool>>());
  });
}
