#!/bin/bash
# Builds a release copy of Whiskling and wraps it in a .app bundle
# so it can be moved to /Applications. Output: build/Whiskling.app
# UNIVERSAL=1 ./build-app.sh builds for Intel Macs too, as release.sh does.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Whiskling"
PRODUCT="MacCleaner"      # Swift target name
EXECUTABLE="Whiskling"    # name inside the bundle, shown in Activity Monitor
# Never change this: macOS ties each person's permissions and settings to it.
BUNDLE_ID="io.github.yasiruab.whiskling"
VERSION="1.0"
BUILD="1"                 # goes up with every release

echo "Building release binary…"
ARCHS=()
if [ "${UNIVERSAL:-0}" = "1" ]; then ARCHS=(--arch arm64 --arch x86_64); fi
swift build -c release ${ARCHS[@]+"${ARCHS[@]}"}
BIN_DIR="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)"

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
    <key>CFBundleVersion</key><string>${BUILD}</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAppleEventsUsageDescription</key><string>Whiskling asks Finder to move the apps you choose to the Trash.</string>
    <key>NSDesktopFolderUsageDescription</key><string>Whiskling adds up the size of what's on your Desktop. Nothing leaves your Mac.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>Whiskling adds up the size of what's in Documents. Nothing leaves your Mac.</string>
    <key>NSDownloadsFolderUsageDescription</key><string>Whiskling adds up the size of what's in Downloads and finds old installers. Nothing leaves your Mac.</string>
    <key>NSRemovableVolumesUsageDescription</key><string>Whiskling adds up the size of what's on the drive you chose. Nothing leaves your Mac.</string>
    <key>NSNetworkVolumesUsageDescription</key><string>Whiskling adds up the size of what's on the network drive you chose. Nothing leaves your Mac.</string>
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

# The hardened runtime is required for release. With it, asking Finder to move
# an app to the Trash needs the entitlement in Whiskling.entitlements.
SIGN_OPTIONS=(--force --options runtime --entitlements Resources/Whiskling.entitlements)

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
    codesign "${SIGN_OPTIONS[@]}" --timestamp=none --sign "$IDENTITY" "$APP"
else
    echo "No developer certificate found; signing ad hoc."
    echo "(Only matters if you turn on Full Disk Access, which is optional.)"
    codesign "${SIGN_OPTIONS[@]}" --sign - "$APP"
fi
codesign --verify --verbose=1 "$APP"

echo "Done: $APP"
echo "Move it to /Applications and open it. Full Disk Access is optional."
