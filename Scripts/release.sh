#!/usr/bin/env bash
# Builds Snappy for distribution: signed with Developer ID, notarized by Apple, and packaged
# in a new build/release/candidate.* directory, alongside the signed Sparkle feed.
# Finder opens the disk image for a moment while its window is laid out.
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${DEVELOPER_ID_APPLICATION:-Developer ID Application: Robert Courson (9F2JXY8TCK)}"
NOTARY_PROFILE="${APPLE_KEYCHAIN_PROFILE:-muse-desktop}"
ACCOUNT="com.robert.snappy"
TOOLS="build/SourcePackages/artifacts/sparkle/Sparkle/bin"
mkdir -p build/release
OUT=$(mktemp -d build/release/candidate.XXXXXX)
APP="$OUT/Snappy.app"
echo "Candidate: $OUT"

sign() {
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$@"
}

notarize() {
  local status
  echo "Submitting $(basename "$1") to Apple"
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$1.notary.json"
  status=$(plutil -extract status raw -o - "$1.notary.json")
  if [[ "$status" != "Accepted" ]]; then
    echo "Apple did not accept $1: $status" >&2
    exit 1
  fi
  echo "Accepted: $(plutil -extract id raw -o - "$1.notary.json")"
}

xcodegen generate --quiet
xcodebuild -project Snappy.xcodeproj -scheme Snappy -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath build -quiet ONLY_ACTIVE_ARCH=NO build

ditto build/Build/Products/Release/Snappy.app "$APP"
ditto LICENSE "$APP/Contents/Resources/LICENSE.txt"
ditto "$TOOLS/../LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"
[[ $(plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist") == "$ACCOUNT" ]]
[[ $("$TOOLS/generate_keys" --account "$ACCOUNT" -p) == "$(plutil -extract SUPublicEDKey raw -o - "$APP/Contents/Info.plist")" ]]
[[ $(plutil -extract SUFeedURL raw -o - "$APP/Contents/Info.plist") == "https://raw.githubusercontent.com/robzilla1738/Snappy/main/updates/appcast.xml" ]]
for arch in arm64 x86_64; do
  xcrun lipo -verify_arch "$arch" "$APP/Contents/MacOS/Snappy"
done
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="$OUT/Snappy-$VERSION.dmg"

# Xcode signs the app but leaves Sparkle's helpers as they shipped. Each needs this identity and a
# secure timestamp, signed from the inside out. The downloader keeps the entitlements Sparkle gave it.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc" "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
sign --entitlements Snappy.entitlements "$APP"
codesign --verify --deep --strict "$APP"

# The app is notarized and stapled on its own first, so the copy inside the disk image opens without a network check.
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/Snappy.zip"
notarize "$OUT/Snappy.zip"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute "$APP"

mkdir "$OUT/sparkle"
ZIP="$OUT/sparkle/Snappy-$VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
RELEASE="https://github.com/robzilla1738/Snappy/releases"
"$TOOLS/generate_appcast" --account "$ACCOUNT" --maximum-deltas 0 \
  --link "https://github.com/robzilla1738/Snappy" --full-release-notes-url "$RELEASE/tag/v$VERSION" \
  --download-url-prefix "$RELEASE/download/v$VERSION/" "$OUT/sparkle"
FEED="$OUT/sparkle/appcast.xml"
"$TOOLS/sign_update" --account "$ACCOUNT" --verify "$FEED"
SIGNATURE=$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$FEED")
"$TOOLS/sign_update" --account "$ACCOUNT" --verify "$ZIP" "$SIGNATURE"

if [[ -e /Volumes/Snappy ]]; then
  echo "Eject the mounted Snappy volume first: the window layout addresses the disk image by that name." >&2
  exit 1
fi
mkdir "$OUT/dmg"
ditto "$APP" "$OUT/dmg/Snappy.app"
ln -s /Applications "$OUT/dmg/Applications"
hdiutil create -quiet -volname Snappy -srcfolder "$OUT/dmg" -fs HFS+ -format UDRW "$OUT/layout.dmg"
hdiutil attach -quiet -readwrite -noverify -noautoopen "$OUT/layout.dmg"
trap 'hdiutil detach -quiet /Volumes/Snappy' EXIT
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
trap - EXIT
hdiutil convert -quiet "$OUT/layout.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"

codesign --force --timestamp --sign "$IDENTITY" "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"

xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature "$DMG"
(cd "$OUT" && shasum -a 256 "Snappy-$VERSION.dmg" "sparkle/Snappy-$VERSION.zip" | sed 's|  sparkle/|  |' > SHA256SUMS.txt)
echo "Verified: $DMG, $ZIP, $FEED"
