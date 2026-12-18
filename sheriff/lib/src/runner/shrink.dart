import '../core/case.dart';
import '../core/choice.dart';

/// One replay of a shrink candidate that failed the same way (spec §3.3).
final class ShrinkReplay {
  /// The case that failed, its error, and that error's stack.
  ShrinkReplay(this.case_, this.error, this.stack);

  /// The replayed case, finished, with the choices it actually recorded.
  final ConcreteTestCase case_;

  /// The error the body threw.
  final Object error;

  /// [error]'s stack.
  final StackTrace stack;
}

/// The simplest interesting case found, and how many candidates were kept.
final class ShrunkCase {
  /// A shrink result. [shrinks] is 0 when nothing simpler still failed.
  ShrunkCase({
    required this.choices,
    required this.shrinks,
    required this.error,
    required this.stack,
    required this.drawnCase,
  });

  /// The choices to replay for the report.
  final List<Choice<Object>> choices;

  /// How many simpler candidates were accepted (spec §3.5).
  final int shrinks;

  /// The error from the simplest accepted case.
  final Object error;

  /// [error]'s stack.
  final StackTrace stack;

  /// The case that drew [choices], used for the labelled values.
  final ConcreteTestCase drawnCase;
}

/// Shrinks [initial] until a round accepts nothing, or [maxShrinks] candidates
/// have been kept (spec §3.5).
///
/// [replay] runs the body on a candidate and returns it when the case fails
/// with the same exception type as the original. It returns null otherwise.
/// A candidate is kept only when the choices the replay records are smaller
/// in shortlex order.
Future<ShrunkCase> shrinkCase({
  required ConcreteTestCase initial,
  required Object error,
  required StackTrace stack,
  required int maxShrinks,
  required Future<ShrinkReplay?> Function(List<Choice<Object>> choices) replay,
}) async {
  final state = _Shrink(
    choices: initial.choices.toList(),
    spans: initial.spans.toList(),
    error: error,
    stack: stack,
    drawnCase: initial,
    maxShrinks: maxShrinks,
    replay: replay,
  );
  if (maxShrinks > 0) {
    while (state.shrinks < maxShrinks) {
      final before = state.shrinks;
      await state.deleteSpans();
      await state.deleteChunks();
      await state.zeroSpans();
      await state.minimiseIntegers();
      await state.simplifyFloats();
      await state.reorder();
      await state.redistribute();
      await state.deleteRedistributing();
      if (state.shrinks == before) break;
    }
  }
  return ShrunkCase(
    choices: state.choices,
    shrinks: state.shrinks,
    error: state.error,
    stack: state.stack,
    drawnCase: state.drawnCase,
  );
}

final class _Shrink {
  _Shrink({
    required this.choices,
    required this.spans,
    required this.error,
    required this.stack,
    required this.drawnCase,
    required this.maxShrinks,
    required this.replay,
  });

  List<Choice<Object>> choices;
  List<Span> spans;
  Object error;
  StackTrace stack;
  ConcreteTestCase drawnCase;
  final int maxShrinks;
  final Future<ShrinkReplay?> Function(List<Choice<Object>> choices) replay;
  int shrinks = 0;

  bool get _budget => shrinks < maxShrinks;

  Future<bool> _accept(List<Choice<Object>> candidate) async {
    if (!_budget) return false;
    if (compareShortlex(candidate, choices) >= 0) return false;
    final replayed = await replay(candidate);
    if (replayed == null) return false;
    final recorded = replayed.case_.choices.toList();
    if (compareShortlex(recorded, choices) >= 0) return false;
    choices = recorded;
    spans = replayed.case_.spans.toList();
    error = replayed.error;
    stack = replayed.stack;
    drawnCase = replayed.case_;
    shrinks++;
    return true;
  }

  Future<void> deleteSpans() async {
    while (_budget) {
      final ordered = [...spans]..sort((a, b) {
          final byLength = b.length.compareTo(a.length);
          return byLength != 0 ? byLength : a.start.compareTo(b.start);
        });
      var accepted = false;
      for (final span in ordered) {
        if (span.length == 0 || span.end > choices.length) continue;
        if (await _accept(_without(span.start, span.end))) {
          accepted = true;
          break;
        }
      }
      if (!accepted) return;
    }
  }

