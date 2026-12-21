#!/bin/bash
# Builds a release copy of Mac Cleaner and wraps it in a .app bundle so macOS
# can grant it Full Disk Access. Output: build/Mac Cleaner.app
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Mac Cleaner"
EXECUTABLE="MacCleaner"
BUNDLE_ID="local.maccleaner.app"
VERSION="0.1.0"

echo "Building release binary…"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="build/${APP_NAME}.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
    <key>CFBundleExecutable</key><string>${EXECUTABLE}</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Sign with a real certificate when one is available. macOS remembers Full
# Disk Access by the app's signing identity, so a stable certificate keeps
# the permission across rebuilds; an ad-hoc signature changes every build and
# makes macOS forget it. Override with SIGN_IDENTITY="..." ./build-app.sh
IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | awk -F'"' '/"(Apple Development|Developer ID Application|Mac Developer):/ {print $2; exit}')"
fi

if [ -n "$IDENTITY" ]; then
    echo "Signing with: $IDENTITY"
    codesign --force --timestamp=none --sign "$IDENTITY" "$APP"
else
    echo "No developer certificate found; signing ad hoc."
    echo "Full Disk Access will need turning on again after each rebuild."
    codesign --force --sign - "$APP"
fi
codesign --verify --verbose=1 "$APP"

echo "Done: $APP"
echo "Move it to /Applications, open it, then grant Full Disk Access in"
echo "System Settings › Privacy & Security › Full Disk Access."
