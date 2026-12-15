#!/bin/bash
# Build Gemma-4 inference using PURE alang (no C/C++, no Python runtime)
# Cross-platform: works on macOS (aarch64) and Linux (x86-64)
#
# Usage:
#   bash examples/gemma4_cpu/build_pure_alang.sh [model_path] [--e4b]
#
# If model_path is provided, the path is patched into the alang source
# (workaround for argv corruption bug in the aarch64 backend).
set -e

ALANG_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ALANG_DIR"

OS=$(uname -s)
ARCH=$(uname -m)

echo "=== Combining alang source files ==="
cat examples/gemma4_cpu/alang_math.al \
    examples/gemma4_cpu/alang_safetensors.al \
    examples/gemma4_cpu/alang_forward.al \
    examples/gemma4_cpu/alang_main.al \
    > /tmp/gemma_pure_alang.al

# Patch syscall numbers for the target platform
if [ "$OS" = "Darwin" ]; then
    echo "=== Platform: macOS ($ARCH) ==="
    TARGET_FLAGS="--aarch64 --mach-o"
    SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
    LINK_FLAGS="-isysroot $SDKROOT -lm"
    CC=clang
elif [ "$OS" = "Linux" ]; then
    echo "=== Platform: Linux ($ARCH) ==="
    sed -i 's/let g_sys_write: i64 = 4/let g_sys_write: i64 = 1/' /tmp/gemma_pure_alang.al
    sed -i 's/let g_sys_read: i64 = 3/let g_sys_read: i64 = 0/' /tmp/gemma_pure_alang.al
    sed -i 's/let g_sys_open: i64 = 5/let g_sys_open: i64 = 2/' /tmp/gemma_pure_alang.al
    sed -i 's/let g_sys_close: i64 = 6/let g_sys_close: i64 = 3/' /tmp/gemma_pure_alang.al
    sed -i 's/let g_sys_lseek: i64 = 199/let g_sys_lseek: i64 = 8/' /tmp/gemma_pure_alang.al
    sed -i 's/let g_sys_unlink: i64 = 10/let g_sys_unlink: i64 = 87/' /tmp/gemma_pure_alang.al
    if [ "$ARCH" = "x86_64" ]; then
        TARGET_FLAGS="--x86-64 --elf"
        LINK_FLAGS="-no-pie -lm"
    elif [ "$ARCH" = "aarch64" ]; then
        TARGET_FLAGS="--aarch64 --elf"
        LINK_FLAGS="-lm"
    fi
    CC=cc
else
    echo "Unsupported platform: $OS"
    exit 1
fi

# Patch model path into source if provided (workaround for argv bug)
MODEL_PATH=""
E4B_FLAG=""
for arg in "$@"; do
    if [ "$arg" = "--e4b" ]; then
        E4B_FLAG="--e4b"
    elif [ -n "$arg" ] && [ "$arg" != "run" ]; then
        MODEL_PATH="$arg"
    fi
done

if [ -n "$MODEL_PATH" ]; then
    echo "=== Patching model path into source ==="
    python3 examples/gemma4_cpu/patch_model_path.py "$MODEL_PATH" /tmp/gemma_pure_alang.al $E4B_FLAG
fi

echo "=== Compiling (pure alang -> native) ==="
./bootstrap/minica_test_build /tmp/gemma_pure_alang.al /tmp/gemma_pure_alang.o $TARGET_FLAGS 2>&1 | tail -1

echo "=== Linking ==="
$CC -O2 -o /tmp/gemma_pure_alang /tmp/gemma_pure_alang.o $LINK_FLAGS

echo "=== Build complete: /tmp/gemma_pure_alang ==="

# Create a memory-limited wrapper
cat > /tmp/run_gemma_pure_alang.sh << 'WRAPPER'
#!/bin/bash
ulimit -v 16777216 2>/dev/null || true
exec /tmp/gemma_pure_alang "$@"
WRAPPER
chmod +x /tmp/run_gemma_pure_alang.sh

if [ "$1" = "run" ]; then
    shift
    ulimit -v 16777216 2>/dev/null || true
    /tmp/gemma_pure_alang "$@"
fi
