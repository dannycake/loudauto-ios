#!/usr/bin/env bash
# Builds LOUDAUTO for iPhone on your Mac and runs it, from this checkout.
#
#   scripts/mac.sh run sim|device    build, install and launch
#   scripts/mac.sh build sim|device  build only
#   scripts/mac.sh test sim          the unit tests, on the simulator
#
# It mirrors this repository, the loudauto submodule included, into the Mac's folder
# (~/loudauto-ios/src by default), then there: downloads Soloist from Spotify and makes its dylib
# (tools/soloist-ios/build.sh; the download stays in ~/loudauto-ios/soloist), builds the engine
# (crates/loudauto-ios) for the target at the repository's root, and builds the app with
# XcodeGen. After an install on the iPhone it records the Soloist that went in (its download's
# ETag and `soloist --version`) in installed-device in the Mac's folder, for scripts/refresh.sh.
#
# Local, never committed (scripts/local.env):
#   LOUDAUTO_TEAM, LOUDAUTO_DEVICE, LOUDAUTO_SIM   signing team, iPhone and simulator ids
#   LOUDAUTO_SOLOIST_OP_REF   the 1Password reference (op://vault/item/field) of the Soloist API
#                             key; unset: no key is read, and the Mac's previous one is reused
#   LOUDAUTO_MAC_HOST         the Mac's ssh host (default macbook)
#   LOUDAUTO_MAC_DIR          the folder in the Mac's home to build in (default loudauto-ios)
#   LOUDAUTO_MAC_RUN          the command that runs a signed build on the Mac (default: ssh to
#                             LOUDAUTO_MAC_HOST; signing then needs the Mac's login keychain
#                             unlocked). A helper that unlocks it first takes the remote command
#                             as its one argument and gets the host as MACBOOK_HOST.
# The Soloist API key comes from 1Password at each build and goes only into the Mac's build
# folders and the app.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck disable=SC1091
[[ -f "$ROOT/scripts/local.env" ]] && . "$ROOT/scripts/local.env"
DIR=${LOUDAUTO_MAC_DIR:-loudauto-ios}
HOST=${LOUDAUTO_MAC_HOST:-macbook}
action=${1:?run, build or test}
where=${2:?sim or device}
case "$where" in
    sim) platform=ios-sim; triple=aarch64-apple-ios-sim; out="out-sim"; products=Debug-iphonesimulator ;;
    device) platform=ios; triple=aarch64-apple-ios; out="out-ios"; products=Debug-iphoneos ;;
    *) echo "sim or device" >&2; exit 2 ;;
esac

# The whole repository, submodule included, in one folder on the Mac. (The Mac's older rust/, ios/
# and tools/ folders, from before this layout, are no longer used.)
rsync -a --delete --exclude target/ --exclude .git --exclude 'ios/*/build/' --exclude '*.xcodeproj' \
    --exclude .codegraph/ --exclude /scripts/local.env "$ROOT/" "$HOST:$DIR/src/"

# Tests never start Soloist: no key, and no 1Password prompt.
key=""
if [[ "$action" != test && -n "${LOUDAUTO_SOLOIST_OP_REF:-}" ]]; then
    key=$(timeout 60 op read "$LOUDAUTO_SOLOIST_OP_REF" 2>/dev/null) || true
fi
if [[ "$action" == test ]]; then
    :
elif [[ -n "$key" ]]; then
    printf '%s\n' "$key" | ssh "$HOST" "umask 077; mkdir -p \$HOME/$DIR/$out; cat > \$HOME/$DIR/$out/soloist-key"
else
    why="No Soloist key from 1Password (is it locked?)"
    [[ -n "${LOUDAUTO_SOLOIST_OP_REF:-}" ]] || why="LOUDAUTO_SOLOIST_OP_REF isn't set (scripts/local.env)"
    if ssh "$HOST" "test -s \$HOME/$DIR/$out/soloist-key"; then
        echo "$why; the build reuses the key from the previous one on the Mac." >&2
    else
        echo "$why, and the Mac has none from before: building without one." >&2
    fi
fi
unset key

if [[ "$where" == sim ]]; then
    destination="platform=iOS Simulator,id=${LOUDAUTO_SIM:?}"
    signing="CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual"
    run=(ssh "$HOST")
else
    destination="id=${LOUDAUTO_DEVICE:?}"
    signing="DEVELOPMENT_TEAM=${LOUDAUTO_TEAM:?} -allowProvisioningUpdates -allowProvisioningDeviceRegistration"
    # Signing needs the Mac's login keychain unlocked: plain ssh when it is, or a helper of your
    # own (LOUDAUTO_MAC_RUN) that unlocks it first.
    if [[ -n "${LOUDAUTO_MAC_RUN:-}" ]]; then
        run=(env MACBOOK_HOST="$HOST" "$LOUDAUTO_MAC_RUN")
    else
        run=(ssh "$HOST")
    fi
fi

"${run[@]}" "set -euo pipefail; cd \$HOME/$DIR/src; . \"\$HOME/.cargo/env\"
    bash tools/soloist-ios/build.sh $platform \$HOME/$DIR/$out >/dev/null
    # The ETag of the Soloist download this build uses (build.sh's store), for the install record.
    etag=\$(cat \"\${LOUDAUTO_SOLOIST_STORE:-\$HOME/loudauto-ios/soloist}/.etag\" 2>/dev/null || true)
    # A failed cargo build fails the script (pipefail); only grep matching nothing is fine.
    cargo +1.99.1 build --release --target $triple -p loudauto-ios 2>&1 | { grep -E '^(error|warning: unused)|Finished' || true; }
    cd ios/LOUDAUTO && xcodegen generate --quiet
    common=(-project LOUDAUTO.xcodeproj -scheme LOUDAUTO -configuration Debug -destination '$destination'
        -derivedDataPath build SOLOIST_OUT=\$HOME/$DIR/$out RUST_LIB_DIR=\$HOME/$DIR/src/target/$triple/release $signing)
    case $action in
    # A filter that matches nothing (a quiet, clean build) must not end the script.
    test) xcodebuild test \"\${common[@]}\" 2>&1 | { grep -E '✔|✘|error:|Test run|\\*\\* TEST' || true; } | tail -40 ;;
    build|run) xcodebuild build -quiet \"\${common[@]}\" 2>&1 | { grep -vE 'IDERunDestination|Run script build phase' || true; } | tail -20 ;;
    esac
    [[ $action == run ]] || exit 0
    if [[ $where == sim ]]; then
        xcrun simctl boot $LOUDAUTO_SIM 2>/dev/null || true
        xcrun simctl bootstatus $LOUDAUTO_SIM -b >/dev/null
        xcrun simctl install $LOUDAUTO_SIM build/Build/Products/$products/LOUDAUTO.app
        xcrun simctl terminate $LOUDAUTO_SIM to.skunk.loudauto 2>/dev/null || true
        xcrun simctl launch $LOUDAUTO_SIM to.skunk.loudauto
    else
        xcrun devicectl device install app --device $LOUDAUTO_DEVICE build/Build/Products/$products/LOUDAUTO.app >/dev/null
        # What is on the iPhone now, for scripts/refresh.sh: the ETag, then soloist --version.
        printf '%s\\n' \"\$etag\" \"\$(cat \$HOME/$DIR/$out/soloist-version.txt)\" > \$HOME/$DIR/installed-device
        echo installed
        xcrun devicectl device process launch --device $LOUDAUTO_DEVICE to.skunk.loudauto >/dev/null && echo launched
    fi"
