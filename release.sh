#!/bin/bash
# Makes the disk image people download: build/release/Whiskling.dmg
#
# Builds for Apple silicon and Intel, signs with Developer ID, has Apple check
# (notarize) the app, attaches Apple's approval and packs it. It uses the Apple
# account signed in to Xcode, so there are no passwords here. That account needs
# a paid membership. It publishes nothing: see "Release a new version" in README.md.
set -euo pipefail
cd "$(dirname "$0")"

TEAM_ID="${TEAM_ID:-H98SZ23CBN}"
OUT="build/release"
ARCHIVE="$OUT/Whiskling.xcarchive"
APP="$OUT/Whiskling.app"
DMG="$OUT/Whiskling.dmg"

UNIVERSAL=1 ./build-app.sh
rm -rf "$OUT"
mkdir -p "$ARCHIVE/Products/Applications"
ditto build/Whiskling.app "$ARCHIVE/Products/Applications/Whiskling.app"

info() { /usr/libexec/PlistBuddy -c "Print :$1" build/Whiskling.app/Contents/Info.plist; }
VERSION="$(info CFBundleShortVersionString)"

# Xcode only signs and uploads archives, so describe the app as one.
cat > "$ARCHIVE/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>ApplicationProperties</key>
    <dict>
        <key>ApplicationPath</key><string>Applications/Whiskling.app</string>
        <key>Architectures</key><array><string>arm64</string><string>x86_64</string></array>
        <key>CFBundleIdentifier</key><string>$(info CFBundleIdentifier)</string>
        <key>CFBundleShortVersionString</key><string>${VERSION}</string>
        <key>CFBundleVersion</key><string>$(info CFBundleVersion)</string>
        <key>Team</key><string>${TEAM_ID}</string>
    </dict>
    <key>ArchiveVersion</key><integer>2</integer>
    <key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
    <key>Name</key><string>Whiskling</string>
    <key>SchemeName</key><string>Whiskling</string>
</dict>
</plist>
PLIST

cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>developer-id</string>
    <key>destination</key><string>upload</string>
    <key>signingStyle</key><string>automatic</string>
    <key>teamID</key><string>${TEAM_ID}</string>
</dict>
</plist>
PLIST

echo "Signing and sending to Apple…"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/upload" \
    -exportOptionsPlist "$OUT/ExportOptions.plist" -allowProvisioningUpdates

echo "Waiting for Apple's check, usually a few minutes…"
for attempt in $(seq 1 60); do
    if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$OUT" > "$OUT/notarize.log" 2>&1; then break; fi
    if [ "$attempt" = 60 ]; then cat "$OUT/notarize.log"; echo "Apple hasn't approved it."; exit 1; fi
    sleep 30
done

echo "Checking the result…"
codesign --verify --deep --strict "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose=2 "$APP"
lipo "$APP/Contents/MacOS/Whiskling" -verify_arch arm64 x86_64

mkdir "$OUT/disk"
ditto "$APP" "$OUT/disk/Whiskling.app"
ln -s /Applications "$OUT/disk/Applications"
hdiutil create -volname Whiskling -srcfolder "$OUT/disk" -format UDZO -ov "$DMG"
rm -rf "$OUT/disk"

echo "Done: $DMG (version $VERSION)"
shasum -a 256 "$DMG"
