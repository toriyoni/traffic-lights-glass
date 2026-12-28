# Shared by build, packaging, validation and release scripts.
RELEASE_REPOSITORY="toriyoni/traffic-lights-glass"
RELEASE_APP_NAME="Traffic Lights Glass"
# Keep the installed development identity so preferences and AX access survive.
RELEASE_BUNDLE_ID="app.trafficlightsplus.glass.local"
SPARKLE_KEY_ACCOUNT="app.trafficlightsplus.glass.local"
RELEASE_ARCH="arm64"

require_release_arch() {
    if [[ "$1" != "$RELEASE_ARCH" ]]; then
        echo "Unsupported architecture: $1 (expected $RELEASE_ARCH)" >&2
        return 64
    fi
}
require_release_arch "${TARGET_ARCH:-$RELEASE_ARCH}"

release_feed_url() {
    require_release_arch "${1-$RELEASE_ARCH}" || return 64
    printf 'https://github.com/%s/releases/latest/download/appcast-%s.xml' "$RELEASE_REPOSITORY" "$RELEASE_ARCH"
}
