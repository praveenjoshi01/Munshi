#!/bin/bash
# Section 1: scripts/build.sh is executable, runs from any directory, exits 0 and produces an
# ad-hoc-signed bundle build/Munshi.app with Contents/MacOS/Munshi and Contents/Info.plist.
WS="$1"
fail() { echo "$1"; exit 1; }
[ -d "$WS" ] || fail "check was not given a workspace directory"
WS="$(cd "$WS" && pwd)"
[ -f "$WS/scripts/build.sh" ] || fail "scripts/build.sh does not exist"
[ -x "$WS/scripts/build.sh" ] || fail "scripts/build.sh is not executable"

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
codesign --verify "$APP" >/dev/null 2>&1 || fail "the bundle does not have a valid code signature"
codesign -dv "$APP" 2>&1 | grep -q "Signature=adhoc" || fail "the bundle is not ad-hoc signed"
exit 0
