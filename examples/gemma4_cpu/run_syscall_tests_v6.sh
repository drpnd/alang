#!/bin/bash
# Run syscall test suite v6 (split into v6a and v6b for aarch64 compatibility)
# v6b covers: new string builtins, bf16/f32 ops, math builtins, alloca/prefetch,
#             and sys_read while-loop accumulation regression tests
set -e
ulimit -v 16777216 2>/dev/null || true
ALANG_DIR="$(cd "$(dirname "$0")/../.." 2>/dev/null && pwd || echo "$HOME/projects/alang")"
cd "$ALANG_DIR"

echo "=== Building bootstrap ==="
make -C bootstrap minica_test_build 2>&1 | tail -1
make -C bootstrap runtime.o 2>&1 | tail -1

echo "=== Running syscall tests v6b ==="
OS=$(uname -s)
ARCH=$(uname -m)
echo "Platform: $OS ($ARCH)"

build_and_run() {
    local src="$1"
    local out="$2"
    if [ "$ARCH" = "arm64" ] || [ "$ARCH" = "aarch64" ]; then
        if [ "$OS" = "Darwin" ]; then
            ./bootstrap/minica_test_build "$src" /tmp/${out}.o --aarch64 --mach-o 2>/dev/null
            clang -O2 -o /tmp/$out /tmp/${out}.o bootstrap/runtime.o -lm
        else
            ./bootstrap/minica_test_build "$src" /tmp/${out}.o --aarch64 --elf 2>/dev/null
            cc -O2 -o /tmp/$out /tmp/${out}.o bootstrap/runtime.o -lm
        fi
    elif [ "$ARCH" = "x86_64" ]; then
        if [ "$OS" = "Linux" ]; then
            ./bootstrap/minica_test_build "$src" /tmp/${out}.o --x86-64 --elf 2>/dev/null
            cc -O2 -no-pie -o /tmp/$out /tmp/${out}.o bootstrap/runtime.o -lm
        else
            ./bootstrap/minica_test_build "$src" /tmp/${out}.o --x86-64 --mach-o 2>/dev/null
            clang -O2 -o /tmp/$out /tmp/${out}.o bootstrap/runtime.o -lm
        fi
    fi
}

echo ""
echo "--- Part B: New builtins & regression (v6b) ---"
build_and_run examples/gemma4_cpu/syscall_test_v6b.al syscall_test_v6b
/tmp/syscall_test_v6b

echo ""
echo "=== Done ==="
