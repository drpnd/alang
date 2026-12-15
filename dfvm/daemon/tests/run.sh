#!/bin/bash
# Tests of the daemon dfvmd (check.py) and, with deno, of web/dfvm.js,
# which runs the same programs in this process as WebAssembly and on the
# daemon as machine code (hosts_test.js).
#
#   bash dfvm/daemon/tests/run.sh [PORT]        (PORT: 18486)
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built on macOS
# with the C bootstrap.  Needs python3.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
PORT="${1:-18486}"
WORK="$(mktemp -d)"
DAEMON=
trap '[ -z "$DAEMON" ] || kill "$DAEMON"; rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"
if ! use_compiler || ! use_dfvm_as "$WORK"; then
    echo "run.sh: could not build the tools (set ALANG_COMPILER and DFVM_AS)" >&2
    exit 1
fi
cd "$ROOT" || exit 1
export ALANG_COMPILER="$COMPILER" DFVM_AS

bash dfvm/daemon/build.sh "$WORK/bin" > "$WORK/log" 2>&1 \
    || { cat "$WORK/log"; echo "FAIL: dfvmd does not build"; exit 1; }
for t in dfvm/daemon/tests/prog selfhost/parser selfhost/dfvm_as; do
    compile_asm "$t.al" "$WORK/$(basename "$t").dfasm" "$WORK/log" \
        || { cat "$WORK/log"; echo "FAIL: $t.al does not compile"; exit 1; }
done

fails=0
python3 dfvm/daemon/tests/check.py "$WORK/bin/dfvmd" "$WORK/bin/dfvm-as" \
    "$WORK/prog.dfasm" "$WORK/parser.dfasm" "$PORT" || fails=1

if command -v deno > /dev/null; then
    mkdir "$WORK/web"
    cp web/*.js "$WORK/web/"
    for part in parser:parser dfvm_as:dfvm-as; do
        "$DFVM_AS" "$WORK/${part%:*}.dfasm" "$WORK/web/${part#*:}.wasm" --exec --target=web --strip || fails=1
    done
    "$WORK/bin/dfvmd" --dir "$WORK/home" --port "$PORT" 2> "$WORK/daemon.log" &
    DAEMON=$!
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        grep -q "token is in" "$WORK/daemon.log" && break
        sleep 0.2
    done
    deno run --no-config -A dfvm/daemon/tests/hosts_test.js "$WORK/web" "http://127.0.0.1:$PORT" "$(cat "$WORK/home/token")" || fails=1
else
    echo "SKIP: hosts_test.js (no deno)"
fi
[ "$fails" = 0 ] && echo "All tests of dfvmd passed"
exit "$fails"
