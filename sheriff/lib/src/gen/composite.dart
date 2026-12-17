import '../core/test_case.dart';
import 'generator.dart';

/// A custom generator: [body] draws the parts through its [TestCase] and
/// builds the value from them.
///
/// This is how to write a generator of your own types. Every draw inside
/// [body] is recorded, so the value shrinks part by part, and it's
/// exhaustible when every draw inside is bounded. Label the inner draws:
/// the labels show up in the failure report.
///
/// ```dart
/// Generator<Item> items({int maxQty = 5}) => composite((t) => Item(
///       price: t.draw(sampled([0, 1, 5, 99]), label: 'price'),
///       qty: t.draw(integers(min: 1, max: maxQty), label: 'qty'),
///     ));
/// ```
Generator<T> composite<T>(T Function(TestCase t) body) => _Composite(body);

final class _Composite<T> extends Generator<T> {
  _Composite(this._body);

  final T Function(TestCase t) _body;

  @override
  T generate(TestCase t) => _body(t);

  @override
  String get bounds => 'composite';
}
