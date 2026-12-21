/// A line diff of [before] and [after], in the style of a unified diff
/// without hunk headers: each line starts with `' '` (in both), `'-'` (only
/// in [before]) or `'+'` (only in [after]).
///
/// It finds the longest common subsequence of lines, which is quadratic,
/// and fine for one property's source.
List<String> lineDiff(String before, String after) {
  final a = before.isEmpty ? const <String>[] : before.split('\n');
  final b = after.isEmpty ? const <String>[] : after.split('\n');
  // lcs[i][j]: the longest common subsequence of a[i..] and b[j..].
  final lcs = List.generate(a.length + 1, (_) => List.filled(b.length + 1, 0));
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      lcs[i][j] = a[i] == b[j]
          ? lcs[i + 1][j + 1] + 1
          : (lcs[i + 1][j] >= lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  final lines = <String>[];
  var i = 0;
  var j = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      lines.add(' ${a[i]}');
      i++;
      j++;
    } else if (lcs[i + 1][j] >= lcs[i][j + 1]) {
      lines.add('-${a[i++]}');
    } else {
      lines.add('+${b[j++]}');
    }
  }
  while (i < a.length) {
    lines.add('-${a[i++]}');
  }
  while (j < b.length) {
    lines.add('+${b[j++]}');
  }
  return lines;
}
