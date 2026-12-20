# Recorded test-event streams

Real `dart test --reporter json` output, with `SHERIFF_REPORT=json`, recorded on 2026-12-18 with
Dart 3.11.5 (test runner 1.34.0) in `examples/cart` at branch `b3-cart` (PR #21). The only edit is
the package root: the absolute path was replaced with `/home/me/cart`, so parse them with that
root.

| File | Command (from `examples/cart`) | Exit |
|---|---|---|
| `failing.jsonl` | `dart test --reporter json properties` | 1 |
| `passing.jsonl` | `dart test --reporter json test/sheriff/passing_test.dart` | 0 |
| `compile_error.jsonl` | `dart test --reporter json test/sheriff/compile_error_test.dart` | 1 |
| `load_error.jsonl` | `dart test --reporter json test/sheriff/load_error_test.dart` | 1 |
| `late.jsonl` | `dart test --reporter json test/sheriff/late_test.dart` (recorded 2026-12-20) | 1 |
| `mixed.jsonl` | `dart test --reporter json test/sheriff/passing_test.dart test/sheriff/compile_error_test.dart properties/codec_test.dart` | 1 |

`failing.jsonl` holds B3's four prepared properties, one failing record each: the counter is
stateful and its `failure.steps` has 12 entries. The suites run at the same time, so their events
interleave.

The three files under `test/sheriff/` were written for the recording:

`passing_test.dart`: two properties that hold, and a plain `test` (no `SHERIFF/1` record, and no
`root_url`, since its first stack frame is in the suite file).

```dart
import 'package:cart/codec.dart';
import 'package:sheriff/sheriff.dart';
import 'package:test/test.dart';

void main() {
  group('encode', () {
    forAll1(
      'the encoded list is as long as the input',
      lists(integers(min: 0, max: 63)),
      (xs) {
        expect(encode(xs), hasLength(xs.length));
      },
      labels: ['xs'],
      settings: const Settings(seed: 0x396),
    );
    property(
      'encoding twice gives the same list',
      (t) {
        final xs = t.draw(lists(integers()), label: 'xs');
        expect(encode(xs), encode(xs));
      },
      settings: const Settings(seed: 0x396),
    );
  });

  test('an empty list encodes to an empty list', () {
    expect(encode(const []), isEmpty);
  });
}
```

`compile_error_test.dart`: a type error, `final int length = encode(xs);` inside a `forAll1`.

`load_error_test.dart`: compiles, but `main` throws while declaring the tests, because
`integers(min: 63, max: 0)` is a misuse sheriff reports at once.

Both errors arrive as an `error` event on the `loading <file>` test, and `dart test` exits with 1,
the same exit code as a failed property.

`late_test.dart`: a `property` that holds but, on its first case, schedules a `StateError` 50 ms
later; a plain `test` that does the same; and a test that waits 200 ms so the errors arrive. The
first two end with `testDone` `success`, then get `error` events ("This test failed after it had
already completed"), and `done` says `success: false`.

## Flutter

`flutter_mixed.jsonl` was recorded with Flutter 3.41.9 in a small Flutter package (`fl_app`,
root replaced with `/home/me/fl_app`) that depends on sheriff by path:

```sh
flutter test --no-pub --reporter json --dart-define=SHERIFF_REPORT=json \
  test/sheriff/a_test.dart test/sheriff/b_test.dart
```

`a_test.dart` holds two `forAll1` properties over `twice(x) => x * 2`: `twice is even` passes, and
`twice is positive` fails at `x = -1`. `b_test.dart` has a type error (`final int y = 'a';`). It
exits 1. Unlike `dart test`, Flutter names suites and loading tests by absolute path, and the
compile error in `b_test.dart` also fails the loading test of `a_test.dart` ("The Dart compiler
exited unexpectedly"), whose properties still run afterwards.
