#!/bin/bash
# Build the browser test of lib/web.al and web/page.js into a folder.
#
#   bash lib/tests/web_test.sh [OUT]        (OUT: /tmp/alang_web_test)
#   deno run -A lib/tests/web_serve.js OUT  (then open http://127.0.0.1:8000)
#
# web_serve.js serves the files and a WebSocket at /echo that sends every
# message back, which the test of web_ws needs.
#
# The page says "N of N checks passed" when all is well.  ALANG_COMPILER
# and DFVM_AS name the self-hosting tools, as for the other tests.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:-/tmp/alang_web_test}"
mkdir -p "$OUT" || exit 1
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"

use_compiler || exit 1
cd "$ROOT" || exit 1
use_dfvm_as "$WORK" || exit 1
compile_asm lib/tests/web_test.al "$WORK/web_test.dfasm" "$WORK/web_test.log" \
    || { cat "$WORK/web_test.log" >&2; exit 1; }
"$DFVM_AS" "$WORK/web_test.dfasm" "$OUT/web_test.wasm" --exec --target=web || exit 1
cp web/alang.js web/page.js "$OUT/" || exit 1
cp lib/tests/web_test.html "$OUT/index.html" || exit 1
echo "hello from the server" > "$OUT/hello.txt"
echo "$OUT: $(ls "$OUT" | tr '\n' ' ')"
