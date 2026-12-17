// Likely pure (spec §6.3): reads of final and const top-level variables,
// changes to local variables, and calls to pure helpers.

const taxRate = 20;
final defaultTags = ['new'];

int withTax(int price) => price + price * taxRate ~/ 100;

List<String> tagsFor(String name) => [...defaultTags, name];

int sumOfSquares(List<int> numbers) {
  var sum = 0;
  final squares = <int>[];
  for (final n in numbers) {
    squares.add(_square(n));
    sum += _square(n);
  }
  return sum;
}

int _square(int n) => n * n;
