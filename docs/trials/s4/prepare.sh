#!/usr/bin/env bash
# S4 agent trial setup (spec §10.4). Usage: prepare.sh <repo> <out-dir> [<package>]
# <package> is a directory holding lib/, pubspec.yaml and analysis_options.yaml
# (no workspace, no sheriff dependency). Without it, the copy is examples/cart.
# Builds, under <out-dir>:
#   export/sheriff  pubspec.yaml, lib/, README.md, CHANGELOG.md, skills/ only
#   bin/deputy      deputy compiled with dart compile exe
#   cart/           fresh git repo: lib/, pubspec.yaml, analysis_options.yaml,
#                   then sheriff (path), deputy init --agent claude --skills
#   config/         empty CLAUDE_CONFIG_DIR for the clean session
set -euo pipefail
REPO=$(cd "$1" && pwd)
OUT=$2
PKG=${3:-}
NAME=$( [ -n "$PKG" ] && basename "$PKG" || echo cart )
rm -rf "$OUT" && mkdir -p "$OUT"/{export,bin,config,"$NAME"}
OUT=$(cd "$OUT" && pwd)
echo "$NAME" > "$OUT/copy-name"

# sheriff export, from the committed tree at HEAD (no untracked files). example/
# ships because the dartdoc points at it with {@example} (A17).
git -C "$REPO" archive HEAD sheriff/pubspec.yaml sheriff/lib sheriff/README.md \
  sheriff/CHANGELOG.md sheriff/skills sheriff/example | tar -x -C "$OUT/export"
sed -i '' '/^resolution: workspace$/d' "$OUT/export/sheriff/pubspec.yaml"
# Its dev_dependencies aren't needed by a path dependent; drop them so the
# export doesn't pull lints/test it can't use anyway.
python3 - "$OUT/export/sheriff/pubspec.yaml" <<'EOF'
import sys, re
p = sys.argv[1]; s = open(p).read()
s = re.sub(r'\ndev_dependencies:\n(?:  .*\n?)*', '\n', s)
open(p, 'w').write(s)
EOF

# deputy, compiled.
(cd "$REPO/deputy" && dart compile exe bin/deputy.dart -o "$OUT/bin/deputy" >/dev/null)

# The copy: lib/, pubspec.yaml without the workspace and the sheriff path
# dependency, analysis_options.yaml. One commit, no history.
if [ -n "$PKG" ]; then
  cp -R "$PKG/lib" "$PKG/pubspec.yaml" "$PKG/analysis_options.yaml" "$OUT/$NAME/"
else
  git -C "$REPO" archive HEAD examples/cart/lib examples/cart/pubspec.yaml \
    examples/cart/analysis_options.yaml | tar -x -C "$OUT"
  mv "$OUT/examples/cart/"* "$OUT/cart/" && rm -rf "$OUT/examples"
fi
python3 - "$OUT/$NAME/pubspec.yaml" <<'EOF'
import sys
p = sys.argv[1]; lines = open(p).read().split('\n'); out = []; skip = False
for l in lines:
    if l == 'resolution: workspace': continue
    if l.startswith('  sheriff:'): skip = True; continue
    if skip and l.startswith('    '): continue
    skip = False; out.append(l)
open(p, 'w').write('\n'.join(out))
EOF
cd "$OUT/$NAME"
git init -q && git add -A && git commit -qm "$NAME" --no-gpg-sign

# sheriff as a path dev-dependency on the export, then deputy init.
dart pub add "dev:sheriff:{\"path\":\"$OUT/export/sheriff\"}" >/dev/null
PATH="$OUT/bin:$PATH" deputy init --agent claude --skills >&2
git add -A && git commit -qm "setup: sheriff, deputy init --skills" --no-gpg-sign

echo "ready: $OUT/$NAME"
