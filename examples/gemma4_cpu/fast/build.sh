#!/bin/bash
# Build examples/gemma4_cpu/fast/gemma4_fast.al into an executable file.
#
#   bash examples/gemma4_cpu/fast/build.sh [OUT]          (OUT: /tmp/gemma4_fast)
#
# The program is built by the self-hosting compiler (selfhost/parser.al)
# and the DFVM assembler (selfhost/dfvm_as.al) with --exec: no C compiler,
# no linker and no library.  ALANG_COMPILER and DFVM_AS name the two
# tools; without them the script builds them with the seed
# (selfhost/seed.sh, selfhost/tests/common.sh), as the test scripts do.
# On Linux and FreeBSD give them (the tools of run_fixed_point.sh, for
# example), or a seed.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
OUT="${1:-/tmp/gemma4_fast}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"

if ! use_compiler; then
    echo "build.sh: could not build the compiler (set ALANG_COMPILER)" >&2
    exit 1
fi
if ! use_dfvm_as "$WORK"; then
    echo "build.sh: could not build the DFVM assembler (set DFVM_AS)" >&2
    exit 1
fi
# from the top of the repository, where the import of gemma4_fast.al
# (examples/kernels.al) is
case "$COMPILER" in
    /*) ;;
    *) COMPILER="$PWD/$COMPILER" ;;
esac
if ! (cd "$ROOT" && "$COMPILER" "$ROOT/examples/gemma4_cpu/fast/gemma4_fast.al" "$WORK/gemma4_fast.dfasm") > "$WORK/log" 2>&1 \
    || [ ! -s "$WORK/gemma4_fast.dfasm" ]; then
    cat "$WORK/log" >&2
    echo "build.sh: the compiler failed" >&2
    exit 1
fi
rm -f "$OUT"
if ! "$DFVM_AS" "$WORK/gemma4_fast.dfasm" "$OUT" --exec $TARGET_FLAGS > "$WORK/log" 2>&1 \
    || [ ! -x "$OUT" ]; then
    cat "$WORK/log" >&2
    echo "build.sh: the DFVM assembler failed" >&2
    exit 1
fi
echo "built $OUT"