  Future<void> deleteChunks() async {
    for (final size in const [8, 4, 2, 1]) {
      var index = 0;
      while (_budget && index + size <= choices.length) {
        if (await _accept(_without(index, index + size))) {
          index = 0;
        } else {
          index++;
        }
      }
    }
  }

  Future<void> zeroSpans() async {
    while (_budget) {
      final ordered = [...spans]..sort((a, b) {
          final byLength = b.length.compareTo(a.length);
          return byLength != 0 ? byLength : a.start.compareTo(b.start);
        });
      var accepted = false;
      for (final span in ordered) {
        if (span.length == 0 || span.end > choices.length) continue;
        final next = [...choices];
        var changed = false;
        for (var i = span.start; i < span.end; i++) {
          final choice = next[i];
          if (choice.forced || choice.isSimplest) continue;
          next[i] = choice.withValue(choice.simplest);
          changed = true;
        }
        if (changed && await _accept(next)) {
          accepted = true;
          break;
        }
      }
      if (!accepted) return;
    }
  }

  Future<void> minimiseIntegers() async {
    var index = 0;
    while (_budget && index < choices.length) {
      final choice = choices[index];
      if (choice is! IntegerChoice || choice.forced || choice.isSimplest) {
        index++;
        continue;
      }
      if (await _searchInteger(index, choice)) {
        index = 0;
      } else {
        index++;
      }
    }
  }

  Future<bool> _searchInteger(int index, IntegerChoice choice) async {
    var best = choice.value;
    var other = choice.simplest;
    var accepted = false;
    if (await _replace(index, choice.withValue(other))) {
      accepted = true;
      final now = choices.elementAtOrNull(index);
      if (now is! IntegerChoice) return true;
      best = now.value;
    }
    while (_budget && _moreThanOneApart(best, other)) {
      final mid = _between(other, best);
      if (mid == best || mid == other) break;
      final current = choices.elementAtOrNull(index);
      if (current is! IntegerChoice) return accepted;
      if (await _replace(index, current.withValue(mid))) {
        accepted = true;
        final now = choices.elementAtOrNull(index);
        if (now is! IntegerChoice) return true;
        best = now.value;
      } else {
        other = mid;
      }
    }
    return accepted;
  }

  Future<void> simplifyFloats() async {
    var index = 0;
    while (_budget && index < choices.length) {
      final choice = choices[index];
      if (choice is! FloatChoice || choice.forced) {
        index++;
        continue;
      }
      if (await _simplifyFloat(index, choice)) {
        index = 0;
      } else {
        index++;
      }
    }
  }

  Future<bool> _simplifyFloat(int index, FloatChoice choice) async {
    var accepted = false;
    Future<void> propose(double value) async {
      if (!_budget || value.isNaN && choice.value.isNaN) return;
      final current = choices.elementAtOrNull(index);
      if (current is! FloatChoice || current.forced) return;
      if (await _replace(index, current.withValue(value))) accepted = true;
    }

    await propose(choice.simplest);
    final value = choice.value;
    if (!value.isNaN && !value.isInfinite) {
      await propose(value.truncateToDouble());
      var halved = value;
      for (var step = 0; step < 16 && _budget && halved != 0; step++) {
        halved /= 2;
        await propose(halved);
        if (!halved.isNaN && !halved.isInfinite) {
          await propose(halved.truncateToDouble());
        }
      }
    }
    return accepted;
  }

  Future<void> reorder() async {
    var changed = true;
    while (changed && _budget) {
      changed = false;
      final ordered = [...spans]..sort((a, b) => a.start.compareTo(b.start));
      for (var i = 0; i < ordered.length && !changed;) {
        var j = i + 1;
        while (j < ordered.length &&
            ordered[j].label == ordered[i].label &&
            ordered[j].depth == ordered[i].depth &&
            ordered[j].start == ordered[j - 1].end &&
            ordered[j].end <= choices.length) {
          j++;
        }
        final run = ordered.sublist(i, j);
        if (run.length >= 2 && run.first.end <= choices.length) {
          final blocks = [
            for (final span in run) choices.sublist(span.start, span.end),
          ];
          final sorted = [...blocks]..sort(compareShortlex);
          if (_blocksDiffer(blocks, sorted)) {
            final next = [...choices];
            var at = run.first.start;
            for (final block in sorted) {
              for (final choice in block) {
                if (at >= next.length) break;
                next[at++] = choice;
              }
            }
            if (await _accept(next)) changed = true;
          }
        }
        i = j;
      }
    }
  }

