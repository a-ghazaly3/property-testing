// Round-trip pairs (spec §6.3): encode/decode, toJson/fromJson,
// format/parse, compress/decompress, with prefixes and suffixes.

/// Writes each number in base 36, separated by commas.
String encode(List<int> numbers) =>
    numbers.map((n) => n.toRadixString(36)).join(',');

/// Reads what [encode] wrote.
List<int> decode(String text) => text.isEmpty
    ? []
    : text.split(',').map((s) => int.parse(s, radix: 36)).toList();

/// `42%`.
String formatPercent(int percent) => '$percent%';

/// Reads what [formatPercent] wrote.
int parsePercent(String text) => int.parse(text.substring(0, text.length - 1));

/// Run-length encoding over a string.
String compressRuns(String text) => text;

/// Undoes [compressRuns].
String decompressRuns(String text) => text;

/// A point with whole-number coordinates.
class Point {
  const Point(this.x, this.y);

  /// Reads what [toJson] wrote.
  factory Point.fromJson(Map<String, Object?> json) =>
      Point(json['x'] as int, json['y'] as int);

  final int x;
  final int y;

  Map<String, Object?> toJson() => {'x': x, 'y': y};
}

/// A name with no partner: `encodeAll` has no `decodeAll`.
String encodeAll(List<String> parts) => parts.join();
