#!/bin/bash
# Packs the app made by build.sh into a drag-to-Applications disk image.
#   make-dmg.sh [folder-with-the-app]
set -euo pipefail
OUT="${1:-$(cd "$(dirname "$0")/../.." && pwd)/build}"
NAME="Boring Notch Display"
APP="$OUT/$NAME.app"
codesign --verify --deep --strict "$APP"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov -quiet "$OUT/$NAME.dmg"
hdiutil verify -quiet "$OUT/$NAME.dmg"
echo "Built $OUT/$NAME.dmg"
