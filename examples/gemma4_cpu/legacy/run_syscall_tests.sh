#!/bin/bash
ulimit -v 16777216 2>/dev/null || true
set -e
ulimit -v 16777216 2>/dev/null || true
ALANG_DIR="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ALANG_DIR"

echo "=== Building bootstrap ==="
make -C bootstrap minica_test_build 2>&1 | tail -1

echo "=== Creating test data file ==="
python3 -c "
import struct, sys
header_len = 16
header = b'{\"test\": true}   '
data = b'\\x00' * 16
with open('/tmp/test_data.bin', 'wb') as f:
    f.write(struct.pack('<Q', header_len))
    f.write(header)
    f.write(data)
"

echo "=== Running syscall tests ==="
OS=$(uname -s)
ARCH=$(uname -m)

if [ "$OS" = "Darwin" ]; then
    echo "Platform: macOS ($ARCH)"
    ./bootstrap/minica_test_build examples/gemma4_cpu/syscall_test.al /tmp/syscall_test.o --aarch64 --mach-o 2>&1 | tail -1
    clang -O2 -o /tmp/syscall_test /tmp/syscall_test.o -lm
    /tmp/syscall_test /tmp/test_data.bin
elif [ "$OS" = "Linux" ]; then
    echo "Platform: Linux ($ARCH)"
    if [ "$ARCH" = "x86_64" ]; then
        sed 's/let g_sys_write: i64 = 4/let g_sys_write: i64 = 1/;s/let g_sys_read: i64 = 3/let g_sys_read: i64 = 0/;s/let g_sys_open: i64 = 5/let g_sys_open: i64 = 2/;s/let g_sys_lseek: i64 = 199/let g_sys_lseek: i64 = 8/' examples/gemma4_cpu/syscall_test.al > /tmp/syscall_test_linux.al
        ./bootstrap/minica_test_build /tmp/syscall_test_linux.al /tmp/syscall_test.o --x86-64 --elf 2>&1 | tail -1
        cc -O2 -no-pie -o /tmp/syscall_test /tmp/syscall_test.o -lm
        /tmp/syscall_test /tmp/test_data.bin
    elif [ "$ARCH" = "aarch64" ]; then
        sed 's/let g_sys_write: i64 = 4/let g_sys_write: i64 = 64/;s/let g_sys_read: i64 = 3/let g_sys_read: i64 = 63/;s/let g_sys_open: i64 = 5/let g_sys_open: i64 = 56/;s/let g_sys_lseek: i64 = 199/let g_sys_lseek: i64 = 62/' examples/gemma4_cpu/syscall_test.al > /tmp/syscall_test_linux.al
        ./bootstrap/minica_test_build /tmp/syscall_test_linux.al /tmp/syscall_test.o --aarch64 --elf 2>&1 | tail -1
        cc -O2 -o /tmp/syscall_test /tmp/syscall_test.o -lm
        /tmp/syscall_test /tmp/test_data.bin
    fi
fi

echo "=== Done ==="
