#!/bin/bash
# The tests of lib/cuda.al and examples/cuda on an NVIDIA GPU (Linux with
# NVIDIA's driver, and the relay of tools/cuda, which the script builds
# into its folder of work with cc when ALANG_CUDA_RELAY names none):
#
# - lib/tests/cuda_test.al: the relay, memory to the GPU and back, in a
#   batch and from its place, kernels of PTX with addresses, numbers and
#   floats as parameters, copies and zeros in the order of the launches,
#   events, and failures with their reasons;
# - lib/llm/tests/cuda_check.al: the kernels of lib/llm's engine on the
#   GPU against the CPU's kernels, bit for bit;
# - examples/cuda/bandwidth.al: a kernel of PTX written in the program,
#   its speed, and the values it computes.
#
#   bash examples/cuda/tests/run.sh
#
# ALANG_COMPILER and DFVM_AS name the two tools (selfhost/tests/common.sh).
# Elsewhere (macOS, FreeBSD, a Linux without NVIDIA's driver) it says so
# and passes.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
if [ "$(uname -s)" != Linux ] || [ ! -e /dev/nvidiactl ]; then
    echo "CUDA: left out (not Linux with NVIDIA's driver)"
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
if [ -z "${ALANG_CUDA_RELAY:-}" ]; then
    bash "$ROOT/tools/cuda/build.sh" "$WORK/bin" > "$WORK/relay.log" 2>&1 || {
        cat "$WORK/relay.log"
        echo "FAIL: tools/cuda/build.sh"
        exit 1
    }
    export ALANG_CUDA_RELAY="$WORK/bin/alang-cuda-relay"
fi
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
fail() {
    echo "FAIL: $*"
    fails=$((fails + 1))
}

build() {
    if ! (cd "$ROOT" && "$COMPILER" "$1" "$WORK/$2.dfasm" && "$DFVM_AS" "$WORK/$2.dfasm" "$WORK/$2" --exec $TARGET_FLAGS) \
        > "$WORK/$2.log" 2>&1; then
        cat "$WORK/$2.log"
        fail "$1 does not build"
        return 1
    fi
    if [ -s "$WORK/$2.log" ]; then
        cat "$WORK/$2.log"
        fail "$1 builds with messages"
    fi
}

for t in lib/tests/cuda_test.al lib/llm/tests/cuda_check.al examples/cuda/bandwidth.al; do
    name=$(basename "$t" .al)
    build "$t" "$name" || continue
    if "$WORK/$name" 64 > "$WORK/$name.out" 2>&1; then
        sed 's/^/  /' "$WORK/$name.out"
        echo "$name: ok"
    else
        cat "$WORK/$name.out"
        fail "$t"
    fi
done

if [ "$fails" = 0 ]; then
    echo "All tests of lib/cuda.al and examples/cuda passed"
else
    echo "$fails tests of lib/cuda.al and examples/cuda failed"
    exit 1
fi
