#!/bin/bash
# Build the Gemma 4 MLX example (macOS on Apple silicon).
#
#   bash examples/gemma4_mlx/build.sh [OUT]        (OUT: /tmp/gemma4_mlx)
#
# OUT/gemma4_mlx            the chat: gemma4_mlx.al, compiled by the C
#                           bootstrap, linked with the MLX bridge
# OUT/libgemma4_mlx.dylib   the bridge alone, for chat.py and the tests
#
# Needs Python 3 with the mlx and tokenizers packages (pip install mlx
# tokenizers) and Apple's clang++.  PYTHON names the Python (default:
# python3 on the PATH); the programs use the same one for the tokenizer.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
OUT="${1:-/tmp/gemma4_mlx}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

PYTHON="${PYTHON:-$(command -v python3)}"
MLX="$("$PYTHON" -c 'import mlx; print(list(mlx.__path__)[0])')" || {
    echo "build.sh: $PYTHON has no mlx (pip install mlx)" >&2
    exit 1
}
"$PYTHON" -c 'import tokenizers' 2>/dev/null || {
    echo "build.sh: $PYTHON has no tokenizers (pip install tokenizers)" >&2
    exit 1
}
CXX="${CXX:-xcrun clang++}"
SDK="$(xcrun --show-sdk-path)"
CXXFLAGS=(-O2 -std=c++20 -fPIC -isysroot "$SDK" -I"$MLX/include"
          "-DGM_PYTHON=\"$PYTHON\"" "-DGM_HELPER=\"$HERE/tokenizer_helper.py\"")
LIBS=(-L"$MLX/lib" -lmlx -Wl,-rpath,"$MLX/lib")

echo "== the MLX bridge"
$CXX "${CXXFLAGS[@]}" -c "$HERE/mlx_bridge.cpp" -o "$OUT/mlx_bridge.o"
$CXX "${CXXFLAGS[@]}" -c "$HERE/terminal.cpp" -o "$OUT/terminal.o"
$CXX -dynamiclib -isysroot "$SDK" -o "$OUT/libgemma4_mlx.dylib" \
    "$OUT/mlx_bridge.o" "$OUT/terminal.o" "${LIBS[@]}"

echo "== gemma4_mlx.al (C bootstrap)"
make -s -C "$ROOT/bootstrap" minica_test_build > "$OUT/make.log" 2>&1 || {
    cat "$OUT/make.log" >&2
    echo "build.sh: the C bootstrap did not build" >&2
    exit 1
}
"$ROOT/bootstrap/minica_test_build" "$HERE/gemma4_mlx.al" "$OUT/gemma4_mlx.o" \
    --aarch64 --mach-o > "$OUT/compile.log" 2>&1 || {
    cat "$OUT/compile.log" >&2
    echo "build.sh: the bootstrap could not compile gemma4_mlx.al" >&2
    exit 1
}
# the bootstrap's objects name no platform; the linker says so and goes on
$CXX -isysroot "$SDK" -o "$OUT/gemma4_mlx" "$OUT/gemma4_mlx.o" \
    "$OUT/mlx_bridge.o" "$OUT/terminal.o" "${LIBS[@]}" 2>&1 \
    | { grep -v "no platform load command" || true; }

echo "== $OUT/gemma4_mlx and $OUT/libgemma4_mlx.dylib"
