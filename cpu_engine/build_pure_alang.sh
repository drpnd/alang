#!/bin/bash
# Build and run Gemma-4 inference using PURE alang (no C/C++, no Python)
set -e

ALANG_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"

echo "=== Combining alang source files ==="
cd "$ALANG_DIR"
cat cpu_engine/alang_math.al \
    cpu_engine/alang_safetensors.al \
    cpu_engine/alang_forward.al \
    cpu_engine/alang_main.al \
    > /tmp/gemma_pure_alang.al

echo "=== Compiling (pure alang -> aarch64 Mach-O) ==="
./bootstrap/minica_test_build /tmp/gemma_pure_alang.al /tmp/gemma_pure_alang.o --aarch64 --mach-o 2>&1 | tail -1

echo "=== Linking (only libc malloc/fopen/fread) ==="
clang -O2 -o /tmp/gemma_pure_alang \
    /tmp/gemma_pure_alang.o \
    -isysroot "$SDKROOT" -e _main -lm

echo "=== Build complete: /tmp/gemma_pure_alang ==="
echo ""
echo "Usage:"
echo "  /tmp/gemma_pure_alang <model.safetensors> \"Your prompt\""
echo ""

if [ "$1" = "run" ]; then
    shift
    /tmp/gemma_pure_alang "$@"
fi
