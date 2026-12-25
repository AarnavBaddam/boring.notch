#!/bin/bash
# Builds a separate, locally signed copy of Boring Notch with only Apple's Command Line Tools (no Xcode).
#
#   build.sh [output-folder]
#
# Compiled assets that need Xcode (icons, translations) come from "base", saved from the official 2.7.3 release.
# The copy has its own bundle identifier, so it never touches the official app or its settings.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
OUT="${1:-$REPO/build}"
WORK="${WORK_DIR:-$REPO/build/work}"
BASE="$HERE/base"
NAME="${APP_NAME:-Boring Notch Display}"
BUNDLE_ID="${BUNDLE_ID:-local.boringnotch.display}"

[ -f "$BASE/Contents/Info.plist" ] || { echo "Missing $BASE" >&2; exit 1; }

# SwiftUI in the macOS 27 SDK needs a macro plugin that only ships with Xcode; the 26 SDK does not.
if [ -z "${SDKROOT:-}" ]; then
    SDKROOT="$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.*.sdk 2>/dev/null | sort -V | tail -1)"
    [ -n "$SDKROOT" ] || { echo "No macOS 26 SDK found in the Command Line Tools" >&2; exit 1; }
fi
export SDKROOT

# #Preview blocks need another Xcode-only macro plugin, so compile without them.
strip_previews() {
    awk '/^#Preview/ { skip = 1; depth = 0; seen = 0 }
         skip { o = gsub(/\{/, "{"); c = gsub(/\}/, "}"); depth += o - c; if (o) seen = 1
                if (seen && depth <= 0) skip = 0; next }
         { print }' "$1"
}
stage() {
    local from="$1" to="$2" file
    mkdir -p "$to"
    (cd "$from" && find . -name '*.swift') | while read -r file; do
        mkdir -p "$to/$(dirname "$file")"
        strip_previews "$from/$file" > "$to/$file.new"
        # Keep timestamps of unchanged files so rebuilds stay incremental.
        if cmp -s "$to/$file.new" "$to/$file"; then rm "$to/$file.new"; else mv "$to/$file.new" "$to/$file"; fi
    done
    (cd "$to" && find . -name '*.swift') | while read -r file; do [ -f "$from/$file" ] || [ "$file" = ./GeneratedAssets.swift ] || rm "$to/$file"; done
}
mkdir -p "$WORK"
cp "$HERE/Package.swift" "$WORK/"
cp "$REPO/boringNotch.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" "$WORK/"
stage "$REPO/boringNotch" "$WORK/Sources/App"
stage "$REPO/BoringNotchXPCHelper" "$WORK/Sources/Helper"

# Drop files the Xcode target does not compile ("private" is a synced folder, so it has no entries).
(cd "$WORK/Sources/App" && find . -name '*.swift' ! -path './private/*' ! -name GeneratedAssets.swift) | while read -r file; do
    grep -qF "/* $(basename "$file") in Sources */" "$REPO/boringNotch.xcodeproj/project.pbxproj" || rm "$WORK/Sources/App/$file"
done

# Its object file would overwrite the one for models/Constants.swift on a case-insensitive disk.
mv "$WORK/Sources/App/strings/constants.swift" "$WORK/Sources/App/strings/StringConstants.swift"

# Xcode generates these names from the asset catalog.
{
    echo "import SwiftUI"
    echo "extension ImageResource {"
    find "$REPO/boringNotch" -name '*.imageset' -exec basename {} .imageset \; | sort -u | grep -E '^[A-Za-z][A-Za-z0-9]*$' | while read -r name; do
        first="$(printf '%s' "${name:0:1}" | tr '[:upper:]' '[:lower:]')"
        echo "    static let $first${name:1} = ImageResource(name: \"$name\", bundle: .main)"
    done
    echo "}"
} > "$WORK/assets.swift"
cmp -s "$WORK/assets.swift" "$WORK/Sources/App/GeneratedAssets.swift" || cp "$WORK/assets.swift" "$WORK/Sources/App/GeneratedAssets.swift"

