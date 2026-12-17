## 0.1.0-dev

- Renamed from `property_testing_cli` to `deputy`.
- B1: the command structure (`init`, `doctor`, `scan`, `brief`, `generate`,
  `verify`, `approve`, `prove`), `--json` output with a JSON Schema per
  document, coded errors with hints, exit codes, `deputy.yaml` loading and
  validation, and `deputy init`. The other commands fail with
  `command.not_implemented`, and `approve` already refuses to run without a
  terminal.
- B2: `deputy scan <file|dir>...` with `package:analyzer`: public declarations,
  purity with evidence, candidate properties (round-trip, idempotence,
  ordering, equality, commutativity, model-based, invariant) with a reach tag
  (exhaustive-ready, provable, tested-only) and a `why`. Writes
  `.dart_tool/deputy/scan.json` (`deputy.scan/1`, with a JSON Schema). New
  error codes `target.not_found`, `target.not_dart`, `target.no_dart_files`,
  `target.outside_package` and `target.syntax_error`.
