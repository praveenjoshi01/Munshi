#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/Munshi"
APP="$ROOT/build/Munshi.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Munshi"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources/engine"
cp -Rp "$ROOT/vendor/engine/." "$APP/Contents/Resources/engine/"
cp "$ROOT/Resources/catalog.json" "$APP/Contents/Resources/catalog.json"
CID_FILE="$ROOT/config/google_client_id.txt"
if [ -f "$CID_FILE" ]; then
  CID="$(tr -d '[:space:]' < "$CID_FILE")"
  if [ -n "$CID" ]; then
    /usr/libexec/PlistBuddy -c "Set :MunshiGoogleClientID $CID" "$APP/Contents/Info.plist"
  fi
fi
find "$APP/Contents/Resources/engine" -type f \( -name '*.dylib' -o -name 'llama-server' \) -exec codesign --force --sign - {} \;
codesign --force --sign - "$APP/Contents/MacOS/Munshi"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"
