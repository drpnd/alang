#!/bin/bash
# The tests of examples/passkey: the server, the page and the iOS app
# build (build.sh, and on a Mac with the iOS SDK build.sh --ios), the
# server answers an authenticator written in Python over HTTP
# (check.py), and the page signs in in Chrome with the virtual
# authenticator of its DevTools (chrome_check.js, with deno; it says so
# when there is no Chrome).
#
#   bash examples/passkey/tests/run.sh [PORT]   (PORT and the one above it;
#                                               18970 without one)
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built with
# the seed (selfhost/seed.sh).  Needs python3; deno for the page.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
PORT="${1:-18970}"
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
case "$DFVM_AS" in
    /*) ;;
    *) DFVM_AS="$PWD/$DFVM_AS" ;;
esac
export ALANG_COMPILER="$COMPILER" DFVM_AS

fails=0
IOS=()
if [ "$(uname -s)" = Darwin ] && xcrun --sdk iphonesimulator --show-sdk-path > /dev/null 2>&1; then
    IOS=(--ios --domain example.org)
fi
if ! bash "$ROOT/examples/passkey/build.sh" ${IOS[@]+"${IOS[@]}"} "$WORK/out" > "$WORK/build.log" 2>&1; then
    cat "$WORK/build.log"
    echo "FAIL: examples/passkey does not build"
    exit 1
fi
if [ ${#IOS[@]} -gt 0 ] && [ ! -x "$WORK/out/Passkey.app/Passkey" ]; then
    echo "FAIL: examples/passkey: the iOS app was not built"
    fails=$((fails + 1))
fi
python3 "$ROOT/examples/passkey/tests/check.py" "$WORK/out" "$PORT" || fails=$((fails + 1))
if command -v deno > /dev/null; then
    deno run -A "$ROOT/examples/passkey/tests/chrome_check.js" "$WORK/out" "$((PORT + 1))" || fails=$((fails + 1))
else
    echo "examples/passkey: no deno, the page in Chrome was left out"
fi
if [ "$fails" = 0 ]; then
    echo "All tests of examples/passkey passed"
else
    echo "FAIL: $fails tests of examples/passkey"
    exit 1
fi
