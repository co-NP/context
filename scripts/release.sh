#!/bin/zsh
# Builds a signed release of Context.app. Needs an Apple Developer Program
# membership; see docs/RELEASING.md.
#
#   TEAM_ID=ABCDE12345 scripts/release.sh appstore
#       Mac App Store: signs with "Apple Distribution", embeds the provisioning
#       profile, and builds build/Context-<version>.pkg for Transporter.
#
#   NOTARY_PROFILE=context scripts/release.sh developer-id
#       Direct download: signs with "Developer ID Application", notarizes,
#       staples, and builds build/Context-<version>.zip.
#
# Optional: APP_IDENTITY and INSTALLER_IDENTITY override the certificate
# names, and PROVISIONING_PROFILE the profile path.
set -euo pipefail

cd "${0:A:h}/.."
MODE="${1:-}"
[[ "$MODE" == appstore || "$MODE" == developer-id ]] || { echo "usage: scripts/release.sh appstore|developer-id" >&2; exit 2; }

PLIST=Support/Info.plist
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST")
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")
APP=build/Context.app

UNIVERSAL=1 CODESIGN_IDENTITY=- scripts/build-app.sh release
lipo -archs "$APP/Contents/MacOS/Context"

ENTITLEMENTS=build/release.entitlements
cp Support/Context.entitlements "$ENTITLEMENTS"

case "$MODE" in
appstore)
    : "${TEAM_ID:?Set TEAM_ID to your Apple Developer team identifier}"
    PROFILE="${PROVISIONING_PROFILE:-Support/embedded.provisionprofile}"
    [[ -f "$PROFILE" ]] || { echo "Missing $PROFILE (a Mac App Store provisioning profile for $BUNDLE_ID)." >&2; exit 1; }
    /usr/libexec/PlistBuddy -c "Add :com.apple.application-identifier string $TEAM_ID.$BUNDLE_ID" "$ENTITLEMENTS"
    /usr/libexec/PlistBuddy -c "Add :com.apple.developer.team-identifier string $TEAM_ID" "$ENTITLEMENTS"
    cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
    codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" \
        --sign "${APP_IDENTITY:-Apple Distribution}" "$APP"
    codesign --verify --strict --deep "$APP"
    productbuild --component "$APP" /Applications \
        --sign "${INSTALLER_IDENTITY:-3rd Party Mac Developer Installer}" "build/Context-$VERSION.pkg"
    echo "Built build/Context-$VERSION.pkg. Upload it with the Transporter app."
    ;;
developer-id)
    codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" \
        --sign "${APP_IDENTITY:-Developer ID Application}" "$APP"
    codesign --verify --strict --deep "$APP"
    ditto -c -k --keepParent "$APP" "build/Context-$VERSION-notarize.zip"
    xcrun notarytool submit "build/Context-$VERSION-notarize.zip" \
        --keychain-profile "${NOTARY_PROFILE:-context}" --wait
    xcrun stapler staple "$APP"
    spctl --assess --type execute --verbose "$APP"
    rm "build/Context-$VERSION-notarize.zip"
    ditto -c -k --keepParent "$APP" "build/Context-$VERSION.zip"
    echo "Built build/Context-$VERSION.zip (notarized and stapled)."
    ;;
esac
