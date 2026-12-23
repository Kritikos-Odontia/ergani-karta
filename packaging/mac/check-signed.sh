#!/bin/bash
# SPDX-License-Identifier: EUPL-1.2
# Is this «Κάρτα Εργασίας.app» signed by the project and accepted by Apple, with Apple's answer stapled to it? On a Mac:
#   check-signed.sh "<folder>/Κάρτα Εργασίας.app"
set -euo pipefail
app=$1
codesign --verify --deep --strict --verbose=2 "$app"
codesign -dv "$app" 2>&1 | grep -Fx 'TeamIdentifier=5HL6L6577U'
xcrun stapler validate "$app"
answer=$(spctl --assess --type execute --verbose=2 "$app" 2>&1)
printf '%s\n' "$answer"
grep -Fxq 'source=Notarized Developer ID' <<< "$answer"
