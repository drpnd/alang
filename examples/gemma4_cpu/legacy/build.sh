#!/bin/bash
ulimit -v 16777216 2>/dev/null || true
# Build and run Gemma-4 CPU-only inference (no Metal/MLX required)
set -e
ulimit -v 16777216 2>/dev/null || true

ALANG_DIR="$(cd "$(dirname "$0")/../../.." && pwd)"
SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"

echo "=== Compiling alang source ==="
cd "$ALANG_DIR"
./bootstrap/minica_test_build examples/gemma4_cpu/legacy/gemma4_e2b.al /tmp/gemma4_e2b.o --aarch64 --mach-o 2>&1 | tail -1

echo "=== Building CPU engine ==="
clang++ -O2 -std=c++20 -I"$SDKROOT/usr/include" \
    -o /tmp/gemma4_cpu \
    /tmp/gemma4_e2b.o \
    examples/gemma4_cpu/legacy/gemma_cpu.cpp \
    -isysroot "$SDKROOT" -e _main

echo "=== Build complete: /tmp/gemma4_cpu ==="
echo ""
echo "Usage:"
echo "  Interactive chat:  /tmp/gemma4_cpu google/gemma-4-E2B --chat"
echo "  Single prompt:     /tmp/gemma4_cpu google/gemma-4-E2B \"Your prompt\""
echo ""

if [ "$1" = "run" ]; then
    shift
    /tmp/gemma4_cpu "$@"
fi
