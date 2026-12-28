#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
source "$ROOT/scripts/release-config.sh"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Info.plist")

APP="$ROOT/.build/package-$RELEASE_ARCH/$RELEASE_APP_NAME.app"
STAGE="$ROOT/.build/dmg-root-$RELEASE_ARCH"
DMG="$ROOT/build/Traffic-Lights-Glass-$VERSION-$RELEASE_ARCH.dmg"

mkdir -p "$ROOT/build"
rm -f "$DMG"
APP_OUTPUT="$APP" "$ROOT/scripts/build-app.sh"

rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$RELEASE_APP_NAME.app"
ln -s /Applications "$STAGE/Applications"

hdiutil create \
    -volname "$RELEASE_APP_NAME ($RELEASE_ARCH)" \
    -srcfolder "$STAGE" \
    -format UDZO \
    -ov \
    "$DMG"

echo "$DMG"
