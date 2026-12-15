#!/bin/bash
ulimit -v 16777216 2>/dev/null || true
set -e
ulimit -v 16777216 2>/dev/null || true
ALANG_DIR="$HOME/projects/alang"
cd "$ALANG_DIR"

echo "=== Building bootstrap ==="
make -C bootstrap minica_test_build 2>&1 | tail -1

echo "=== Creating test data file ==="
# Create test data without Python: use printf and dd
HEADER='{"test": true}   '
HEADER_LEN=${#HEADER}
# Write header length as 8-byte LE
printf "$(printf '\\x%02x' $((HEADER_LEN & 0xff)))$(printf '\\x%02x' $((HEADER_LEN >> 8)))\\x00\\x00\\x00\\x00\\x00\\x00" > /tmp/test_data.bin
# Write header
printf '%s' "$HEADER" >> /tmp/test_data.bin
# Write 32 bytes of bf16 data
printf '\x80\x3f\x00\x40\x00\xc0\x00\x3f\x80\x3f\x00\x40\x00\xc0\x00\x3f\x80\x3f\x00\x40\x00\xc0\x00\x3f\x80\x3f\x00\x40\x00\xc0\x00\x3f' >> /tmp/test_data.bin

echo "=== Running syscall tests v2 ==="
OS=$(uname -s)
ARCH=$(uname -m)

if [ "$OS" = "Darwin" ]; then
    echo "Platform: macOS ($ARCH)"
    ./bootstrap/minica_test_build examples/gemma4_cpu/syscall_test_v2.al /tmp/syscall_test_v2.o --aarch64 --mach-o 2>&1 | tail -3
    clang -O2 -o /tmp/syscall_test_v2 /tmp/syscall_test_v2.o -lm
    /tmp/syscall_test_v2 /tmp/test_data.bin
elif [ "$OS" = "Linux" ]; then
    echo "Platform: Linux ($ARCH)"
    if [ "$ARCH" = "x86_64" ]; then
        sed 's/let g_sys_write: i64 = 4/let g_sys_write: i64 = 1/;s/let g_sys_read: i64 = 3/let g_sys_read: i64 = 0/;s/let g_sys_open: i64 = 5/let g_sys_open: i64 = 2/;s/let g_sys_close: i64 = 6/let g_sys_close: i64 = 3/;s/let g_sys_lseek: i64 = 199/let g_sys_lseek: i64 = 8/' examples/gemma4_cpu/syscall_test_v2.al > /tmp/syscall_test_v2_linux.al
        ./bootstrap/minica_test_build /tmp/syscall_test_v2_linux.al /tmp/syscall_test_v2.o --x86-64 --elf 2>&1 | tail -3
        cc -O2 -no-pie -o /tmp/syscall_test_v2 /tmp/syscall_test_v2.o -lm
        /tmp/syscall_test_v2 /tmp/test_data.bin
    elif [ "$ARCH" = "aarch64" ]; then
        sed 's/let g_sys_write: i64 = 4/let g_sys_write: i64 = 64/;s/let g_sys_read: i64 = 3/let g_sys_read: i64 = 63/;s/let g_sys_open: i64 = 5/let g_sys_open: i64 = 56/;s/let g_sys_close: i64 = 6/let g_sys_close: i64 = 57/;s/let g_sys_lseek: i64 = 199/let g_sys_lseek: i64 = 62/' examples/gemma4_cpu/syscall_test_v2.al > /tmp/syscall_test_v2_linux.al
        ./bootstrap/minica_test_build /tmp/syscall_test_v2_linux.al /tmp/syscall_test_v2.o --aarch64 --elf 2>&1 | tail -3
        cc -O2 -o /tmp/syscall_test_v2 /tmp/syscall_test_v2.o -lm
        /tmp/syscall_test_v2 /tmp/test_data.bin
    fi
fi

echo "=== Done ==="
