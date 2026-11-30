#!/usr/bin/env bash
# Builds the Brauser release into release/: the app as a .dmg (what people download), as a
# .zip (what an installed copy downloads to update itself), and appcast.xml (the feed an
# installed copy reads to find the update).
#
#   scripts/release.sh
#
# What it does depends on what it is given, all through the environment:
#
#   SIGN_IDENTITY   the name of a "Developer ID Application" certificate in a keychain, with
#   APPLE_TEAM_ID   its team. Without them the app is signed ad hoc: it runs, but macOS will
#                   not let it replace itself, so it cannot update.
#   APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD
#                   with the two above, the app and the .dmg are notarized by Apple.
#   SPARKLE_PRIVATE_KEY
#                   the key updates are signed with. Without it no appcast.xml is written.
#   SPARKLE_PUBLIC_KEY
#                   only for a trial run with a throwaway key: replaces the public key in
#                   project.yml for this build.
#   REPOSITORY      owner/name on GitHub, where the files will be published
#                   (default: darasus/brauser).
#
# The version comes from MARKETING_VERSION in project.yml.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)".*/\1/p' project.yml | head -n 1)"
[ -n "$VERSION" ] || { echo "No MARKETING_VERSION in project.yml" >&2; exit 1; }
REPOSITORY="${REPOSITORY:-${GITHUB_REPOSITORY:-darasus/brauser}}"
OUT="$PWD/release"
DERIVED="$PWD/build/Release"
ARCHIVE="$OUT/Brauser.xcarchive"
APP="$OUT/Brauser.app"
ZIP="$OUT/Brauser-$VERSION-mac.zip"
DMG="$OUT/Brauser-$VERSION.dmg"

rm -rf "$OUT"
mkdir -p "$OUT"
xcodegen generate

SIGNED=false
BUILD_SETTINGS=()
if [ -n "${SIGN_IDENTITY:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ]; then
  SIGNED=true
  BUILD_SETTINGS=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$SIGN_IDENTITY" "DEVELOPMENT_TEAM=$APPLE_TEAM_ID")
else
  # Signed ad hoc there is no team, and the hardened runtime then refuses to load the Sparkle
  # framework: the app would not start. The hardened runtime only matters for notarization.
  BUILD_SETTINGS=(ENABLE_HARDENED_RUNTIME=NO)
fi

# For trying the whole thing with a throwaway key pair, without touching project.yml.
if [ -n "${SPARKLE_PUBLIC_KEY:-}" ]; then
  BUILD_SETTINGS+=("SPARKLE_PUBLIC_KEY=$SPARKLE_PUBLIC_KEY")
fi

echo "== Building Brauser $VERSION (signed: $SIGNED)"
xcodebuild -project Brauser.xcodeproj -scheme Brauser -configuration Release \
  -derivedDataPath "$DERIVED" -archivePath "$ARCHIVE" archive ${BUILD_SETTINGS[@]+"${BUILD_SETTINGS[@]}"} \
  | grep -E "error|warning: |ARCHIVE (SUCCEEDED|FAILED)" || true
[ -d "$ARCHIVE/Products/Applications/Brauser.app" ] || { echo "The archive has no app in it" >&2; exit 1; }

if $SIGNED; then
  # Exporting re-signs everything inside the app, Sparkle's helpers included, the way
  # Xcode's Distribute App does. Signing them by hand is easy to get wrong.
  cat > "$OUT/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>manual</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
</dict>
</plist>
PLIST
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/export" -exportOptionsPlist "$OUT/export.plist" \
    | grep -E "error|EXPORT (SUCCEEDED|FAILED)" || true
  mv "$OUT/export/Brauser.app" "$APP"
  rm -rf "$OUT/export" "$OUT/export.plist"
else
  cp -R "$ARCHIVE/Products/Applications/Brauser.app" "$APP"
fi
rm -rf "$ARCHIVE"
codesign --verify --deep --strict "$APP"

NOTARIZED=false
notarize() {
  xcrun notarytool submit "$1" --apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" \
    --team-id "$APPLE_TEAM_ID" --wait
}
if $SIGNED && [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]; then
  echo "== Notarizing the app"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/notarize.zip"
  notarize "$OUT/notarize.zip"
  rm "$OUT/notarize.zip"
  xcrun stapler staple "$APP"
  NOTARIZED=true
fi

echo "== Packing"
# The zip is made after stapling, so an update carries its notarization ticket with it.
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

STAGE="$OUT/dmg"
mkdir "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Brauser" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"
if $SIGNED; then
  codesign --sign "$SIGN_IDENTITY" --timestamp "$DMG"
fi
if $NOTARIZED; then
  echo "== Notarizing the disk image"
  notarize "$DMG"
  xcrun stapler staple "$DMG"
fi

if [ -n "${SPARKLE_PRIVATE_KEY:-}" ]; then
  echo "== Writing the update feed"
  # The feed is made from a folder holding the update and, beside it, its notes.
  FEED="$OUT/feed"
  mkdir "$FEED"
  cp "$ZIP" "$FEED/"
  scripts/release-notes.sh "${RELEASE_REF:-HEAD}" "$REPOSITORY" > "$FEED/Brauser-$VERSION-mac.md" 2>/dev/null \
    || echo "See the release page for what changed." > "$FEED/Brauser-$VERSION-mac.md"
  printf '%s' "$SPARKLE_PRIVATE_KEY" | "$DERIVED/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast" \
    --ed-key-file - \
    --download-url-prefix "https://github.com/$REPOSITORY/releases/download/v$VERSION/" \
    --link "https://github.com/$REPOSITORY/releases/latest" \
    --embed-release-notes \
    "$FEED"
  mv "$FEED/appcast.xml" "$OUT/appcast.xml"
  rm -rf "$FEED"
else
  echo "== No SPARKLE_PRIVATE_KEY: no update feed written"
fi

rm -rf "$APP"
echo "== Done"
ls -lh "$OUT"
