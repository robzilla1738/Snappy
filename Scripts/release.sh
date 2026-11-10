#!/usr/bin/env bash
# Builds Snappy for distribution: signed with Developer ID, notarized by Apple, and packaged
# as build/release/Snappy-<version>.dmg. Takes a few minutes, most of it waiting on Apple.
# Finder opens the disk image for a moment while its window is laid out.
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="Developer ID Application: Robert Courson (9F2JXY8TCK)"
# A notarytool Keychain profile. It was created for another app, but it is tied to the team, not to that app.
NOTARY_PROFILE="muse-desktop"
OUT="build/release"
APP="$OUT/Snappy.app"

sign() {
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$@"
}

notarize() {
  local status
  status=$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json | plutil -extract status raw -o - -)
  if [[ "$status" != "Accepted" ]]; then
    echo "Apple did not accept $1: $status" >&2
    exit 1
  fi
}

xcodegen generate --quiet
xcodebuild -project Snappy.xcodeproj -scheme Snappy -configuration Release -derivedDataPath build -quiet build

rm -rf "$OUT"
mkdir -p "$OUT"
ditto build/Build/Products/Release/Snappy.app "$APP"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="$OUT/Snappy-$VERSION.dmg"

# Xcode signs the app but leaves Sparkle's helpers as they shipped. Each needs this identity and a
# secure timestamp, signed from the inside out. The downloader keeps the entitlements Sparkle gave it.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc" "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
sign "$APP"
codesign --verify --deep --strict "$APP"

# The app is notarized and stapled on its own first, so the copy inside the disk image opens without a network check.
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/Snappy.zip"
notarize "$OUT/Snappy.zip"
rm "$OUT/Snappy.zip"
xcrun stapler staple "$APP"

if [[ -e /Volumes/Snappy ]]; then
  echo "Eject the mounted Snappy volume first: the window layout addresses the disk image by that name." >&2
  exit 1
fi
mkdir "$OUT/dmg"
ditto "$APP" "$OUT/dmg/Snappy.app"
ln -s /Applications "$OUT/dmg/Applications"
hdiutil create -quiet -volname Snappy -srcfolder "$OUT/dmg" -fs HFS+ -format UDRW "$OUT/layout.dmg"
hdiutil attach -quiet -readwrite -noverify -noautoopen "$OUT/layout.dmg"
osascript <<'APPLESCRIPT'
tell application "Finder"
  tell disk "Snappy"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {240, 160, 780, 520}
    set arrangement of icon view options of container window to not arranged
    set icon size of icon view options of container window to 112
    set position of item "Snappy.app" to {150, 165}
    set position of item "Applications" to {390, 165}
    close
    -- Reopening makes Finder write the layout to the volume before it is detached.
    open
    delay 1
    close
  end tell
end tell
APPLESCRIPT
sync
hdiutil detach -quiet /Volumes/Snappy
hdiutil convert -quiet "$OUT/layout.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -r "$OUT/layout.dmg" "$OUT/dmg"

codesign --force --timestamp --sign "$IDENTITY" "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"

spctl --assess --type execute "$APP"
spctl --assess --type open --context context:primary-signature "$DMG"
echo "$DMG"
