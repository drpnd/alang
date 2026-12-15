#!/bin/bash
ulimit -v 16777216 2>/dev/null || true
set -e
ulimit -v 16777216 2>/dev/null || true
ALANG_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ALANG_DIR"

echo "=== Building bootstrap ==="
make -C bootstrap minica_test_build 2>&1 | tail -1

echo "=== Running syscall tests v3 (intrinsics) ==="
OS=$(uname -s)
ARCH=$(uname -m)

if [ "$OS" = "Darwin" ]; then
    echo "Platform: macOS ($ARCH)"
    ./bootstrap/minica_test_build examples/gemma4_cpu/syscall_test_v3.al /tmp/syscall_test_v3.o --aarch64 --mach-o 2>/dev/null
    clang -O2 -o /tmp/syscall_test_v3 /tmp/syscall_test_v3.o -lm
    /tmp/syscall_test_v3
elif [ "$OS" = "Linux" ]; then
    echo "Platform: Linux ($ARCH)"
    if [ "$ARCH" = "x86_64" ]; then
        sed 's/let g_sys_write: i64 = 4/let g_sys_write: i64 = 1/;s/let g_sys_close: i64 = 6/let g_sys_close: i64 = 3/' examples/gemma4_cpu/syscall_test_v3.al > /tmp/syscall_test_v3_linux.al
        ./bootstrap/minica_test_build /tmp/syscall_test_v3_linux.al /tmp/syscall_test_v3.o --x86-64 --elf 2>/dev/null
        cc -O2 -no-pie -o /tmp/syscall_test_v3 /tmp/syscall_test_v3.o -lm
        /tmp/syscall_test_v3
    elif [ "$ARCH" = "aarch64" ]; then
        sed 's/let g_sys_write: i64 = 4/let g_sys_write: i64 = 64/;s/let g_sys_close: i64 = 6/let g_sys_close: i64 = 57/' examples/gemma4_cpu/syscall_test_v3.al > /tmp/syscall_test_v3_linux.al
        ./bootstrap/minica_test_build /tmp/syscall_test_v3_linux.al /tmp/syscall_test_v3.o --aarch64 --elf 2>/dev/null
        cc -O2 -o /tmp/syscall_test_v3 /tmp/syscall_test_v3.o -lm
        /tmp/syscall_test_v3
    fi
fi

echo "=== Done ==="
