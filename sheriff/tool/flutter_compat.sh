#!/usr/bin/env bash
# The Flutter dependency smoke test (ticket A4, spec §5's flutter-compat job).
#
# Creates a throwaway Flutter app, adds this checkout's sheriff as a path
# dev-dependency, copies in the tests from tool/flutter_compat/, and runs them
# under `flutter test`. It checks that:
#
# - sheriff resolves next to flutter_test, which pins test_api (R3, D20);
# - passing properties, forAll, stateful, a widget test and checkProperty in
#   a widget test pass, and print nothing from sheriff;
# - failing properties, checkProperty in testWidgets included, fail with a
#   shrunk report and a reproduce string;
# - SHERIFF_SEED, SHERIFF_RUNS and SHERIFF_REPORT reach sheriff both as
#   environment variables and as --dart-define values, and the environment
#   variable wins when both are set (spec §2.3; R8).
#
# Usage, from anywhere, with `flutter` on PATH (CI uses Flutter 3.41.9):
#
#     sheriff/tool/flutter_compat.sh [work-dir]
#
# The app goes in [work-dir], or a new temporary directory. Prints a line per
# check to stderr and exits 0 when every check holds. Otherwise it prints the
# failing check with the `flutter test` output and exits 1.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
sheriff="$(dirname "$here")"
if [[ $# -ge 1 ]]; then
  work="$1"
else
  # Only a directory this script made is deleted afterwards.
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
fi
app="$work/sheriff_compat"
out="$work/out.txt"
mkdir -p "$work"

log() { echo "flutter_compat: $*" >&2; }
fail() {
  log "FAILED: $*"
  if [[ -f "$out" ]]; then
    echo "----- flutter test output -----" >&2
    cat "$out" >&2
  fi
  exit 1
}

# Runs `flutter test` in the app with the given arguments, writes its output to
# $out, and sets $status to its exit code. Callers name the reporter: on CI,
# `flutter test` otherwise picks its GitHub reporter, which prints differently.
run_test() {
  set +e
  (cd "$app" && flutter test "$@") >"$out" 2>&1
  status=$?
  set -e
}

expect_status() {
  [[ "$status" == "$1" ]] || fail "$2: flutter test exited $status, expected $1"
}

expect_output() {
  grep -qF -- "$1" "$out" || fail "$2: output lacks: $1"
}

# A whole line, so `x = 100` doesn't also match `x = 1000`.
expect_line() {
  grep -qxF -- "$1" "$out" || fail "$2: output lacks the line: $1"
}

expect_no_output() {
  if grep -qF -- "$1" "$out"; then fail "$2: output has: $1"; fi
}

flutter --version >&2

log "creating a throwaway app in $app"
rm -rf "$app"
flutter create --empty --no-pub --project-name sheriff_compat \
  --platforms android,ios "$app" >/dev/null
# A path dependency on a workspace member resolves from outside the workspace:
# pub ignores `resolution: workspace` in a dependency, so no copy is needed.
(cd "$app" && flutter pub add "dev:sheriff:{\"path\":\"$sheriff\"}") >"$out" 2>&1 ||
  fail "sheriff doesn't resolve next to flutter_test (R3)"
(cd "$app" && flutter pub deps --style=list) >"$out" 2>&1
grep -E '^- (test_api|matcher|meta) ' "$out" | sed 's/^/flutter_compat: resolved /' >&2
mkdir -p "$app/test"
cp "$here"/flutter_compat/*_test.dart "$app/test/"

log "passing properties, forAll, stateful and a widget test"
run_test --reporter expanded test/passing_test.dart
expect_status 0 "passing tests"
expect_output "All tests passed!" "passing tests"
expect_no_output "SHERIFF/1" "passing tests"
expect_no_output "Falsified" "passing tests"

log "failing properties report a shrunk case and a reproduce string"
run_test --reporter expanded test/failing_test.dart
expect_status 1 "failing tests"
expect_output "Some tests failed." "failing tests"
expect_line "    x = 100" "forAll1 shrink"
expect_output "Reproduce: add reproduce: 'sheriff1:" "forAll1 reproduce string"
expect_output "to forAll1('every int is below 100')" "forAll1 reproduce string"
expect_line "    12. reset()" "stateful shrink"
expect_line "    invariant 'value matches model' failed after step 12" \
  "stateful shrink"
expect_output "to stateful('counter with a buggy reset')" \
  "stateful reproduce string"
# Flutter's exception printer doesn't indent the report as the expanded
# reporter does.
expect_line "  word = aaaaaaaaaa" "checkProperty in testWidgets shrink"
expect_output "checkProperty('words fit in nine characters')" \
  "checkProperty reproduce string"

# The record's JSON sits inside the reporter's JSON, so its quotes are escaped.
log "--dart-define reaches sheriff, read through --reporter json as deputy does"
run_test --reporter json \
  --dart-define=SHERIFF_SEED=1a2b3c4d \
  --dart-define=SHERIFF_RUNS=7 \
  --dart-define=SHERIFF_REPORT=json \
  test/overrides_test.dart
expect_status 0 "--dart-define"
expect_output '"type":"print"' "--dart-define"
expect_output 'SHERIFF/1 {' "--dart-define: SHERIFF_REPORT"
expect_output '\"seed\":\"1a2b3c4d\"' "--dart-define: SHERIFF_SEED"
expect_output '\"cases\":7,' "--dart-define: SHERIFF_RUNS"
expect_output '\"platform\":\"vm\"' "--dart-define"

log "environment variables reach sheriff"
SHERIFF_SEED=0badc0de SHERIFF_RUNS=9 SHERIFF_REPORT=json \
  run_test --reporter expanded test/overrides_test.dart
expect_status 0 "environment variables"
expect_output 'SHERIFF/1 {' "environment variables: SHERIFF_REPORT"
expect_output '"seed":"0badc0de"' "environment variables: SHERIFF_SEED"
expect_output '"cases":9,' "environment variables: SHERIFF_RUNS"

log "an environment variable wins over a --dart-define of the same name"
SHERIFF_SEED=0badc0de SHERIFF_REPORT=json \
  run_test --reporter expanded --dart-define=SHERIFF_SEED=1a2b3c4d \
  test/overrides_test.dart
expect_status 0 "both set"
expect_output '"seed":"0badc0de"' "both set"
expect_no_output '1a2b3c4d' "both set"

log "all checks passed"
