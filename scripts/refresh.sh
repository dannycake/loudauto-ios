#!/usr/bin/env bash
# Rebuilds LOUDAUTO for iPhone when Spotify has a newer Soloist, from this checkout.
#
#   scripts/refresh.sh            rebuild and install on the iPhone if Soloist changed
#   scripts/refresh.sh --force    rebuild and install regardless
#
# Soloist builds stop working 90 days after Spotify builds them, and the app can't fetch a new
# one itself (iOS only runs signed code), so the fix is a rebuild on the Mac. This asks Spotify
# for the macOS arm64 archive's ETag and compares it with the one of the Soloist installed on the
# iPhone (installed-device in the Mac's folder, written by `scripts/mac.sh run device` once
# the install succeeded; a download whose build or install failed doesn't count). Changed or
# missing: `scripts/mac.sh run device`. Unchanged: it prints when the build on the iPhone
# expires (its `soloist --version` has `build <unix seconds>`; plus 90 days, as the app counts it).
#
# Local, never committed (scripts/local.env): as for mac.sh, LOUDAUTO_MAC_HOST and
# LOUDAUTO_MAC_DIR included.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck disable=SC1091
[[ -f "$ROOT/scripts/local.env" ]] && . "$ROOT/scripts/local.env"
DIR=${LOUDAUTO_MAC_DIR:-loudauto-ios}
HOST=${LOUDAUTO_MAC_HOST:-macbook}
url=https://soloist-builds.spotifycdn.com/soloist_release_osx_arm64.tar.gz
force=false
case "${1:-}" in
    --force) force=true ;;
    "") ;;
    *) echo "usage: refresh.sh [--force]" >&2; exit 2 ;;
esac

rebuild() {
    echo "$1: rebuilding LOUDAUTO for iPhone."
    exec "$ROOT/scripts/mac.sh" run device
}
$force && rebuild "Forced"

# The same ETag parsing as build.sh, so the two compare alike.
etag_of() { tr -d '\r' | awk -F': ' 'tolower($1) == "etag" { print $2 }' | tail -n 1; }
headers=$(curl -fsSI --proto '=https' --max-time 60 "$url") || { echo "Couldn't reach Spotify's download server." >&2; exit 1; }
latest=$(etag_of <<<"$headers")
[[ -n "$latest" ]] || { echo "Spotify's download server sent no ETag." >&2; exit 1; }

# What mac.sh installed on the iPhone: line 1 the ETag of its Soloist download, line 2 its
# `soloist --version`. Empty if nothing was recorded.
installed=$(ssh "$HOST" "cat \$HOME/$DIR/installed-device 2>/dev/null || true")
have=$(sed -n 1p <<<"$installed")
version=$(sed -n 2p <<<"$installed")
[[ -n "$have" && -n "$version" ]] || rebuild "No install on the iPhone recorded yet"
[[ "$have" == "$latest" ]] || rebuild "Spotify has a newer Soloist than the iPhone's"

built=$({ grep -oE '\bbuild [0-9]+\b' <<<"$version" || true; } | head -n1 | grep -oE '[0-9]+' || true)
if [[ -z "$built" ]]; then
    echo "Soloist is up to date (expiry unknown: $version)"
    exit 0
fi
end=$((built + 90 * 86400))
if (( end <= $(date +%s) )); then
    echo "The iPhone's Soloist expired on $(date -u -d "@$end" +%F), and Spotify has no newer build yet." >&2
else
    echo "Soloist is up to date (expires $(date -u -d "@$end" +%F))"
fi
