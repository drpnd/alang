#!/bin/bash
# Build gemma4_mlx: gemma4_fast with the forward pass on Apple's GPU
# (macOS on Apple silicon).
#
#   bash examples/gemma4_mlx/build.sh [OUT]        (OUT: /tmp/gemma4_mlx)
#
# OUT/gemma4_mlx            examples/gemma4_cpu/fast/gemma4_fast.al with
#                           gpu_mlx.al in place of gpu_none.al, made an
#                           object file by the self-hosting compiler and
#                           the DFVM assembler and linked with the MLX
#                           bridge (mlx_bridge.cpp) and dfvm_shims.s
# OUT/libgemma4_mlx.dylib   the bridge alone, for chat.py and the tests
#
# Needs Apple's clang++ and Python 3 with the mlx package (pip install
# mlx), which has MLX's headers and libmlx.dylib.  PYTHON names that
# Python (default: python3 on the PATH).  The library's own tokenizer
# (chat.py, the tests; not gemma4_mlx) runs tokenizer_helper.py with the
# same Python, which then needs tokenizers too.  ALANG_COMPILER and
# DFVM_AS name the self-hosting tools; without them the script builds them
# with the C bootstrap, as examples/gemma4_cpu/fast/build.sh does.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
OUT="${1:-/tmp/gemma4_mlx}"
mkdir -p "$OUT" || exit 1
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() {
    echo "build.sh: $*" >&2
    exit 1
}

PYTHON="${PYTHON:-$(command -v python3)}"
MLX="$("$PYTHON" -c 'import mlx; print(list(mlx.__path__)[0])' 2>/dev/null)" \
    || fail "$PYTHON has no mlx (pip install mlx)"
"$PYTHON" -c 'import tokenizers' 2>/dev/null \
    || echo "build.sh: note: $PYTHON has no tokenizers; chat.py and the tests need it" >&2
CXX="${CXX:-xcrun clang++}"
SDK="$(xcrun --show-sdk-path)" || fail "no SDK (xcode-select --install)"
CXXFLAGS=(-O2 -std=c++20 -fPIC -isysroot "$SDK" -I"$MLX/include"
          "-DGM_PYTHON=\"$PYTHON\"" "-DGM_HELPER=\"$HERE/tokenizer_helper.py\"")
LIBS=(-L"$MLX/lib" -lmlx -Wl,-rpath,"$MLX/lib")

echo "== the MLX bridge"
$CXX "${CXXFLAGS[@]}" -c "$HERE/mlx_bridge.cpp" -o "$OUT/mlx_bridge.o" \
    || fail "mlx_bridge.cpp did not compile"
$CXX -dynamiclib -isysroot "$SDK" -o "$OUT/libgemma4_mlx.dylib" "$OUT/mlx_bridge.o" "${LIBS[@]}" \
    || fail "libgemma4_mlx.dylib did not link"
$CXX -isysroot "$SDK" -c "$HERE/dfvm_shims.s" -o "$OUT/dfvm_shims.o" \
    || fail "dfvm_shims.s did not assemble"

echo "== gemma4_fast.al with gpu_mlx.al (self-hosting compiler, DFVM assembler)"
. "$ROOT/selfhost/tests/common.sh"
use_compiler || fail "could not build the compiler (set ALANG_COMPILER)"
use_dfvm_as "$WORK" || fail "could not build the DFVM assembler (set DFVM_AS)"
case "$COMPILER" in
    /*) ;;
    *) COMPILER="$PWD/$COMPILER" ;;
esac
FAST="$ROOT/examples/gemma4_cpu/fast/gemma4_fast.al"
NONE='import "examples/gemma4_cpu/fast/gpu_none.al"'
[ "$(grep -cxF "$NONE" "$FAST")" = 1 ] || fail "gemma4_fast.al does not end with: $NONE"
sed "s#^$NONE\$#import \"examples/gemma4_mlx/gpu_mlx.al\"#" "$FAST" > "$WORK/gemma4_mlx.al"
# from the top of the repository, where the imports' paths start
if ! (cd "$ROOT" && "$COMPILER" "$WORK/gemma4_mlx.al" "$WORK/gemma4_mlx.dfasm") > "$WORK/log" 2>&1 \
    || [ ! -s "$WORK/gemma4_mlx.dfasm" ]; then
    cat "$WORK/log" >&2
    fail "the compiler failed"
fi
"$DFVM_AS" "$WORK/gemma4_mlx.dfasm" "$OUT/gemma4_mlx.o" --object > "$WORK/log" 2>&1 || {
    cat "$WORK/log" >&2
    fail "the DFVM assembler failed"
}
# the assembler's objects name no platform; the linker says so and goes on
rm -f "$OUT/gemma4_mlx"
$CXX -isysroot "$SDK" -o "$OUT/gemma4_mlx" "$OUT/gemma4_mlx.o" "$OUT/dfvm_shims.o" \
    "$OUT/mlx_bridge.o" "${LIBS[@]}" 2>&1 | { grep -v "no platform load command" || true; }
[ -x "$OUT/gemma4_mlx" ] || fail "gemma4_mlx did not link"

echo "== $OUT/gemma4_mlx and $OUT/libgemma4_mlx.dylib"
