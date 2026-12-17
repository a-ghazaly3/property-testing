## 0.1.0-dev

- Renamed from `property_testing_cli` to `deputy`.
- B1: the command structure (`init`, `doctor`, `scan`, `brief`, `generate`,
  `verify`, `approve`, `prove`), `--json` output with a JSON Schema per
  document, coded errors with hints, exit codes, `deputy.yaml` loading and
  validation, and `deputy init`. The other commands fail with
  `command.not_implemented`, and `approve` already refuses to run without a
  terminal.
