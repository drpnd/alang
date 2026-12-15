#!/bin/bash
# Build and run Gemma-4-E2B inference with alang + MLX backend
set -e

ulimit -t 300  # 5 minute CPU time limit

ALANG_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
MLX_DIR=$(python3 -c "import mlx; print(mlx.__path__[0])")
MLX_INC="$MLX_DIR/include"
MLX_LIB="$MLX_DIR/lib"
SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"

echo "=== Building MLX bridge ==="
clang++ -O2 -std=c++20 -I"$MLX_INC" -c "$ALANG_DIR/examples/gemma4_mlx/mlx_bridge.cpp" -o /tmp/mlx_bridge.o

echo "=== Compiling alang source ==="
cd "$ALANG_DIR"
./bootstrap/minica_test_build examples/gemma4_mlx/gemma4_mlx.al /tmp/gemma4_e2b.o --aarch64 --mach-o 2>&1 | tail -1

echo "=== Linking ==="
clang++ -o /tmp/gemma4_e2b /tmp/gemma4_e2b.o /tmp/mlx_bridge.o \
    -L"$MLX_LIB" -lmlx -ljaccl -Wl,-rpath,"$MLX_LIB" \
    -framework Metal -framework Foundation -framework QuartzCore \
    -isysroot "$SDKROOT" -e _main 2>&1 | grep -v warning || true

echo "=== Build complete: /tmp/gemma4_e2b ==="
echo ""
echo "Usage:"
echo "  Interactive chat:  /tmp/gemma4_e2b <model.safetensors> --chat"
echo "  Single prompt:     /tmp/gemma4_e2b <model.safetensors> \"Your prompt\""
echo ""

if [ "$1" = "run" ]; then
    shift
    MODEL_PATH=$(python3 -c "from huggingface_hub import hf_hub_download; print(hf_hub_download('google/gemma-4-E2B', 'model.safetensors'))" 2>/dev/null)
    if [ "$1" = "--chat" ]; then
        /tmp/gemma4_e2b "$MODEL_PATH" --chat
    else
        /tmp/gemma4_e2b "$MODEL_PATH" "$@"
    fi
fi
