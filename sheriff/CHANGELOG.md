## 0.1.0-dev

- Renamed from `property_testing` to `sheriff`.
- The engine: generators with edge bias, `property` and `forAll1`–`forAll4`,
  shrinking, reproduce strings, `SHERIFF/1` records, and the filter and too-large
  health checks.
- Only what works is exported (D33). `law1`–`law4`, the top-level `assume`,
  `Exhaustive`, the stateful API, `Settings.maxSteps`, `Phase.exhaust`, and `note`,
  `collect`, `classify` and `cover` on `TestCase` join the exports with the tickets
  that build them.
