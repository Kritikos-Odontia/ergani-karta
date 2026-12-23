#!/usr/bin/env bash
# SPDX-License-Identifier: EUPL-1.2
# Unit tests for packaging/mac/sign-mac-release.sh (stub signer, no secret, no network).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd -P)"
SCRIPT="$HERE/sign-mac-release.sh"

pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '  PASS: %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf '  FAIL: %s\n' "$*" >&2; }
assert_fails() {
  local desc=$1; shift
  if "$@" >/dev/null 2>&1; then bad "$desc (expected non-zero)"; else ok "$desc"; fi
}

tmp="$(mktemp -d "${TMPDIR:-/tmp}/ergani-sign-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

bash -n "$SCRIPT" && ok "bash -n clean" || bad "bash -n failed"
assert_fails "refuses relative path" "$SCRIPT" relative.zip

stub="$tmp/stub-sign-mac.sh"
calls="$tmp/calls.log"
cat > "$stub" <<EOF
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "\$*" >> "$calls"
if [ "\$1" = notarize ]; then
  # as the real signer (atlas apple-sign): Apple takes an archive by its .zip name only
  case "\$2" in *.zip) ;; *) echo 'ZIP archive must end in .zip; refused' >&2; exit 20 ;; esac
  [ ! -e "$tmp/refuse" ] || exit 1
fi
if [ "\$1" = sign ]; then
  target="\${@: -1}"
  if [ -f "\$target" ]; then
    printf 'SIGNED' >> "\$target"
  fi
fi
EOF
chmod +x "$stub"

# Build a fixture ZIP containing «Κάρτα Εργασίας.app» (UTF-8 name)
app="$tmp/src/Κάρτα Εργασίας.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
printf 'STUBBIN' > "$app/Contents/MacOS/karta"
chmod 755 "$app/Contents/MacOS/karta"
printf 'UPSTREAM_NODE_BINARY' > "$app/Contents/Resources/node"
chmod 755 "$app/Contents/Resources/node"
printf '<plist/>' > "$app/Contents/Info.plist"
zipf="$tmp/karta-ergasias-0.1.5-mac-arm64.zip"
python3 - "$tmp/src" "$zipf" <<'PY'
import os, sys, zipfile
root, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as zf:
    for cur, _, files in os.walk(root):
        for name in files:
            full = os.path.join(cur, name)
            zf.write(full, os.path.relpath(full, root))
PY

: > "$calls"
ODONTIA_SIGN_MAC="$stub" "$SCRIPT" "$zipf" >/dev/null
grep -q '^sign --identifier ergani-karta .*/Contents/MacOS/karta$' "$calls" \
  && ok "signs Contents/MacOS/karta with ergani-karta identifier" || bad "missing karta sign call"
grep -q '^sign --exclude Contents/Resources/node .*Κάρτα Εργασίας\.app$' "$calls" \
  && ok "signs outer .app excluding Contents/Resources/node" || bad "missing outer .app sign call"
grep -q '^notarize ' "$calls" && ok "submits archive for notarization" || bad "missing notarize call"
grep -q '^staple .*Κάρτα Εργασίας\.app$' "$calls" && ok "staples ticket onto .app" || bad "missing staple call"

# Verify repacked ZIP preserves exact UTF-8 .app name, signed stub, and untouched node binary
python3 - "$zipf" <<'PY' && ok "repacked ZIP has UTF-8 .app, signed stub, untouched node" || bad "repacked ZIP check failed"
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as zf:
    names = set(zf.namelist())
    assert 'Κάρτα Εργασίας.app/Contents/MacOS/karta' in names, names
    assert zf.read('Κάρτα Εργασίας.app/Contents/MacOS/karta').endswith(b'SIGNED')
    assert zf.read('Κάρτα Εργασίας.app/Contents/Resources/node') == b'UPSTREAM_NODE_BINARY'
PY

# Apple refuses: the input stays as it was, and nothing half-made is left beside it
before="$(sha256sum "$zipf")"
touch "$tmp/refuse"
ODONTIA_SIGN_MAC="$stub" assert_fails "stops when Apple refuses" "$SCRIPT" "$zipf"
[ "$(sha256sum "$zipf")" = "$before" ] && ok "a refused ZIP is left as it was" || bad "a refused ZIP was changed"
[ -z "$(find "$tmp" -maxdepth 1 -name '.signing.*')" ] && ok "no temporary ZIP left behind" || bad "a temporary ZIP was left behind"

echo "Summary: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
