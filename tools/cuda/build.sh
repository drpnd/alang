#!/bin/bash
# Build alang-cuda-relay, by which a program of alang (lib/cuda.al) uses
# an NVIDIA GPU on Linux.
#
#   bash tools/cuda/build.sh [OUT]      (OUT: $ALANG_HOME/bin, else ~/.alang/bin)
#
# The relay loads the driver of the GPU (libcuda.so.1) when it runs, so
# it needs only a C compiler to build (cc, gcc or clang; CC) and no part
# of the CUDA toolkit.  lib/cuda.al looks for it in ALANG_CUDA_RELAY,
# $ALANG_HOME/bin, ~/.alang/bin and /usr/local/bin.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-${ALANG_HOME:-$HOME/.alang}/bin}"

fail() {
    echo "build.sh: $*" >&2
    exit 1
}

[ "$(uname -s)" = Linux ] || fail "the relay is for Linux (the driver of CUDA)"
CC="${CC:-cc}"
command -v "$CC" > /dev/null || fail "no C compiler ($CC; set CC)"
mkdir -p "$OUT" || fail "cannot make $OUT"
"$CC" -O2 -Wall -Wextra -Wno-unused-parameter "$HERE/alang-cuda-relay.c" \
    -o "$OUT/alang-cuda-relay" -ldl \
    || fail "alang-cuda-relay.c did not compile"
echo "== $OUT/alang-cuda-relay"
