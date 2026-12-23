#!/bin/bash
# The tests of examples/agent: every program builds, and each one is run
# with a server that plays the model (lib/tests/llm_mock.py): the
# question of ask, the tools and the chat of assistant, the bot of
# server, and the graph of pipeline (check.py).
#
#   bash examples/agent/tests/run.sh [PORT]    (PORT and the one above it;
#                                              18980 without one)
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built with
# the seed (selfhost/seed.sh).  Needs python3.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
PORT="${1:-18980}"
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
for name in ask assistant server pipeline; do
    out="$WORK/$name"
    if ! (cd "$ROOT" && "$COMPILER" "examples/agent/$name.al" "$out.dfasm") > "$out.log" 2>&1 \
        || ! "$DFVM_AS" "$out.dfasm" "$out" --exec $TARGET_FLAGS >> "$out.log" 2>&1; then
        cat "$out.log"
        echo "FAIL: examples/agent/$name.al does not build"
        fails=$((fails + 1))
    elif [ -s "$out.log" ]; then
        cat "$out.log"
        echo "FAIL: examples/agent/$name.al builds with warnings"
        fails=$((fails + 1))
    fi
done
if [ "$fails" = 0 ]; then
    python3 "$ROOT/examples/agent/tests/check.py" "$WORK" "$PORT" "$ROOT/lib/tests" || fails=$((fails + 1))
fi
if [ "$fails" = 0 ]; then
    echo "All tests of examples/agent passed"
else
    echo "$fails test(s) of examples/agent failed"
    exit 1
fi
