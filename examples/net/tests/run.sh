#!/bin/bash
# The tests of examples/net: every program builds, the two apps that use
# the notes server build for the web and for the iOS simulator, and the
# programs talk to each other on this machine (check.py).
#
#   bash examples/net/tests/run.sh [PORT]      (PORT and the four above it;
#                                              18960 without one)
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built with
# the seed (selfhost/seed.sh).  Needs python3.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
PORT="${1:-18960}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"
if ! use_compiler || ! use_dfvm_as "$WORK"; then
    echo "run.sh: could not build the tools (set ALANG_COMPILER and DFVM_AS)" >&2
    exit 1
fi
case "$COMPILER" in
    /*) ;;
    *) COMPILER="$PWD/$COMPILER" ;;
esac

fails=0
# build SOURCE OUT FLAGS...: from the top of the repository, where the
# imports are
build() {
    local source="$1" out="$2"
    shift 2
    if ! (cd "$ROOT" && "$COMPILER" "$source" "$out.dfasm") > "$out.log" 2>&1 \
        || ! "$DFVM_AS" "$out.dfasm" "$out" "$@" >> "$out.log" 2>&1; then
        cat "$out.log"
        echo "FAIL: $source does not build"
        fails=$((fails + 1))
        return 1
    fi
    if [ -s "$out.log" ]; then
        cat "$out.log"
        echo "FAIL: $source builds with warnings"
        fails=$((fails + 1))
    fi
}
for name in udp_echo quic_echo smtp_mail http_get notes_server; do
    build "examples/net/$name.al" "$WORK/$name" --exec $TARGET_FLAGS
done
# the apps of the notes server: the page and, on a Mac, the iOS app
build examples/web/notes.al "$WORK/notes.wasm" --exec --target=web
if [ "$(uname -s)" = Darwin ]; then
    build examples/ios/notes.al "$WORK/notes.o" --object --target=ios-simulator
fi
if [ "$fails" = 0 ]; then
    python3 "$ROOT/examples/net/tests/check.py" "$WORK" "$PORT" "$ROOT/lib/tests/tls" || fails=$((fails + 1))
fi
if [ "$fails" = 0 ]; then
    echo "All tests of examples/net passed"
else
    echo "$fails test(s) of examples/net failed"
    exit 1
fi
