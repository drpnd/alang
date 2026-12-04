#!/bin/bash
# Build and run Gemma-4-E2B inference with alang + MLX backend
#
# Usage:
#   ./mlx_bridge/build.sh           # Build only
#   ./mlx_bridge/build.sh run       # Build and run with mock test
#   ./mlx_bridge/build.sh run "prompt"  # Build and run with prompt

set -e

ALANG_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MLX_DIR=$(python3 -c "import mlx; print(mlx.__path__[0])" 2>/dev/null || echo "")
MLX_INC="${MLX_DIR}/include"
MLX_LIB="${MLX_DIR}/lib"
SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"

if [ -z "$MLX_DIR" ]; then
    echo "Error: MLX not found. Install with: pip install mlx"
    exit 1
fi

echo "=== Building MLX bridge ==="
clang++ -O2 -std=c++20 -I"$MLX_INC" -c "$ALANG_DIR/mlx_bridge/mlx_bridge.cpp" -o /tmp/mlx_bridge.o

echo "=== Compiling alang source ==="
cd "$ALANG_DIR"
./bootstrap/minica_test_build mlx_bridge/gemma4_e2b.al /tmp/gemma4_e2b.o --aarch64 --mach-o

echo "=== Linking ==="
clang++ -o /tmp/gemma4_e2b /tmp/gemma4_e2b.o /tmp/mlx_bridge.o \
    -L"$MLX_LIB" -lmlx -ljaccl \
    -framework Metal -framework Foundation -framework QuartzCore \
    -isysroot "$SDKROOT" \
    -e _main 2>&1 | grep -v warning || true

echo "=== Build complete: /tmp/gemma4_e2b ==="

if [ "$1" = "run" ]; then
    echo "=== Running ==="
    DYLD_LIBRARY_PATH="$MLX_LIB" /tmp/gemma4_e2b "${2:-/dev/null}" "${3:-Hello}" 2>&1
fi