  Future<void> redistribute() async {
    var changed = true;
    while (changed && _budget) {
      changed = false;
      final indexes = <int>[
        for (var i = 0; i < choices.length; i++)
          if (choices[i] is IntegerChoice && !choices[i].forced) i,
      ];
      for (var p = 0; p < indexes.length && !changed; p++) {
        for (var q = p + 1;
            q < indexes.length && indexes[q] - indexes[p] <= 4 && !changed;
            q++) {
          if (await _move(indexes[p], indexes[q])) changed = true;
        }
      }
      // Integers with the same label hold the same kind of value, such as
      // the arguments of one action in different steps, however far apart
      // they are. Move as much as fits from each one into the next.
      final labels = _labels();
      for (var p = 0; p < indexes.length && !changed; p++) {
        final i = indexes[p];
        final left = choices[i] as IntegerChoice;
        if (left.isSimplest || labels[i] == null) continue;
        final toward = left.value > left.simplest ? -1 : 1;
        for (var q = p + 1; q < indexes.length; q++) {
          final j = indexes[q];
          if (labels[j] != labels[i]) continue;
          final right = choices[j] as IntegerChoice;
          final room =
              _room(right, -toward * (left.value - left.simplest).abs());
          if (room == 0) continue;
          final next = [...choices];
          next[i] = left.withValue(left.value - room);
          next[j] = right.withValue(right.value + room);
          if (await _accept(next)) changed = true;
          break;
        }
      }
    }
  }

  /// Deletes spans, largest first, moving the value of each integer in the
  /// span onto the nearest integers outside it that have the same label, so
  /// the sum of that label's integers stays the same. A span is also tried
  /// with the unforced boolean just before it, such as a collection's
  /// "continue?" choice.
  ///
  /// Plain deletion can't shorten a case whose failure needs a total: once
  /// every value is at its bound, removing one drops the total. This keeps
  /// the total while removing the span.
  Future<void> deleteRedistributing() async {
    while (_budget) {
      final labels = _labels();
      final ordered = [...spans]..sort((a, b) {
          final byLength = b.length.compareTo(a.length);
          return byLength != 0 ? byLength : a.start.compareTo(b.start);
        });
      var accepted = false;
      for (final span in ordered) {
        if (span.length == 0 || span.end > choices.length) continue;
        // A collection draws a "continue?" boolean before each element,
        // outside the element's span, so also try deleting that with it.
        final before = span.start - 1;
        final starts = [
          span.start,
          if (before >= 0 &&
              choices[before] is BooleanChoice &&
              !choices[before].forced)
            before,
        ];
        for (final start in starts) {
          final candidate = _withoutMoving(start, span.end, labels);
          if (candidate != null && await _accept(candidate)) {
            accepted = true;
            break;
          }
        }
        if (accepted) break;
      }
      if (!accepted) return;
    }
  }

  /// [choices] without `start..end`, with the value of each integer in that
  /// range added to the nearest same-label integers outside it, or `null`
  /// when there's nothing to move or a value doesn't fit.
  List<Choice<Object>>? _withoutMoving(
    int start,
    int end,
    List<String?> labels,
  ) {
    final next = [...choices];
    var moved = false;
    for (var i = start; i < end; i++) {
      final source = choices[i];
      final label = labels[i];
      if (source is! IntegerChoice ||
          source.forced ||
          label == null ||
          source.value == 0) {
        continue;
      }
      var amount = source.value;
      // Walk outward from the deleted range, nearest first, later first on
      // a tie.
      var before = start - 1;
      var after = end;
      while (amount != 0 && (before >= 0 || after < next.length)) {
        final int j;
        if (after < next.length &&
            (before < 0 || after - end + 1 <= start - before)) {
          j = after++;
        } else {
          j = before--;
        }
        final target = next[j];
        if (labels[j] != label || target is! IntegerChoice || target.forced) {
          continue;
        }
        final room = _room(target, amount);
        if (room == 0) continue;
        next[j] = target.withValue(target.value + room);
        amount -= room;
      }
      if (amount != 0) return null;
      moved = true;
    }
    if (!moved) return null;
    return [...next.sublist(0, start), ...next.sublist(end)];
  }

