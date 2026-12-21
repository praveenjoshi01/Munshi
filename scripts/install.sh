#!/bin/bash
# Builds Munshi and installs it to /Applications, then opens it.
#
# If the "Munshi Local Signing" certificate exists (scripts/make_signing_cert.sh, once per Mac),
# the installed copy is re-signed with it, so macOS keeps the Accessibility permission that the
# ⌃⌥F / ⌃⌥P shortcuts need across updates. Without it, the app is ad-hoc signed and macOS asks
# for the permission again after every install.
set -euo pipefail
cd "$(dirname "$0")/.."

[ -x vendor/engine/llama-server ] || scripts/fetch_engine.sh
scripts/build.sh

APP=build/Munshi.app
STAGE=$(mktemp -d); trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
if security find-identity -v -p codesigning 2>/dev/null | grep -q '"Munshi Local Signing"'; then
    ID="Munshi Local Signing"
    for f in "$STAGE/Munshi.app"/Contents/Resources/engine/*; do
        if file "$f" | grep -q "Mach-O"; then codesign --force --sign "$ID" "$f"; fi
    done
    codesign --force --sign "$ID" "$STAGE/Munshi.app/Contents/MacOS/Munshi"
    codesign --force --deep --sign "$ID" "$STAGE/Munshi.app"
    echo "Signed with: $ID"
else
    echo "No local signing certificate: installed ad-hoc (run scripts/make_signing_cert.sh once to keep permissions across updates)."
fi
codesign --verify --deep --strict "$STAGE/Munshi.app"

pkill -x Munshi 2>/dev/null && sleep 1 || true
rm -rf /Applications/Munshi.app
cp -R "$STAGE/Munshi.app" /Applications/
open /Applications/Munshi.app
echo "Installed /Applications/Munshi.app"
