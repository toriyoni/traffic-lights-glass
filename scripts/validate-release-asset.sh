#!/bin/zsh
set -euo pipefail

if [[ $# -ne 4 ]]; then
    echo "Usage: $0 <zip> <arm64> <version> <build>" >&2
    exit 64
fi

ZIP="$1"
ARCH="$2"
EXPECTED_VERSION="$3"
EXPECTED_BUILD="$4"

ROOT="${0:A:h:h}"
source "$ROOT/scripts/release-config.sh"
require_release_arch "$ARCH"
EXPECTED_FEED="$(release_feed_url)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

ditto -x -k "$ZIP" "$TMP"
APP="$TMP/$RELEASE_APP_NAME.app"
if [[ ! -d "$APP" ]]; then
    echo "No application bundle found in $ZIP" >&2
    exit 1
fi

INFO="$APP/Contents/Info.plist"
BINARY="$APP/Contents/MacOS/TrafficLightsPlus"
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"

[[ "$(plutil -extract CFBundleShortVersionString raw "$INFO")" == "$EXPECTED_VERSION" ]]
[[ "$(plutil -extract CFBundleVersion raw "$INFO")" == "$EXPECTED_BUILD" ]]
[[ "$(plutil -extract LSMinimumSystemVersion raw "$INFO")" == "13.0" ]]
[[ "$(plutil -extract SUFeedURL raw "$INFO")" == "$EXPECTED_FEED" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$INFO")" == "$RELEASE_BUNDLE_ID" ]]
[[ "$(plutil -extract SUPublicEDKey raw "$INFO")" == "$(plutil -extract SUPublicEDKey raw "$ROOT/Info.plist")" ]]
[[ "$(plutil -extract SURequireSignedFeed raw "$INFO")" == "true" ]]
[[ "$(plutil -extract SUVerifyUpdateBeforeExtraction raw "$INFO")" == "true" ]]
[[ -d "$FRAMEWORK" ]]

[[ "$(lipo -archs "$BINARY")" == "$RELEASE_ARCH" ]]
[[ "$(lipo -archs "$FRAMEWORK/Versions/B/Sparkle")" == "$RELEASE_ARCH" ]]
while IFS= read -r -d $'\0' executable; do
    architectures=$(lipo -archs "$executable" 2>/dev/null || true)
    [[ -z "$architectures" || "$architectures" == "$RELEASE_ARCH" ]] || {
        echo "Unexpected architecture in $executable: $architectures" >&2
        exit 1
    }
done < <(find "$FRAMEWORK" -type f -print0)
otool -L "$BINARY" | grep -q '@rpath/Sparkle.framework/Versions/B/Sparkle'
otool -l "$BINARY" | grep -q '@executable_path/../Frameworks'
codesign --verify --deep --strict "$APP"

echo "Validated $ZIP ($ARCH, $EXPECTED_VERSION build $EXPECTED_BUILD)"
