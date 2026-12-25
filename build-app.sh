#!/bin/bash
# Builds a release copy of Whiskling and wraps it in a .app bundle
# so it can be moved to /Applications. Output: build/Whiskling.app
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Whiskling"
PRODUCT="MacCleaner"      # Swift target name
EXECUTABLE="Whiskling"    # name inside the bundle, shown in Activity Monitor
# Keeps the app's original identifier so macOS permissions carry over.
BUNDLE_ID="local.maccleaner.app"
VERSION="0.1.0"

echo "Building release binary…"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="build/${APP_NAME}.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$PRODUCT" "$APP/Contents/MacOS/$EXECUTABLE"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
    <key>CFBundleExecutable</key><string>${EXECUTABLE}</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAppleEventsUsageDescription</key><string>Whiskling asks Finder to move the apps you choose to the Trash.</string>
</dict>
</plist>
PLIST

# The hourly free space check. macOS only runs it after it's turned on in the app.
mkdir -p "$APP/Contents/Library/LaunchAgents"
cat > "$APP/Contents/Library/LaunchAgents/${BUNDLE_ID}.space-check.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>${BUNDLE_ID}.space-check</string>
    <key>BundleProgram</key><string>Contents/MacOS/${EXECUTABLE}</string>
    <key>ProgramArguments</key>
    <array><string>${EXECUTABLE}</string><string>--check-free-space</string></array>
    <key>StartInterval</key><integer>3600</integer>
    <key>RunAtLoad</key><true/>
    <key>ProcessType</key><string>Background</string>
</dict>
</plist>
PLIST

# Sign with a real certificate when one is available. macOS remembers Full
# Disk Access by the app's signing identity, so a stable certificate keeps
# the permission across rebuilds; an ad-hoc signature changes every build and
# makes macOS forget it. Override with SIGN_IDENTITY="..." ./build-app.sh
# The certificate is picked by its SHA-1 hash, not its name: two certificates
# can share a name (an old revoked one and its replacement), and codesign
# refuses an ambiguous name. Revoked or expired certificates are skipped.
IDENTITY="${SIGN_IDENTITY:-}"
IDENTITY_NAME="$IDENTITY"
if [ -z "$IDENTITY" ]; then
    LINE="$(security find-identity -v -p codesigning 2>/dev/null \
        | grep -E '"(Apple Development|Developer ID Application|Mac Developer):' \
        | grep -v 'CSSMERR_' | head -n 1 || true)"
    if [ -n "$LINE" ]; then
        IDENTITY="$(echo "$LINE" | awk '{print $2}')"
        IDENTITY_NAME="$(echo "$LINE" | awk -F'"' '{print $2}') ($IDENTITY)"
    fi
fi

if [ -n "$IDENTITY" ]; then
    echo "Signing with: $IDENTITY_NAME"
    codesign --force --timestamp=none --sign "$IDENTITY" "$APP"
else
    echo "No developer certificate found; signing ad hoc."
    echo "(Only matters if you turn on Full Disk Access, which is optional.)"
    codesign --force --sign - "$APP"
fi
codesign --verify --verbose=1 "$APP"

echo "Done: $APP"
echo "Move it to /Applications and open it. Full Disk Access is optional."
