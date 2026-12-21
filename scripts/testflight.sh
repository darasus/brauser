#!/usr/bin/env bash
# Builds the iPhone and iPad app and uploads it to TestFlight.
#
#   scripts/testflight.sh
#
# It signs with an App Store Connect API key, which lets Xcode make the certificate and
# provisioning profile itself, so no .p12 is needed. Through the environment:
#
#   ASC_KEY_ID      the key's ID (Users and Access › Integrations in App Store Connect)
#   ASC_ISSUER_ID   the issuer ID shown on the same page
#   ASC_KEY_PATH    the path of the key's .p8 file
#   APPLE_TEAM_ID   the developer team
#   BUILD_NUMBER    a whole number higher than every build uploaded before (default: 1)
#
# The app must already exist in App Store Connect with the bundle identifier
# com.darasus.brauser.ios: an upload cannot create it.
#
# The version comes from MARKETING_VERSION in project.yml, as for the Mac app.
set -euo pipefail
cd "$(dirname "$0")/.."

for name in ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_PATH APPLE_TEAM_ID; do
  [ -n "${!name:-}" ] || { echo "$name is not set" >&2; exit 1; }
done
[ -f "$ASC_KEY_PATH" ] || { echo "No key file at $ASC_KEY_PATH" >&2; exit 1; }

VERSION="$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)".*/\1/p' project.yml | head -n 1)"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
OUT="$PWD/release"
ARCHIVE="$OUT/Brauser-iOS.xcarchive"
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY_PATH"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")

mkdir -p "$OUT"
rm -rf "$ARCHIVE"
xcodegen generate

echo "== Building Brauser for iOS $VERSION ($BUILD_NUMBER)"
xcodebuild -project Brauser.xcodeproj -scheme BrauserMobile -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/build/iOS" -archivePath "$ARCHIVE" archive \
  CODE_SIGN_STYLE=Automatic "DEVELOPMENT_TEAM=$APPLE_TEAM_ID" "CODE_SIGN_IDENTITY=Apple Development" \
  "CURRENT_PROJECT_VERSION=$BUILD_NUMBER" "${AUTH[@]}" \
  | grep -E "error|warning: |ARCHIVE (SUCCEEDED|FAILED)" || true
[ -d "$ARCHIVE/Products/Applications/Brauser.app" ] || { echo "The archive has no app in it" >&2; exit 1; }

cat > "$OUT/export-ios.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$APPLE_TEAM_ID</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

echo "== Uploading to TestFlight"
set -o pipefail
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/ios-export" \
  -exportOptionsPlist "$OUT/export-ios.plist" "${AUTH[@]}" \
  | grep -E "error|Upload|EXPORT (SUCCEEDED|FAILED)"
rm -rf "$ARCHIVE" "$OUT/export-ios.plist" "$OUT/ios-export"
echo "== Done: build $BUILD_NUMBER of $VERSION is with App Store Connect. It shows in TestFlight once Apple has processed it."
