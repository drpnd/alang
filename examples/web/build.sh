#!/bin/bash
# Build an example web app into a folder that a web server serves.
#
#   bash examples/web/build.sh [--app life|notes] [OUT]   (OUT: /tmp/alang_APP)
#
# life (the default) is Conway's Game of Life, which any web server can
# serve:
#
#   python3 -m http.server -d OUT           (then open http://localhost:8000)
#
# notes is a list of notes that a server keeps: its page talks to
# examples/net/notes_server.al, which also serves the folder:
#
#   notes_server 8080 127.0.0.1 OUT         (then open http://127.0.0.1:8080)
#
# OUT gets APP.wasm, the program APP.al as a WebAssembly module, and with
# it index.html (life.html or notes.html) and the two files of web/ that
# connect the module with the page.
#
# ALANG_COMPILER and DFVM_AS name the self-hosting tools; without them the
# script builds them with the seed (selfhost/tests/common.sh).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP=life
if [ "${1:-}" = "--app" ]; then
    APP="${2:-}"
    shift 2
fi
case "$APP" in
    life|notes) ;;
    *) echo "build.sh: --app is life or notes" >&2; exit 2 ;;
esac
OUT="${1:-/tmp/alang_$APP}"
mkdir -p "$OUT" || exit 1
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"

fail() {
    echo "build.sh: $*" >&2
    exit 1
}

use_compiler || fail "could not build the compiler with the seed"
# the program's imports are named from the top of the repository
cd "$ROOT" || exit 1
use_dfvm_as "$WORK" || fail "could not build the DFVM assembler"

compile_asm "examples/web/$APP.al" "$WORK/$APP.dfasm" "$WORK/$APP.log" \
    || { cat "$WORK/$APP.log" >&2; fail "$APP.al did not compile"; }
"$DFVM_AS" "$WORK/$APP.dfasm" "$OUT/$APP.wasm" --exec --target=web \
    || fail "the assembler failed"
cp "examples/web/$APP.html" "$OUT/index.html" || fail "could not copy the page"
cp web/alang.js web/page.js "$OUT/" || fail "could not copy the page"
echo "$OUT: $(ls "$OUT" | tr '\n' ' ')"
