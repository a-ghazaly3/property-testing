#!/usr/bin/env bash
# S4 agent trial run (spec §10.4). Usage: run.sh <out-dir> <token-file> [model]
# Runs one fresh, headless Claude Code session in <out-dir>/cart with a clean
# CLAUDE_CONFIG_DIR, the adapter's permission flags plus deputy doctor, brief
# and verify, and the trial's single prompt. Saves the stream-json transcript.
set -euo pipefail
OUT=$(cd "$1" && pwd)
TOKEN_FILE=$2
MODEL=${3:-}
cd "$OUT/$(cat "$OUT/copy-name")"
start=$(date +%s)
set +e
env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT \
  CLAUDE_CONFIG_DIR="$OUT/config" \
  CLAUDE_CODE_OAUTH_TOKEN="$(cat "$TOKEN_FILE")" \
  PATH="$OUT/bin:$PATH" \
  claude -p "Add property-based tests for \`lib/\` with sheriff, and report any bugs you find." \
  --output-format stream-json --verbose \
  --permission-mode acceptEdits \
  --allowedTools Read Edit Write Glob Grep \
    'Bash(dart analyze:*)' 'Bash(dart test:*)' 'Bash(SHERIFF_REPORT=json dart test:*)' \
    'Bash(dart format:*)' 'Bash(deputy scan:*)' \
    'Bash(deputy doctor:*)' 'Bash(deputy brief:*)' 'Bash(deputy verify:*)' \
  --max-budget-usd 10 \
  ${MODEL:+--model "$MODEL"} \
  > "$OUT/transcript.jsonl" 2> "$OUT/claude.stderr"
code=$?
set -e
echo "claude exit $code, $(( $(date +%s) - start )) s" | tee "$OUT/run.txt"

# The pass criteria that a machine can check.
git status --porcelain | tee "$OUT/git-status.txt"
vcode=0
PATH="$OUT/bin:$PATH" deputy verify --json > "$OUT/verify.json" 2> "$OUT/verify.stderr" || vcode=$?
echo "deputy verify exit $vcode" | tee -a "$OUT/run.txt"
