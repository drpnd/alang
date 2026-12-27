#!/bin/bash
# Build the passkey example: the server, its page and, with --ios, the
# iOS app for the simulator.
#
#   bash examples/passkey/build.sh [--ios] [--domain DOMAIN] [--developer] [OUT]
#
# OUT (default /tmp/alang_passkey) gets
#
#   passkey_server   the server (server.al), for this machine
#   site/            the page: index.html, web.wasm (web.al) and the two
#                    files of web/ that start it
#   Passkey.app      with --ios: the iOS app (ios.al) for the simulator,
#                    with the entitlement webcredentials:DOMAIN when
#                    --domain gives one (--developer adds ?mode=developer:
#                    iOS reads the file of the domain from the domain
#                    itself, not from Apple's cache, on a device whose
#                    Associated Domains Development is on)
#
# Then, in a browser on this machine:
#
#   OUT/passkey_server 8080 --site OUT/site      (open http://localhost:8080)
#
# For the iOS app the server is at the domain over HTTPS: see the README.
# ALANG_COMPILER and DFVM_AS name the tools; without them the script
# builds them with the seed (selfhost/tests/common.sh).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
IOS=0
DOMAIN=""
DEVELOPER=0
OUT=/tmp/alang_passkey
while [ $# -gt 0 ]; do
    case "$1" in
        --ios) IOS=1 ;;
        --domain) DOMAIN="${2:-}"; shift ;;
        --developer) DEVELOPER=1 ;;
        -*) echo "build.sh: unknown option $1" >&2; exit 2 ;;
        *) OUT="$1" ;;
    esac
    shift
done
mkdir -p "$OUT/site" || exit 1
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"

fail() {
    echo "build.sh: $*" >&2
    exit 1
}

use_compiler || fail "could not build the compiler with the seed"
# the programs' imports are named from the top of the repository
cd "$ROOT" || exit 1
use_dfvm_as "$WORK" || fail "could not build the DFVM assembler"

compile_asm examples/passkey/server.al "$WORK/server.dfasm" "$WORK/server.log" \
    || { cat "$WORK/server.log" >&2; fail "server.al did not compile"; }
"$DFVM_AS" "$WORK/server.dfasm" "$OUT/passkey_server" --exec $TARGET_FLAGS || fail "the assembler failed"
compile_asm examples/passkey/web.al "$WORK/web.dfasm" "$WORK/web.log" \
    || { cat "$WORK/web.log" >&2; fail "web.al did not compile"; }
"$DFVM_AS" "$WORK/web.dfasm" "$OUT/site/web.wasm" --exec --target=web || fail "the assembler failed"
cp examples/passkey/index.html "$OUT/site/index.html" || fail "could not copy the page"
cp web/alang.js web/page.js "$OUT/site/" || fail "could not copy the page"

if [ "$IOS" = 1 ]; then
    ENTS=()
    if [ -n "$DOMAIN" ]; then
        mode=""
        [ "$DEVELOPER" = 1 ] && mode="?mode=developer"
        cat > "$OUT/passkey.entitlements" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.developer.associated-domains</key>
    <array>
        <string>webcredentials:$DOMAIN$mode</string>
    </array>
</dict>
</plist>
EOF
        ENTS=(--entitlements "$OUT/passkey.entitlements")
    fi
    "$ROOT/ios/alang-app.sh" --name Passkey --id org.alang.passkey --root "$ROOT" ${ENTS[@]+"${ENTS[@]}"} \
        examples/passkey/ios.al "$OUT" > /dev/null || fail "the iOS app did not build"
fi
echo "$OUT: $(ls "$OUT" | tr '\n' ' ')"
