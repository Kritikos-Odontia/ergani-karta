#!/usr/bin/env bash
# SPDX-License-Identifier: EUPL-1.2
# Sign, notarize, and staple a built «Κάρτα Εργασίας.app» release ZIP on org (Linux x86_64) — odontia#2166.
#
#   packaging/mac/sign-mac-release.sh [--sign-only] /abs/path/karta-ergasias-<ver>-mac-<arch>.zip
#
# Inside-out order:
#   1. Extracts «Κάρτα Εργασίας.app» preserving modes and symlinks.
#   2. Verifies Contents/Resources/node keeps its upstream Node.js Foundation signature (never re-signed).
#   3. Signs Contents/MacOS/karta (Developer ID Application, hardened runtime + Apple RFC 3161 timestamp).
#   4. Signs «Κάρτα Εργασίας.app» with --exclude Contents/Resources/node (hardened runtime + Apple timestamp).
#   5. Re-checks that Contents/Resources/node is unchanged (exact same SHA-256).
#   6. Unless --sign-only: zips the signed .app, submits to Apple Notarization, staples the ticket onto
#      «Κάρτα Εργασίας.app», and re-zips the stapled .app atomically over the input ZIP.
set -euo pipefail
umask 077

SIGN="${ODONTIA_SIGN_MAC:-$HOME/Code/odontia/odontia-support/kits/_shared/sign-mac.sh}"
IDENT="ergani-karta"

die() { echo "ergani-karta sign-mac-release: $*" >&2; exit 1; }
usage() { echo "usage: sign-mac-release.sh [--sign-only] /abs/path/karta-ergasias-<ver>-mac-<arch>.zip" >&2; exit 2; }

sign_only=0
zip_path=""
while [ $# -gt 0 ]; do
  case "$1" in
    --sign-only) sign_only=1; shift ;;
    -*) usage ;;
    *) [ -z "$zip_path" ] || usage; zip_path=$1; shift ;;
  esac
done
[ -n "$zip_path" ] || usage
case "$zip_path" in /*) ;; *) die "an absolute path is required: $zip_path" ;; esac
[ -f "$zip_path" ] && [ ! -L "$zip_path" ] || die "zip not found or is a symlink: $zip_path"
[ -x "$SIGN" ] || die "sign-mac.sh not executable: $SIGN"

work="$(mktemp -d "${TMPDIR:-/tmp}/ergani-karta-sign.XXXXXX")"
tmp_zip="$(dirname "$zip_path")/.signing.$$.$(basename "$zip_path")"   # ends in .zip: Apple's check takes no other name
trap 'rm -rf "$work" "$tmp_zip"' EXIT

python3 - "$zip_path" "$work" <<'PY'
import os, stat, sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(src, 'r') as zf:
    for info in zf.infolist():
        name = info.filename
        if not (info.flag_bits & 0x800):
            try:
                name = name.encode('cp437').decode('utf-8')
            except (UnicodeEncodeError, UnicodeDecodeError):
                pass
        if name.startswith('/') or '..' in name.split('/'):
            raise SystemExit(f'unsafe zip entry: {name}')
        target = os.path.join(dst, name)
        mode = (info.external_attr >> 16) & 0o177777
        if info.is_dir():
            os.makedirs(target, exist_ok=True)
        elif stat.S_ISLNK(mode):
            os.makedirs(os.path.dirname(target), exist_ok=True)
            os.symlink(zf.read(info).decode('utf-8'), target)
        else:
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with open(target, 'wb') as out:
                out.write(zf.read(info))
            perm = mode & 0o7777
            if perm:
                os.chmod(target, perm)
PY

app_dirs=("$work"/*.app)
[ "${#app_dirs[@]}" -eq 1 ] && [ -d "${app_dirs[0]}" ] && [ ! -L "${app_dirs[0]}" ] || die "expected one .app bundle inside ZIP"
app="${app_dirs[0]}"
APP_NAME="$(basename "$app")"
stub="$app/Contents/MacOS/karta"
node_bin="$app/Contents/Resources/node"
[ -f "$stub" ] && [ ! -L "$stub" ] || die "missing Contents/MacOS/karta inside $APP_NAME"
[ -f "$node_bin" ] && [ ! -L "$node_bin" ] || die "missing Contents/Resources/node inside $APP_NAME"

node_sha_before="$(sha256sum "$node_bin" | cut -d' ' -f1)"

# Inside-out: sign our Mach-O stub first, then the outer .app bundle excluding upstream Node.js
"$SIGN" sign --identifier "$IDENT" "$stub"
"$SIGN" sign --exclude "Contents/Resources/node" "$app"

node_sha_after="$(sha256sum "$node_bin" | cut -d' ' -f1)"
[ "$node_sha_before" = "$node_sha_after" ] || die "Contents/Resources/node was modified during signing; refusing"

pack_app() {
  local out_zip=$1
  python3 - "$work" "$APP_NAME" "$out_zip" <<'PY'
import os, stat, sys, zipfile
root, app_name, out_zip = sys.argv[1], sys.argv[2], sys.argv[3]
base = os.path.join(root, app_name)
with zipfile.ZipFile(out_zip, 'w', zipfile.ZIP_DEFLATED) as zf:
    for cur, dirs, files in os.walk(base, followlinks=False):
        dirs.sort()
        files.sort()
        rel_cur = os.path.relpath(cur, root)
        for name in files:
            full = os.path.join(cur, name)
            arc = os.path.join(rel_cur, name)
            st = os.lstat(full)
            if stat.S_ISLNK(st.st_mode):
                zi = zipfile.ZipInfo(arc)
                zi.create_system = 3
                zi.external_attr = (stat.S_IFLNK | 0o777) << 16
                zf.writestr(zi, os.readlink(full))
            else:
                zi = zipfile.ZipInfo(arc)
                zi.create_system = 3
                zi.external_attr = (st.st_mode & 0o177777) << 16
                with open(full, 'rb') as f:
                    zf.writestr(zi, f.read(), compress_type=zipfile.ZIP_DEFLATED)
PY
}

pack_app "$tmp_zip"

if [ "$sign_only" -eq 0 ]; then
  "$SIGN" notarize "$tmp_zip"
  "$SIGN" staple "$app"
  pack_app "$tmp_zip"
fi

mv -f "$tmp_zip" "$zip_path"
echo "ergani-karta sign-mac-release: $([ "$sign_only" -eq 1 ] && echo SIGNED || echo SIGNED+NOTARIZED+STAPLED) $zip_path (sha256=$(sha256sum "$zip_path" | cut -d' ' -f1))"
