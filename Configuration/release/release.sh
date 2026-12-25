#!/bin/bash
# Builds Boring Notch Display with Xcode and packs it into a disk image.
#
#   release.sh <version> [output folder]           to give to others
#   release.sh <version> [output folder] --mine    for your own Mac: a new build keeps the permissions of the last one
#
# The build number comes from the version: 3.1.2 is build 312.
# Set SIGN_IDENTITY to sign with a "Developer ID Application" certificate. Without one, macOS asks people to confirm
# the first start in System Settings (README, "Opening it the first time").
# With "dmgbuild" installed (pip install dmgbuild) the disk image gets a window with a picture; without it, a plain one.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
VERSION="${1:?Which version? For example: release.sh 3.0.0}"
OUT="${2:-$REPO/build}"
MINE="${3:-}"
BUILD="$(echo "$VERSION" | awk -F. '{ printf "%d%d%d", $1, $2, $3 }')"
NAME="Boring Notch Display"
BUNDLE_ID="${BUNDLE_ID:-local.boringnotch.display}"
SOURCE="${SOURCE:-https://github.com/AarnavBaddam/boring.notch}"
IDENTITY="${SIGN_IDENTITY:--}"
DERIVED="${DERIVED_DATA:-$OUT/work}"

mkdir -p "$OUT"
echo "Building $NAME $VERSION ($BUILD)"
xcodebuild -project "$REPO/boringNotch.xcodeproj" -scheme boringNotch -configuration Release \
    -derivedDataPath "$DERIVED" -destination 'generic/platform=macOS' ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
    MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    -skipMacroValidation -skipPackagePluginValidation build > "$OUT/build.log" 2>&1 \
    || { grep -E "error:" "$OUT/build.log" | sort -u >&2; echo "The build failed, see $OUT/build.log" >&2; exit 1; }

# Its own name and identifier, so it never touches the official app or its settings.
APP="$OUT/$NAME.app"
rm -rf "$APP"
ditto "$DERIVED/Build/Products/Release/boringNotch.app" "$APP"
PLIST="$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$PLIST"
plutil -replace CFBundleDisplayName -string "$NAME" "$PLIST"
plutil -replace CFBundleName -string "$NAME" "$PLIST"
# An official update would replace this app and drop its changes. New versions are looked up at the source instead.
plutil -remove SUFeedURL "$PLIST"
plutil -replace SUEnableAutomaticChecks -bool NO "$PLIST"
plutil -replace NotchSource -string "$SOURCE" "$PLIST"
cp "$REPO/LICENSE" "$APP/Contents/Resources/LICENSE.txt"
cp "$REPO/THIRD_PARTY_LICENSES" "$APP/Contents/Resources/THIRD_PARTY_LICENSES.txt"

ENTITLEMENTS="$(mktemp)"
trap 'rm -f "$ENTITLEMENTS"' EXIT
sed "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/" "$REPO/boringNotch/boringNotch.entitlements" > "$ENTITLEMENTS"
HARDENED=()
[ "$IDENTITY" = - ] || HARDENED=(--options runtime --timestamp)
sign() { codesign --force --sign "$IDENTITY" ${HARDENED[@]+"${HARDENED[@]}"} "$@" 2>&1 | { grep -v "replacing existing signature" || true; }; }
xattr -cr "$APP"
for item in "$APP"/Contents/Frameworks/*.framework; do sign --deep "$item"; done
sign "$APP/Contents/Resources/MediaRemoteAdapterTestClient"
sign --entitlements "$REPO/BoringNotchXPCHelper/BoringNotchXPCHelper.entitlements" "$APP/Contents/XPCServices/BoringNotchXPCHelper.xpc"
if [ "$MINE" = --mine ]; then
    # Without a certificate, macOS knows an app by the hash of one build, and every new build loses Accessibility and the
    # rest. Going by the name alone keeps them, but any app could take that name: only for a Mac that is yours.
    sign -r="designated => identifier \"$BUNDLE_ID\"" --entitlements "$ENTITLEMENTS" "$APP"
else
    sign --entitlements "$ENTITLEMENTS" "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/boringNotch"))"
[ "$MINE" = --mine ] && exit 0

DMG="$OUT/Boring-Notch-Display.dmg"
rm -f "$DMG"
if command -v dmgbuild > /dev/null; then
    dmgbuild -s "$HERE/dmg.py" -D app="$APP" -D picture="$HERE/dmg.tiff" "$NAME" "$DMG" > /dev/null
else
    STAGE="$(mktemp -d)"
    ditto "$APP" "$STAGE/$NAME.app"
    ln -s /Applications "$STAGE/Applications"
    hdiutil create -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov -quiet "$DMG"
    rm -rf "$STAGE"
fi
[ "$IDENTITY" = - ] || codesign --force --sign "$IDENTITY" --timestamp "$DMG"
hdiutil verify -quiet "$DMG"
echo "Packed $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
shasum -a 256 "$DMG" | tee "$DMG.sha256"
