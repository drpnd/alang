#!/bin/bash
# Build the example web app Life into a folder that any web server can
# serve.
#
#   bash examples/web/build.sh [OUT]        (OUT: /tmp/alang_life)
#   python3 -m http.server -d OUT           (then open http://localhost:8000)
#
# OUT gets life.wasm, the program life.al as a WebAssembly module, and
# with it index.html and the two files of web/ that connect the module
# with the page.
#
# ALANG_COMPILER and DFVM_AS name the self-hosting tools; without them the
# script builds them with the C bootstrap (selfhost/tests/common.sh).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:-/tmp/alang_life}"
mkdir -p "$OUT" || exit 1
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"

fail() {
    echo "build.sh: $*" >&2
    exit 1
}

use_compiler || fail "could not build the compiler with the C bootstrap"
# the program's imports are named from the top of the repository
cd "$ROOT" || exit 1
use_dfvm_as "$WORK" || fail "could not build the DFVM assembler"

compile_asm examples/web/life.al "$WORK/life.dfasm" "$WORK/life.log" \
    || { cat "$WORK/life.log" >&2; fail "life.al did not compile"; }
"$DFVM_AS" "$WORK/life.dfasm" "$OUT/life.wasm" --exec --target=web \
    || fail "the assembler failed"
cp examples/web/index.html web/alang.js web/page.js "$OUT/" || fail "could not copy the page"
echo "$OUT: $(ls "$OUT" | tr '\n' ' ')"
