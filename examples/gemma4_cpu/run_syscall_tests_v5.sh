#!/bin/bash
ulimit -v 16777216 2>/dev/null || true
set -e
ulimit -v 16777216 2>/dev/null || true
ALANG_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ALANG_DIR"

echo "=== Building bootstrap ==="
make -C bootstrap minica_test_build 2>&1 | tail -1

echo "=== Running syscall tests v5 (comprehensive) ==="
OS=$(uname -s)
ARCH=$(uname -m)

echo "Platform: $OS ($ARCH)"

if [ "$ARCH" = "arm64" ] || [ "$ARCH" = "aarch64" ]; then
    if [ "$OS" = "Darwin" ]; then
        echo "Target: aarch64 Mach-O (macOS)"
        ./bootstrap/minica_test_build examples/gemma4_cpu/syscall_test_v5.al /tmp/syscall_test_v5.o --aarch64 --mach-o 2>/dev/null
        clang -O2 -o /tmp/syscall_test_v5 /tmp/syscall_test_v5.o bootstrap/runtime.o -lm
    else
        echo "Target: aarch64 ELF (Linux)"
        ./bootstrap/minica_test_build examples/gemma4_cpu/syscall_test_v5.al /tmp/syscall_test_v5.o --aarch64 --elf 2>/dev/null
        cc -O2 -o /tmp/syscall_test_v5 /tmp/syscall_test_v5.o bootstrap/runtime.o -lm
    fi
elif [ "$ARCH" = "x86_64" ]; then
    if [ "$OS" = "Linux" ]; then
        echo "Target: x86-64 ELF (Linux)"
        ./bootstrap/minica_test_build examples/gemma4_cpu/syscall_test_v5.al /tmp/syscall_test_v5.o --x86-64 --elf 2>/dev/null
        cc -O2 -no-pie -o /tmp/syscall_test_v5 /tmp/syscall_test_v5.o bootstrap/runtime.o -lm
    else
        echo "Target: x86-64 Mach-O (macOS)"
        ./bootstrap/minica_test_build examples/gemma4_cpu/syscall_test_v5.al /tmp/syscall_test_v5.o --x86-64 --mach-o 2>/dev/null
        clang -O2 -o /tmp/syscall_test_v5 /tmp/syscall_test_v5.o bootstrap/runtime.o -lm
    fi
else
    echo "Unsupported platform: $OS $ARCH"
    exit 1
fi

echo ""
/tmp/syscall_test_v5
echo ""
echo "=== Done ==="
