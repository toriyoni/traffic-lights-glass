#!/bin/zsh
# Upload an already validated release as a draft. Publishing is a separate action.
set -euo pipefail
ROOT="${0:A:h:h}"
source "$ROOT/scripts/release-config.sh"
cd "$ROOT"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Info.plist)
TAG="v$VERSION"
OUT="$ROOT/build/releases/$TAG"
[[ -d "$OUT" ]]
[[ "$(cat "$OUT/SOURCE_COMMIT.txt")" == "$(git rev-parse HEAD)" ]] || { echo "Package source differs from HEAD" >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]]
[[ "$(git rev-parse "$TAG^{commit}")" == "$(git rev-parse HEAD)" ]]
NAME="Traffic-Lights-Glass-$VERSION-$RELEASE_ARCH"
"$ROOT/scripts/validate-appcast.sh" "$OUT/appcast-$RELEASE_ARCH.xml" "$OUT/$NAME.zip" "$RELEASE_ARCH" "$VERSION" "$BUILD" \
    "https://github.com/$RELEASE_REPOSITORY/releases/download/$TAG/$NAME.zip"
"$ROOT/scripts/validate-release-asset.sh" "$OUT/$NAME.zip" "$RELEASE_ARCH" "$VERSION" "$BUILD"
(
    cd "$OUT"
    shasum -a 256 -- "$NAME.zip" "$NAME.dmg" "appcast-$RELEASE_ARCH.xml" | cmp - SHA256SUMS.txt
)
# Compare against the actual public update channel before allowing an upload.
PREVIOUS=$(mktemp)
trap 'rm -f "$PREVIOUS"' EXIT
HTTP_CODE=$(curl --fail-with-body --silent --show-error --location --output "$PREVIOUS" --write-out '%{http_code}' "$(release_feed_url)" || true)
case "$HTTP_CODE" in
    200)
        PREVIOUS_BUILD=$(xmllint --xpath 'string((//*[local-name()="item"]/*[local-name()="version"])[1])' "$PREVIOUS")
        [[ "$PREVIOUS_BUILD" == <-> && "$BUILD" -gt "$PREVIOUS_BUILD" ]] || { echo "Build number must increase" >&2; exit 1; }
        ;;
    404) [[ "$VERSION" == "1.0.0" && "$BUILD" == "10" ]] ;;
    *) echo "Cannot verify the previous update channel (HTTP $HTTP_CODE)" >&2; exit 1 ;;
esac
gh release create "$TAG" --repo "$RELEASE_REPOSITORY" --verify-tag --draft \
    --title "$RELEASE_APP_NAME $VERSION" --notes-file "$OUT/RELEASE_NOTES.md" \
    "$OUT/$NAME.zip" "$OUT/$NAME.dmg" "$OUT/appcast-$RELEASE_ARCH.xml" "$OUT/SHA256SUMS.txt"
