#!/bin/bash
ulimit -v 16777216 2>/dev/null || true
set -e
ulimit -v 16777216 2>/dev/null || true
ALANG_DIR="$(cd "$(dirname "$0")/.." && pwd)"
echo "=== Combining alang source files ==="
cd "$ALANG_DIR"
cat cpu_engine/alang_math.al \
    cpu_engine/alang_safetensors.al \
    cpu_engine/alang_forward.al \
    cpu_engine/alang_main.al \
    > /tmp/gemma_pure_alang.al

echo "=== Patching syscall numbers for Linux ==="
sed -i 's/let g_sys_write: i64 = 4/let g_sys_write: i64 = 64/' /tmp/gemma_pure_alang.al
sed -i 's/let g_sys_read: i64 = 3/let g_sys_read: i64 = 63/' /tmp/gemma_pure_alang.al
sed -i 's/let g_sys_open: i64 = 5/let g_sys_open: i64 = 56/' /tmp/gemma_pure_alang.al
sed -i 's/let g_sys_lseek: i64 = 199/let g_sys_lseek: i64 = 62/' /tmp/gemma_pure_alang.al

echo "=== Compiling (pure alang -> aarch64 ELF) ==="
./bootstrap/minica_test_build /tmp/gemma_pure_alang.al /tmp/gemma_pure_alang.o --aarch64 --elf 2>&1 | tail -1

echo "=== Linking ==="
aarch64-linux-gnu-gcc -O2 -o /tmp/gemma_pure_alang /tmp/gemma_pure_alang.o -lm -static

echo "=== Build complete: /tmp/gemma_pure_alang ==="
echo ""
echo "Usage:"
echo "  qemu-aarch64 /tmp/gemma_pure_alang <model.safetensors>"
echo "  qemu-aarch64 /tmp/gemma_pure_alang <model.safetensors> --e4b"