swift package --package-path "$WORK" resolve
{ grep -rlE '^#Preview' "$WORK/.build/checkouts" --include='*.swift' || true; } | while read -r file; do
    strip_previews "$file" > "$WORK/stripped.swift"
    chmod u+w "$file"
    cat "$WORK/stripped.swift" > "$file"
done
# Command-line builds look for a package's resources beside "Contents", where a signed app can't keep them,
# and crash when they aren't there. Point the one package that needs its own at "Resources".
SHORTCUTS="$WORK/.build/checkouts/KeyboardShortcuts/Sources/KeyboardShortcuts/Utilities.swift"
chmod u+w "$SHORTCUTS"
sed -i '' 's/bundle: \.module,/bundle: Bundle.main.url(forResource: "KeyboardShortcuts_KeyboardShortcuts", withExtension: "bundle").flatMap(Bundle.init(url:)) ?? .main,/' "$SHORTCUTS"
! grep -q 'bundle: \.module' "$SHORTCUTS" || { echo "KeyboardShortcuts still uses Bundle.module" >&2; exit 1; }
swift build --package-path "$WORK" -c release --build-system native
BIN="$(swift build --package-path "$WORK" -c release --build-system native --show-bin-path)"

# Assemble next to the destination, then swap in.
APP="$OUT/$NAME.app"
NEW="$OUT/.$NAME.new"
mkdir -p "$OUT"
rm -rf "$NEW"
ditto "$BASE" "$NEW"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/XPCServices/BoringNotchXPCHelper.xpc/Contents/MacOS"
rm -rf "$NEW/Contents/_CodeSignature"
XPC="$NEW/Contents/XPCServices/BoringNotchXPCHelper.xpc"
cp "$BIN/boringNotch" "$NEW/Contents/MacOS/boringNotch"
cp "$BIN/BoringNotchXPCHelper" "$XPC/Contents/MacOS/BoringNotchXPCHelper"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$NEW/Contents/MacOS/boringNotch" 2>/dev/null || true

PLIST="$NEW/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$PLIST"
plutil -replace CFBundleDisplayName -string "$NAME" "$PLIST"
plutil -replace CFBundleName -string "$NAME" "$PLIST"
# An official update would replace this copy and drop its changes.
plutil -remove SUFeedURL "$PLIST"
plutil -replace NSAppleEventsUsageDescription -string "This lets the notch control Spotify and Music, show you the right Terminal tab, and read your unread mail for the brief if you turn that on." "$PLIST"
plutil -replace NSMicrophoneUsageDescription -string "The notch listens while you dictate and turns what you say into text. No recording is kept." "$PLIST"
plutil -replace SUEnableAutomaticChecks -bool NO "$PLIST"
# The helper reads the usage limits with Claude Code's own sign-in, which only the user's login session can see.
plutil -replace XPCService.JoinExistingSession -bool YES "$XPC/Contents/Info.plist"

ENTITLEMENTS="$WORK/app.entitlements"
sed "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/" "$REPO/boringNotch/boringNotch.entitlements" > "$ENTITLEMENTS"
xattr -cr "$NEW"
for item in "$NEW"/Contents/Frameworks/*.framework; do codesign --force --deep --sign - "$item"; done
codesign --force --sign - "$NEW/Contents/Resources/MediaRemoteAdapterTestClient"
# Without a certificate, macOS would know this app only by the hash of one build, and every rebuild would lose
# Accessibility and the other permissions. Naming the identifier as its identity keeps them.
codesign --force --sign - --entitlements "$REPO/BoringNotchXPCHelper/BoringNotchXPCHelper.entitlements" "$XPC"
codesign --force --sign - -r="designated => identifier \"$BUNDLE_ID\"" --entitlements "$ENTITLEMENTS" "$NEW"
codesign --verify --deep --strict "$NEW"

rm -rf "$APP"
mv "$NEW" "$APP"
echo "Built $APP"
