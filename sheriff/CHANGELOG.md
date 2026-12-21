## 0.1.0-dev

- Renamed from `property_testing` to `sheriff`.
- The engine: generators with edge bias, `property` and `forAll1`–`forAll4`,
  shrinking, reproduce strings, `SHERIFF/1` records, and the filter and too-large
  health checks.
- Stateful testing: `stateful`, `Behaviour`, `Harness`, `action`, `Action`,
  `Invariant`, `Pool` and `Settings.maxSteps`, on the same runner, reproduce
  strings, records and shrinker as `property`.
- The shrinker deletes a span while keeping the sum of each label's integers, and
  moves value between integers with the same label, so failures that need a total
  shrink to the fewest steps or elements.
- Only what works is exported (D33). `law1`–`law4`, the top-level `assume`,
  `Exhaustive`, `exhaustive:` on `stateful`, `Phase.exhaust`, and `note`,
  `collect`, `classify` and `cover` on `TestCase` join the exports with the tickets
  that build them.
- Agent skills in `skills/`: `sheriff-write-properties`, with the API sheet and
  the pattern catalogue in its `references/`, and `sheriff-use-deputy`. Every
  Dart block in the references runs as a test.
