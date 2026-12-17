// Provable but not exhaustive-ready (spec §6.3): pure, synchronous, and in
// design §8.5's subset, with a type that can't be enumerated (BigInt, Map).

BigInt square(BigInt n) => n * n;

int total(Map<String, int> prices) =>
    prices.values.fold(0, (sum, price) => sum + price);

/// A recursive list of ints: fine in a proof, not enumerable.
class Node {
  const Node(this.value, this.next);

  final int value;
  final Node? next;
}

int length(Node? node) => node == null ? 0 : 1 + length(node.next);
