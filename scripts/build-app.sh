#!/bin/zsh
# Builds Context.app: compiles the Swift package, assembles the bundle, and
# signs it with the sandbox entitlements.
#
#   scripts/build-app.sh [debug|release]
#
# CODESIGN_IDENTITY selects the signing identity. The default "-" is an
# ad-hoc signature, which is enough to run the sandboxed app on this Mac.
set -euo pipefail

cd "${0:A:h}/.."
CONFIGURATION="${1:-release}"
IDENTITY="${CODESIGN_IDENTITY:--}"

# Use full Xcode when it is installed, even if xcode-select points elsewhere.
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

swift build -c "$CONFIGURATION" --product Context
BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"

APP="build/Context.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Context" "$APP/Contents/MacOS/Context"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --options runtime --timestamp=none \
    --entitlements Support/Context.entitlements \
    --sign "$IDENTITY" "$APP"

echo "Built $APP ($CONFIGURATION)"
