#!/bin/bash
ulimit -v 16777216 2>/dev/null || true
# Run alang tests on Linux (x86-64 host, aarch64 QEMU emulation)
set -e
ulimit -v 16777216 2>/dev/null || true
cd "$(dirname "$0")/../.."

echo "=== Bootstrap tests ==="
make test
echo "=== Bootstrap tests done ==="

echo "=== Math unit tests (aarch64 ELF + QEMU) ==="
cat examples/gemma4_cpu/alang_math.al examples/gemma4_cpu/alang_math_test.al > /tmp/math_test_combined.al
# Patch syscall numbers for Linux aarch64
sed -i 's/__syscall(4, /__syscall(64, /g' /tmp/math_test_combined.al
sed -i 's/__syscall(g_sys_write, /__syscall(64, /g' /tmp/math_test_combined.al
./bootstrap/minica_test_build /tmp/math_test_combined.al /tmp/math_test.o --aarch64 --elf 2>&1 | tail -1
aarch64-linux-gnu-gcc -O2 -o /tmp/math_test /tmp/math_test.o -lm -static
qemu-aarch64 /tmp/math_test
echo "=== Math tests done ==="

if [ -n "$MODEL_PATH" ]; then
    echo "=== E2E inference test ==="
    bash examples/gemma4_cpu/build_pure_alang_linux.sh 2>&1 | tail -3
    timeout 300 qemu-aarch64 /tmp/gemma_pure_alang "$MODEL_PATH" 2>&1
    echo "=== E2E test done ==="
fi

echo "=== All Linux tests passed ==="