  /// The label of the innermost span holding each choice, or `null` for a
  /// choice outside every span.
  List<String?> _labels() {
    final labels = List<String?>.filled(choices.length, null);
    // spans is in pre-order, so an inner span overwrites its parent.
    for (final span in spans) {
      if (!span.isClosed) continue;
      final end = span.end < labels.length ? span.end : labels.length;
      for (var i = span.start; i < end; i++) {
        labels[i] = span.label;
      }
    }
    return labels;
  }

  Future<bool> _move(int i, int j) async {
    final left = choices.elementAtOrNull(i);
    final right = choices.elementAtOrNull(j);
    if (left is! IntegerChoice || right is! IntegerChoice) return false;
    if (!_sumIsExact(left.value, right.value)) return false;
    final sum = left.value + right.value;

    Future<bool> propose(int newLeft, int newRight) async {
      if (newLeft + newRight != sum) return false;
      if (!left.permits(newLeft) || !right.permits(newRight)) return false;
      final next = [...choices];
      if (i >= next.length || j >= next.length) return false;
      next[i] = left.withValue(newLeft);
      next[j] = right.withValue(newRight);
      return _accept(next);
    }

    if (await propose(left.simplest, sum - left.simplest)) return true;
    if (await propose(sum - right.simplest, right.simplest)) return true;
    final mid = left.value + (left.simplest - left.value) ~/ 2;
    if (mid != left.value && await propose(mid, sum - mid)) return true;
    return false;
  }

  Future<bool> _replace(int index, Choice<Object> choice) async {
    if (index < 0 || index >= choices.length) return false;
    final next = [...choices];
    next[index] = choice;
    return _accept(next);
  }

  List<Choice<Object>> _without(int start, int end) => [
        ...choices.sublist(0, start),
        ...choices.sublist(end),
      ];
}

bool _blocksDiffer(
  List<List<Choice<Object>>> blocks,
  List<List<Choice<Object>>> sorted,
) {
  for (var i = 0; i < blocks.length; i++) {
    if (compareShortlex(blocks[i], sorted[i]) != 0) return true;
  }
  return false;
}

/// How much of [amount] [target] can take while staying in its range: all
/// of it, part of it, or 0. The result has [amount]'s sign.
int _room(IntegerChoice target, int amount) {
  if (amount == 0) return 0;
  final value = target.value;
  if (_sumIsExact(value, amount) && target.permits(value + amount)) {
    return amount;
  }
  // Only part fits, so the distance to the bound is smaller than amount and
  // can't overflow.
  final room = (amount > 0 ? target.upper : target.lower) - value;
  return amount > 0 ? (room > 0 ? room : 0) : (room < 0 ? room : 0);
}

bool _sumIsExact(int a, int b) {
  final sum = a + b;
  return sum - a == b && sum - b == a;
}

/// Whether [a] and [b] are more than 1 apart.
///
/// `(a - b).abs()` overflows when the two have opposite signs and a large gap,
/// such as the smallest `int` and 0, so that case doesn't subtract. Values of
/// the same sign subtract without overflow.
bool _moreThanOneApart(int a, int b) {
  if ((a < 0) == (b < 0)) return (a - b).abs() > 1;
  // Opposite signs: the gap is at least 1, and exactly 1 only for -1 and 0.
  return !(a == -1 && b == 0 || a == 0 && b == -1);
}

/// A value between [from] and [to], rounded toward [from], without overflow.
///
/// Values of opposite sign add without overflow, and values of the same sign
/// subtract without it.
int _between(int from, int to) {
  if ((from < 0) == (to < 0)) return from + (to - from) ~/ 2;
  return (from + to) ~/ 2;
}
