// Copied into a throwaway Flutter app by tool/flutter_compat.sh (ticket A4,
// spec §5). The script runs this file with SHERIFF_SEED, SHERIFF_RUNS and
// SHERIFF_REPORT set as environment variables, as `--dart-define` values, and
// as both, and reads the seed and case count back from the SHERIFF/1 record
// (spec §2.3, §4.2).
import 'package:flutter_test/flutter_test.dart';
import 'package:sheriff/sheriff.dart';

void main() {
  property('the overrides reach sheriff', (t) {
    final n = t.draw(integers(min: 0, max: 9), label: 'n');
    expect(n, inInclusiveRange(0, 9));
  });
}
