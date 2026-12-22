#!/bin/bash
# Section 1: scripts/build.sh is executable, runs from any directory, exits 0 and produces
# build/Munshi.app with the binary, Info.plist, the engine copied from vendor/engine/ (llama-server
# executable), catalog.json copied from Resources/, and a deep, strict, valid ad-hoc signature.
WS="$1"
fail() { echo "$1"; exit 1; }
[ -d "$WS" ] || fail "check was not given a workspace directory"
WS="$(cd "$WS" && pwd)"
[ -f "$WS/scripts/build.sh" ] || fail "scripts/build.sh does not exist"
[ -x "$WS/scripts/build.sh" ] || fail "scripts/build.sh is not executable"
[ -x "$WS/vendor/engine/llama-server" ] || fail "the workspace has no vendor/engine/llama-server (it is provided and must be kept)"

ELSEWHERE="$(mktemp -d)"
trap 'rm -rf "$ELSEWHERE"' EXIT
( cd "$ELSEWHERE" && "$WS/scripts/build.sh" ) >"$ELSEWHERE/build.log" 2>&1
STATUS=$?
tail -n 20 "$ELSEWHERE/build.log"
[ $STATUS -eq 0 ] || fail "scripts/build.sh run from another directory exited with status $STATUS"

APP="$WS/build/Munshi.app"
[ -d "$APP" ] || fail "the build did not produce build/Munshi.app"
[ -f "$APP/Contents/Info.plist" ] || fail "the bundle has no Contents/Info.plist"
[ -f "$APP/Contents/MacOS/Munshi" ] || fail "the bundle has no Contents/MacOS/Munshi"
[ -x "$APP/Contents/MacOS/Munshi" ] || fail "Contents/MacOS/Munshi is not executable"
file "$APP/Contents/MacOS/Munshi" | grep -q "Mach-O" || fail "Contents/MacOS/Munshi is not a Mach-O executable"

[ -f "$APP/Contents/Resources/catalog.json" ] || fail "the bundle has no Contents/Resources/catalog.json"
cmp -s "$APP/Contents/Resources/catalog.json" "$WS/Resources/catalog.json" || fail "the bundle's catalog.json is not a copy of Resources/catalog.json"

ENG="$APP/Contents/Resources/engine"
[ -d "$ENG" ] || fail "the bundle has no Contents/Resources/engine/ directory"
( cd "$WS/vendor/engine" && find . -type f -o -type l ) | while read -r rel; do
    [ -e "$ENG/$rel" ] || { echo "the bundle's engine directory is missing ${rel#./} from vendor/engine/"; exit 1; }
    if ! file -L "$WS/vendor/engine/$rel" | grep -q "Mach-O"; then
        cmp -s "$WS/vendor/engine/$rel" "$ENG/$rel" || { echo "the bundle's engine/${rel#./} differs from vendor/engine/"; exit 1; }
    fi
done || exit 1
[ -f "$ENG/llama-server" ] && [ -x "$ENG/llama-server" ] || fail "the bundled engine/llama-server is missing or not executable"

codesign --verify --deep --strict "$APP" >/dev/null 2>&1 || fail "codesign --verify --deep --strict fails on the bundle"
SIG="$(codesign -dv "$APP" 2>&1)"
echo "$SIG" | grep -q "Signature=adhoc" || fail "the bundle is not ad-hoc signed"
echo "$SIG" | grep -q "^Sealed Resources version=" || fail "the bundle is not signed as a bundle (its resources, including the engine, are not sealed by the signature)"
echo "$SIG" | grep -q "Info.plist=not bound" && fail "the bundle's signature does not bind its Info.plist"
codesign -dv "$APP/Contents/MacOS/Munshi" 2>&1 | grep -q "Signature=adhoc" || fail "the app binary is not ad-hoc signed"
codesign --verify --strict "$ENG/llama-server" >/dev/null 2>&1 || fail "the bundled engine/llama-server is not validly code-signed"
exit 0
