#!/bin/bash
# Self-hosting fixed point of the alang compiler on macOS (arm64), with no
# linker after the bootstrap step.
#
#   L1 = the C bootstrap compiles parser.al  (cc, yacc, flex, ld: bootstrap only)
#   L2 = L1 compiles parser.al with --exec
#   L3 = L2 compiles parser.al with --exec
#   L4 = L3 compiles parser.al with --exec
#
# L2, L3 and L4 are complete, signed executables written by the compiler
# itself and must be byte-identical.  (L1 differs: its code comes from the
# bootstrap's code generator.)
#
# Usage:
#   ./selfhost/tests/run_fixed_point.sh [WORKDIR]     default: /tmp/alang-fixed-point

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$ROOT/selfhost/tests/common.sh"

WORK="${1:-/tmp/alang-fixed-point}"
SRC="$ROOT/selfhost/parser.al"

if [ "$(uname -s)" != "Darwin" ] || [ "$(uname -m)" != "arm64" ]; then
    echo "SKIP: this script builds L1 for macOS/arm64 (found $(uname -s)/$(uname -m))"
    exit 0
fi

mkdir -p "$WORK"
rm -f "$WORK/L1" "$WORK/L2" "$WORK/L3" "$WORK/L4"

if ! ensure_l1 "$WORK/L1"; then
    echo "FAIL: could not build L1 with the bootstrap compiler"
    exit 1
fi

for n in 2 3 4; do
    prev=$((n - 1))
    "$WORK/L$prev" "$SRC" "$WORK/L$n" --exec > "$WORK/L$n.log" 2>&1
    rc=$?
    if [ ! -x "$WORK/L$n" ]; then
        echo "FAIL: L$prev did not write L$n (exit $rc)"
        tail -c 300 "$WORK/L$n.log"
        echo ""
        exit 1
    fi
done

if cmp -s "$WORK/L2" "$WORK/L3" && cmp -s "$WORK/L3" "$WORK/L4"; then
    echo "PASS: fixed point, L2 == L3 == L4 ($(wc -c < "$WORK/L2" | tr -d ' ') bytes)"
    shasum -a 256 "$WORK/L2" | awk '{print "sha256 " $1}'
    exit 0
fi
echo "FAIL: L2, L3 and L4 differ"
shasum -a 256 "$WORK/L2" "$WORK/L3" "$WORK/L4"
exit 1
