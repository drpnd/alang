#!/bin/bash
ulimit -v 16777216 2>/dev/null || true
set -e
ulimit -v 16777216 2>/dev/null || true
ALANG_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ALANG_DIR"

echo "=== Building bootstrap ==="
make -C bootstrap minica_test_build 2>&1 | tail -1

echo "=== Running syscall tests v4 (comprehensive) ==="
OS=$(uname -s)
ARCH=$(uname -m)

echo "Platform: $OS ($ARCH)"

if [ "$ARCH" = "arm64" ] || [ "$ARCH" = "aarch64" ] && [ "$OS" = "Darwin" ]; then
    echo "Target: aarch64 Mach-O (macOS)"
    ./bootstrap/minica_test_build examples/gemma4_cpu/syscall_test_v4.al /tmp/syscall_test_v4.o --aarch64 --mach-o 2>/dev/null
    clang -O2 -o /tmp/syscall_test_v4 /tmp/syscall_test_v4.o -lm
    /tmp/syscall_test_v4
elif [ "$ARCH" = "x86_64" ] && [ "$OS" = "Linux" ]; then
    echo "Target: x86-64 ELF (Linux)"
    ./bootstrap/minica_test_build examples/gemma4_cpu/syscall_test_v4.al /tmp/syscall_test_v4.o --x86-64 --elf 2>/dev/null
    cc -O2 -no-pie -o /tmp/syscall_test_v4 /tmp/syscall_test_v4.o -lm
    /tmp/syscall_test_v4
elif [ "$ARCH" = "aarch64" ] && [ "$OS" = "Linux" ]; then
    echo "Target: aarch64 ELF (Linux)"
    ./bootstrap/minica_test_build examples/gemma4_cpu/syscall_test_v4.al /tmp/syscall_test_v4.o --aarch64 --elf 2>/dev/null
    cc -O2 -o /tmp/syscall_test_v4 /tmp/syscall_test_v4.o -lm
    /tmp/syscall_test_v4
else
    echo "Unsupported platform: $OS $ARCH"
    exit 1
fi

echo "=== Done ==="
