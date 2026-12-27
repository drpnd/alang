#!/bin/bash
# Build the alang playground into a folder that any web server can serve.
#
#   bash examples/playground/build.sh [OUT]     (OUT: /tmp/alang_playground)
#   python3 -m http.server -d OUT               (then open http://localhost:8000)
#
# The page compiles alang programs and runs them, in the page or on a
# dfvmd daemon (dfvm/daemon/DAEMON.md).  OUT gets the page, the files of
# web/, the compiler and the assembler as WebAssembly modules
# (parser.wasm, dfvm-as.wasm), the example programs and the libraries of
# lib/; and playground.html, the whole page in one file, which also works
# when a browser opens it from a disk.
#
# ALANG_COMPILER and DFVM_AS name the self-hosting tools; without them the
# script builds them with the seed (selfhost/tests/common.sh).
# Needs python3 for playground.html.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:-/tmp/alang_playground}"
mkdir -p "$OUT/programs" "$OUT/lib/graph" || exit 1
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"

fail() {
    echo "build.sh: $*" >&2
    exit 1
}

use_compiler || fail "could not build the compiler with the seed"
cd "$ROOT" || exit 1
use_dfvm_as "$WORK" || fail "could not build the DFVM assembler"

for tool in parser:parser dfvm_as:dfvm-as; do
    compile_asm "selfhost/${tool%:*}.al" "$WORK/tool.dfasm" "$WORK/tool.log" \
        || { cat "$WORK/tool.log" >&2; fail "${tool%:*}.al did not compile"; }
    "$DFVM_AS" "$WORK/tool.dfasm" "$OUT/${tool#*:}.wasm" --exec --target=web --strip \
        || fail "the assembler failed"
done
cp examples/playground/index.html examples/playground/playground.js \
    web/dfvm.js web/dfvm-worker.js web/alang.js "$OUT/" \
    && cp examples/playground/programs/*.al "$OUT/programs/" \
    && cp lib/*.al "$OUT/lib/" && cp lib/graph/*.al "$OUT/lib/graph/" || fail "could not copy the page"
python3 examples/playground/single.py "$OUT" "$OUT/playground.html" || fail "could not write playground.html"
echo "$OUT: $(ls "$OUT" | tr '\n' ' ')"
