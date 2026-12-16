#!/bin/bash
# Build the example of a graph over daemons and a page into a folder that
# any web server can serve.
#
#   bash dfvm/daemon/build.sh DIR && DIR/dfvmd    (prints where its token is)
#   bash examples/graph/build.sh [OUT]            (OUT: /tmp/alang_graph)
#   python3 -m http.server -b 127.0.0.1 -d OUT    (then open http://localhost:8000)
#
# The page asks for the address and the token of the daemon, and of a
# second one if there is one.
#
# ALANG_COMPILER and DFVM_AS name the self-hosting tools; without them the
# script builds them with the C bootstrap (selfhost/tests/common.sh).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:-/tmp/alang_graph}"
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

# the daemon and the page both translate this one
compile_asm examples/graph/mandel.al "$OUT/mandel.dfasm" "$WORK/log" \
    || { cat "$WORK/log" >&2; fail "mandel.al did not compile"; }
compile_asm selfhost/dfvm_as.al "$WORK/as.dfasm" "$WORK/log" \
    || { cat "$WORK/log" >&2; fail "dfvm_as.al did not compile"; }
"$DFVM_AS" "$WORK/as.dfasm" "$OUT/dfvm-as.wasm" --exec --target=web --strip \
    || fail "the assembler failed"
cp examples/graph/index.html web/*.js "$OUT/" || fail "could not copy the page"
echo "$OUT: $(ls "$OUT" | tr '\n' ' ')"
