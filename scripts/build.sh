#!/bin/bash
# Builds build/Munshi.app (with the model engine from vendor/engine/ and the model catalogue inside).
# Optional: put your Google OAuth client ID (type "iOS") in config/google_client_id.txt to turn on sign-in.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP=build/Munshi.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/engine"
cp .build/release/Munshi "$APP/Contents/MacOS/Munshi"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/catalog.json "$APP/Contents/Resources/catalog.json"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -a vendor/engine/. "$APP/Contents/Resources/engine/"
chmod +x "$APP/Contents/Resources/engine/llama-server"

if [ -s config/google_client_id.txt ]; then
    /usr/libexec/PlistBuddy -c "Set :MunshiGoogleClientID $(tr -d '[:space:]' < config/google_client_id.txt)" "$APP/Contents/Info.plist"
fi

# Signing identity. Ad-hoc signatures change with every build, and macOS ties the Accessibility
# permission to the signature, so each rebuild silently loses it. With the stable local certificate
# from scripts/make_signing_cert.sh (if present) the permission survives rebuilds.
SIGN_ID="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -q '"Munshi Local Signing"'; then
    SIGN_ID="Munshi Local Signing"
fi
echo "Signing with: $SIGN_ID"

# Sign the engine's code first, then the bundle.
for f in "$APP"/Contents/Resources/engine/*; do
    if file "$f" | grep -q "Mach-O"; then codesign --force --sign "$SIGN_ID" "$f"; fi
done
codesign --force --sign "$SIGN_ID" "$APP/Contents/MacOS/Munshi"
codesign --force --deep --sign "$SIGN_ID" "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"
