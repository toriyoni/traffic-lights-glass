#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
source "$ROOT/scripts/release-config.sh"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Info.plist")

APP="$ROOT/.build/package-$RELEASE_ARCH/$RELEASE_APP_NAME.app"
ZIP="$ROOT/build/Traffic-Lights-Glass-$VERSION-$RELEASE_ARCH.zip"

mkdir -p "$ROOT/build"
rm -f "$ZIP"
APP_OUTPUT="$APP" "$ROOT/scripts/build-app.sh"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "$ZIP"
