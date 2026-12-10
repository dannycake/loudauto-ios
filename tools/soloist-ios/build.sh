#!/usr/bin/env bash
# Runs on the Mac. Fetches Spotify's macOS Soloist straight from Spotify (only when its ETag
# changed), makes it an iOS dylib with retag.py, and builds the three shims beside it.
#
#   build.sh ios|ios-sim <out-dir>
#
# The download stays in ~/loudauto-ios/soloist on the Mac: it is never committed or shipped
# anywhere but the user's own phone. <out-dir>/soloist-version.txt holds `soloist --version`
# (its (YYYYMMDD) is the build date; Spotify's builds expire 90 days after it).
set -euo pipefail
platform=${1:?ios or ios-sim}
out=${2:?out dir}
here=$(cd "$(dirname "$0")" && pwd)
case "$platform" in
    ios) sdk=iphoneos; target=arm64-apple-ios17.0 ;;
    ios-sim) sdk=iphonesimulator; target=arm64-apple-ios17.0-simulator ;;
    *) echo "platform: ios or ios-sim" >&2; exit 2 ;;
esac

store="${LOUDAUTO_SOLOIST_STORE:-$HOME/loudauto-ios/soloist}"
url=https://soloist-builds.spotifycdn.com/soloist_release_osx_arm64.tar.gz
mkdir -p "$store" "$out"
etag_of() { tr -d '\r' < "$1" | awk -F': ' 'tolower($1) == "etag" { print $2 }' | tail -n 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fresh=false
if [[ -x "$store/soloist" && -f "$store/.etag" ]] && curl -fsSI --proto '=https' "$url" -o "$tmp/head" \
    && [[ "$(etag_of "$tmp/head")" == "$(cat "$store/.etag")" ]]; then
    fresh=true
fi
if ! $fresh; then
    echo "Downloading Soloist (macOS arm64) from Spotify..."
    curl -fsSL --proto '=https' -D "$tmp/headers" -o "$tmp/s.tar.gz" "$url"
    mkdir "$tmp/x" && tar -xzf "$tmp/s.tar.gz" -C "$tmp/x"
    install -m 755 "$tmp/x/soloist" "$store/soloist"
    for f in THIRD_PARTY_LICENSES.txt CHANGELOG.md; do [[ -f "$tmp/x/$f" ]] && install -m 644 "$tmp/x/$f" "$store/$f"; done
    etag_of "$tmp/headers" > "$store/.etag"
fi
"$store/soloist" --version > "$out/soloist-version.txt"
echo "Soloist: $(cat "$out/soloist-version.txt")"

python3 -I "$here/retag.py" "$store/soloist" "$out/libSoloistCore.dylib" --platform "$platform"

cc() { xcrun -sdk "$sdk" clang -target "$target" -O2 -dynamiclib -compatibility_version 1.0.0 -current_version 1.0.0 "$@"; }
cc -install_name @loader_path/LAcs.dylib -framework CoreFoundation \
    -Wl,-reexport_framework,CoreServices "$here/shims/lacs.c" -o "$out/LAcs.dylib"
cc -install_name @loader_path/LAsec.dylib -Wl,-reexport_framework,Security \
    "$here/shims/lasec.c" -o "$out/LAsec.dylib"
cc -install_name @loader_path/LAcfn.dylib -framework CoreFoundation \
    -Wl,-reexport_framework,CFNetwork "$here/shims/lacfn.c" -o "$out/LAcfn.dylib"
cc -install_name @loader_path/LAat.dylib -Wl,-reexport_framework,AudioToolbox \
    "$here/shims/laat.c" -o "$out/LAat.dylib"
echo "Built into $out: $(cd "$out" && ls | tr '\n' ' ')"
