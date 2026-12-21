/// Rules every brief carries, in the words of the `sheriff-write-properties`
/// skill's rules, so the generate brief (spec §6.4) and the compile-fix
/// brief (§6.7) say them the same way.
library;

/// Only `test/` may change. The guard undoes the rest (spec §6.6).
const onlyTestRule =
    '- Write only under `test/`. Never touch `lib/` or any other file: '
    'deputy\n  undoes every change outside `test/` and fails the run.';

/// Labels name the values in a failure report.
const labelRule =
    '- Give every draw a label (`t.draw(gen, label: …)`), and pass `labels:` '
    'to\n  every `forAll`.';
