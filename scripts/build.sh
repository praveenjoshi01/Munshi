#!/bin/bash
# Builds build/Munshi.app (with the model engine from vendor/engine/ and the model catalogue inside).
# Signs ad-hoc; scripts/install.sh re-signs with a stable local certificate and installs to /Applications.
# Optional: put your Google OAuth client ID (type "iOS") in config/google_client_id.txt to turn on sign-in.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 scripts/gen_core.py   # prompts from core/prompts/ (shared by all platforms)
swift build -c release

APP=build/Munshi.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/engine"
cp .build/release/Munshi "$APP/Contents/MacOS/Munshi"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/catalog.json "$APP/Contents/Resources/catalog.json"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/MenuBarIcon.png "$APP/Contents/Resources/MenuBarIcon.png"
cp Resources/MenuBarIcon@2x.png "$APP/Contents/Resources/MenuBarIcon@2x.png"
cp -a vendor/engine/. "$APP/Contents/Resources/engine/"
chmod +x "$APP/Contents/Resources/engine/llama-server"

if [ -s config/google_client_id.txt ]; then
    /usr/libexec/PlistBuddy -c "Set :MunshiGoogleClientID $(tr -d '[:space:]' < config/google_client_id.txt)" "$APP/Contents/Info.plist"
fi

# Sign the engine's code first, then the bundle.
for f in "$APP"/Contents/Resources/engine/*; do
    if file "$f" | grep -q "Mach-O"; then codesign --force --sign - "$f"; fi
done
codesign --force --sign - "$APP/Contents/MacOS/Munshi"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"
