#!/bin/bash
# Build a program of the LLM library (lib/llm) into an executable file.
#
#   bash lib/llm/build.sh PROGRAM.al OUT
#
# A program that imports lib/llm/cpu_mlx.al has two engines, the CPU's
# and the GPU's (--backend cpu | mlx).  On macOS with MLX (as
# tools/mlx/build.sh --find finds it: ~/.alang/mlx, which
# tools/mlx/install.sh builds from MLX's source, Homebrew, MacPorts or
# MLX_PREFIX; no Python) the program is built by tools/mlx/build.sh:
# compiled for the C library and linked with MLX and the bridge of
# lib/mlx.al.  Elsewhere (Linux, FreeBSD, a Mac without
# MLX), or with ALANG_MLX=0, it is built by the DFVM assembler alone
# (--exec: no C compiler, no linker and no library), and --host-stubs
# gives the functions of MLX bodies that end the program with "this host
# has no function amx_..." should --backend mlx call them.  A program
# with the CPU engine alone (lib/llm/cpu.al) is built the same way.
#
# ALANG_COMPILER and DFVM_AS name the compiler and the assembler; without
# them the script builds them with the seed (selfhost/seed.sh,
# selfhost/tests/common.sh), as the test scripts do.  On Linux and
# FreeBSD give them (the tools of run_fixed_point.sh, for example), or a
# seed.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
[ $# -eq 2 ] || { echo "usage: lib/llm/build.sh PROGRAM.al OUT" >&2; exit 2; }
PROG="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
OUT="$2"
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
# from the top of the repository, where the imports of the program start
case "$COMPILER" in
    /*) ;;
    *) COMPILER="$PWD/$COMPILER" ;;
esac
case "$DFVM_AS" in
    /*) ;;
    *) DFVM_AS="$PWD/$DFVM_AS" ;;
esac

if [ "${ALANG_MLX:-1}" != 0 ] && grep -q 'lib/llm/cpu_mlx.al' "$PROG" \
    && bash "$ROOT/tools/mlx/build.sh" --find > /dev/null 2>&1; then
    ALANG_COMPILER="$COMPILER" DFVM_AS="$DFVM_AS" bash "$ROOT/tools/mlx/build.sh" "$PROG" "$OUT" || exit 1
    echo "built $OUT (the CPU and MLX)"
    exit 0
fi

if ! (cd "$ROOT" && "$COMPILER" "$PROG" "$WORK/prog.dfasm") > "$WORK/log" 2>&1 \
    || [ ! -s "$WORK/prog.dfasm" ]; then
    cat "$WORK/log" >&2
    echo "build.sh: the compiler failed" >&2
    exit 1
fi
rm -f "$OUT"
if ! "$DFVM_AS" "$WORK/prog.dfasm" "$OUT" --exec --host-stubs $TARGET_FLAGS > "$WORK/log" 2>&1 \
    || [ ! -x "$OUT" ]; then
    cat "$WORK/log" >&2
    echo "build.sh: the DFVM assembler failed" >&2
    exit 1
fi
if [ "${ALANG_MLX:-1}" != 0 ] && grep -q 'lib/llm/cpu_mlx.al' "$PROG" \
    && [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ]; then
    echo "built $OUT (the CPU alone: no MLX; bash tools/mlx/install.sh builds it for --backend mlx)"
    exit 0
fi
echo "built $OUT"
