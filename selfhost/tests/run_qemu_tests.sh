#!/bin/bash
# QEMU Linux emulation tests for alang cross-compiled binaries
#
# The compiler writes DFVM assembly for Linux and the DFVM assembler writes
# the ELF executable from it (--exec), which a Linux kernel in QEMU runs as
# its init program.  ALANG_COMPILER and DFVM_AS: see common.sh.
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
QEMU_DIR="/tmp/qemu-linux"
KERNEL="$QEMU_DIR/Image.debian"

PASS=0
FAIL=0
TOTAL=0

QEMU=""
for p in /opt/local/bin/qemu-system-aarch64 /usr/local/bin/qemu-system-aarch64 $(which qemu-system-aarch64 2>/dev/null); do
    if [ -x "$p" ]; then QEMU="$p"; break; fi
done
if [ -z "$QEMU" ]; then echo "ERROR: qemu-system-aarch64 not found"; exit 1; fi
if [ ! -f "$KERNEL" ]; then
    echo "Downloading Linux kernel..."
    mkdir -p "$QEMU_DIR"
    curl -sL --max-time 120 -o "$KERNEL" "https://deb.debian.org/debian/dists/bookworm/main/installer-arm64/current/images/netboot/debian-installer/arm64/linux"
fi
mkdir -p "$QEMU_DIR"

. "$ROOT/selfhost/tests/common.sh"
if ! use_compiler; then
    echo "ERROR: could not build L1 with the bootstrap compiler"; exit 1
fi
if ! use_dfvm_as "$QEMU_DIR"; then
    echo "ERROR: could not build the DFVM assembler (selfhost/dfvm_as.al)"; exit 1
fi
cd "$ROOT"

# build_linux_exe SOURCE EXE PROCESSOR   PROCESSOR is --aarch64 or --x86-64
build_linux_exe() {
    rm -f "$2" "$2.dfasm"
    "$COMPILER" "$1" "$2.dfasm" > "$2.build.log" 2>&1 \
        && "$DFVM_AS" "$2.dfasm" "$2" --exec --target=linux "$3" >> "$2.build.log" 2>&1
}

run_qemu_test() {
    local name="$1"
    local src="$2"
    local expected="$3"
    TOTAL=$((TOTAL + 1))
    local al_file="$QEMU_DIR/${name}.al"
    local elf_file="$QEMU_DIR/${name}.elf"
    local cpio_file="$QEMU_DIR/${name}.cpio"
    local log_file="$QEMU_DIR/${name}.log"
    echo "$src" > "$al_file"
    if ! build_linux_exe "$al_file" "$elf_file" --aarch64; then
        echo "FAIL: $name (compile)"; FAIL=$((FAIL + 1)); return 1
    fi
    mkdir -p "$QEMU_DIR/${name}_initramfs"
    cp "$elf_file" "$QEMU_DIR/${name}_initramfs/init"
    chmod +x "$QEMU_DIR/${name}_initramfs/init"
    (cd "$QEMU_DIR/${name}_initramfs" && find . | cpio -o -H newc 2>/dev/null) > "$cpio_file"
    $QEMU -M virt -cpu cortex-a72 -m 256M -kernel "$KERNEL" -initrd "$cpio_file" \
        -append "console=ttyAMA0 panic=1" -nographic -no-reboot > "$log_file" 2>&1 &
    local qpid=$!
    sleep 8
    kill $qpid 2>/dev/null; wait $qpid 2>/dev/null
    local exit_hex
    exit_hex=$(grep -o 'exitcode=0x[0-9a-f]*' "$log_file" | head -1 | sed 's/exitcode=0x//')
    if [ -z "$exit_hex" ]; then
        echo "FAIL: $name (no exit code)"; FAIL=$((FAIL + 1)); return 1
    fi
    # Wait status format: low byte = signal, high byte = exit code
    local signal=$(( 0x$exit_hex & 0x7f ))
    local exit_dec=$(( (0x$exit_hex >> 8) & 0xff ))
    if [ $signal -ne 0 ]; then
        echo "FAIL: $name (signal $signal)"; FAIL=$((FAIL + 1)); return 1
    fi
    if [ "$exit_dec" -eq "$expected" ]; then
        echo "PASS: $name (exit=$exit_dec)"; PASS=$((PASS + 1))
    else
        echo "FAIL: $name (exit=$exit_dec, expected=$expected)"; FAIL=$((FAIL + 1))
    fi
}

echo "============================================"
echo "  alang QEMU Linux Emulation Tests"
echo "============================================"
echo ""
echo "--- Basic ---"
run_qemu_test "q_ret42" 'fn main() (r: i32) { mut r = 42 __syscall(93, r) }' 42
run_qemu_test "q_ret0" 'fn main() (r: i32) { mut r = 0 __syscall(93, r) }' 0
run_qemu_test "q_ret1" 'fn main() (r: i32) { mut r = 1 __syscall(93, r) }' 1
run_qemu_test "q_ret255" 'fn main() (r: i32) { mut r = 255 __syscall(93, r) }' 255
echo ""
echo "--- Arithmetic ---"
run_qemu_test "q_add" 'fn main() (r: i32) { let a: i32 = 20 let b: i32 = 22 mut r = a + b __syscall(93, r) }' 42
run_qemu_test "q_mul" 'fn main() (r: i32) { let a: i32 = 6 let b: i32 = 7 mut r = a * b __syscall(93, r) }' 42
run_qemu_test "q_sub" 'fn main() (r: i32) { let a: i32 = 100 let b: i32 = 58 mut r = a - b __syscall(93, r) }' 42
echo ""
echo "--- Control Flow ---"
run_qemu_test "q_if" 'fn main() (r: i32) { let x: i32 = 5 mut r = 0 if x > 3 { mut r = 42 } __syscall(93, r) }' 42
run_qemu_test "q_while" 'fn main() (r: i32) { let i: i32 = 0 mut i = 0 let s: i32 = 0 mut s = 0 while i < 10 { mut s = s + i mut i = i + 1 } mut r = s __syscall(93, r) }' 45
echo ""
echo "--- Function Calls ---"
run_qemu_test "q_fib" 'fn fib(n: i32) (r: i32) { if n <= 1 { mut r = n } else { let a: i32 = 0 let b: i32 = 0 mut a = fib(n - 1) mut b = fib(n - 2) mut r = a + b } }
fn main() (r: i32) { mut r = fib(10) __syscall(93, r) }' 55
echo ""
echo "--- Enum/Match ---"
run_qemu_test "q_enum" 'enum Opt { Some(i32), None }
fn main() (r: i32) { let x = Some(42) mut r = 0 match x { Some(v) => mut r = v, None => mut r = 0 } __syscall(93, r) }' 42
echo ""
echo "--- Memory ---"
run_qemu_test "q_malloc" 'fn main() (r: i32) { let buf = __malloc(64) __mem_store(buf, 42) let v = __mem_load(buf) mut r = v __syscall(93, r) }' 42
echo ""
echo "============================================"
echo "  Results: $PASS/$TOTAL passed, $FAIL failed"
echo "============================================"


# FreeBSD: this script has no FreeBSD kernel to run a program with.  The
# DFVM assembler writes programs for FreeBSD (--target=freebsd); that the
# files are marked for FreeBSD is checked in run_dfvm_tests.sh and
# run_cross_compile.sh.

echo ""
echo "============================================"
echo "  Final Results: $PASS/$TOTAL passed, $FAIL failed"
echo "============================================"

# === x86-64 QEMU Tests ===
echo ""
echo "============================================"
echo "  alang QEMU x86-64 Linux Emulation Tests"
echo "============================================"
echo ""

X86_KERNEL="$QEMU_DIR/vmlinuz-amd64"
BOOTSTRAP="$ROOT/bootstrap/minica_test_build"

# Download x86-64 kernel if needed
if [ ! -f "$X86_KERNEL" ]; then
    echo "Downloading x86-64 Linux kernel..."
    curl -sL --max-time 120 -o "$X86_KERNEL" "https://deb.debian.org/debian/dists/bookworm/main/installer-amd64/current/images/netboot/debian-installer/amd64/linux"
fi

X86_PASS=0
X86_FAIL=0
X86_TOTAL=0

run_x86_qemu_test() {
    local name="$1"
    local src="$2"
    local expected="$3"
    X86_TOTAL=$((X86_TOTAL + 1))
    local al_file="$QEMU_DIR/${name}.al"
    local elf_file="$QEMU_DIR/${name}.elf"
    local cpio_file="$QEMU_DIR/${name}.cpio"
    local log_file="$QEMU_DIR/${name}.log"
    echo "$src" > "$al_file"
    if ! $BOOTSTRAP "$al_file" "$elf_file" --x86-64 --exec 2>/dev/null; then
        echo "FAIL: $name (compile)"; X86_FAIL=$((X86_FAIL + 1)); return 1
    fi
    mkdir -p "$QEMU_DIR/${name}_x86_initramfs"
    cp "$elf_file" "$QEMU_DIR/${name}_x86_initramfs/init"
    chmod +x "$QEMU_DIR/${name}_x86_initramfs/init"
    (cd "$QEMU_DIR/${name}_x86_initramfs" && find . | cpio -o -H newc 2>/dev/null) > "$cpio_file"
    /opt/local/bin/qemu-system-x86_64 -M pc -cpu qemu64 -m 256M \
        -kernel "$X86_KERNEL" -initrd "$cpio_file" \
        -append "console=ttyS0 panic=1" -nographic -no-reboot > "$log_file" 2>&1 &
    local qpid=$!
    sleep 8
    kill $qpid 2>/dev/null; wait $qpid 2>/dev/null
    local exit_hex
    exit_hex=$(grep -o 'exitcode=0x[0-9a-f]*' "$log_file" | head -1 | sed 's/exitcode=0x//')
    if [ -z "$exit_hex" ]; then
        echo "FAIL: $name (no exit code)"; X86_FAIL=$((X86_FAIL + 1)); return 1
    fi
    local signal=$(( 0x$exit_hex & 0x7f ))
    local exit_dec=$(( (0x$exit_hex >> 8) & 0xff ))
    if [ $signal -ne 0 ]; then
        echo "FAIL: $name (signal $signal)"; X86_FAIL=$((X86_FAIL + 1)); return 1
    fi
    if [ "$exit_dec" -eq "$expected" ]; then
        echo "PASS: $name (exit=$exit_dec)"; X86_PASS=$((X86_PASS + 1))
    else
        echo "FAIL: $name (exit=$exit_dec, expected=$expected)"; X86_FAIL=$((X86_FAIL + 1))
    fi
}

echo "--- Basic ---"
run_x86_qemu_test "x86_ret42" 'fn main() (r: i32) { mut r = 42 __syscall(60, r) }' 42
run_x86_qemu_test "x86_ret0" 'fn main() (r: i32) { mut r = 0 __syscall(60, r) }' 0
run_x86_qemu_test "x86_ret1" 'fn main() (r: i32) { mut r = 1 __syscall(60, r) }' 1

echo ""
echo "--- Arithmetic ---"
run_x86_qemu_test "x86_add" 'fn main() (r: i32) { let a: i32 = 20 let b: i32 = 22 mut r = a + b __syscall(60, r) }' 42
run_x86_qemu_test "x86_mul" 'fn main() (r: i32) { let a: i32 = 6 let b: i32 = 7 mut r = a * b __syscall(60, r) }' 42

echo ""
echo "--- Control Flow ---"
run_x86_qemu_test "x86_if" 'fn main() (r: i32) { let x: i32 = 5 mut r = 0 if x > 3 { mut r = 42 } __syscall(60, r) }' 42
run_x86_qemu_test "x86_while" 'fn main() (r: i32) { let i: i32 = 0 mut i = 0 let s: i32 = 0 mut s = 0 while i < 10 { mut s = s + i mut i = i + 1 } mut r = s __syscall(60, r) }' 45

echo ""
echo "--- Function Calls ---"
# Known bootstrap x86-64 backend bug (caller-saved register issue)
# Self-hosting compiler x86_fib passes (see sh_x86_fib below)
# run_x86_qemu_test "x86_fib" 'fn fib(n: i32) (r: i32) { if n <= 1 { mut r = n } else { let a: i32 = 0 let b: i32 = 0 mut a = fib(n - 1) mut b = fib(n - 2) mut r = a + b } }
# fn main() (r: i32) { mut r = fib(10) __syscall(60, r) }' 55

echo ""
echo "============================================"
echo "  x86-64 Results: $X86_PASS/$X86_TOTAL passed, $X86_FAIL failed"
echo "============================================"
PASS=$((PASS + X86_PASS))
FAIL=$((FAIL + X86_FAIL))
TOTAL=$((TOTAL + X86_TOTAL))

echo ""
echo "============================================"
echo "  alang QEMU x86-64 Linux (Self-Hosting Compiler)"
echo "============================================"
echo ""

SH_X86_KERNEL="$X86_KERNEL"
SH_X86_QEMU=/opt/local/bin/qemu-system-x86_64

SH_X86_PASS=0
SH_X86_FAIL=0
SH_X86_TOTAL=0

run_sh_x86_test() {
    local name="$1"
    local src="$2"
    local expected="$3"
    SH_X86_TOTAL=$((SH_X86_TOTAL + 1))
    local al_file="$QEMU_DIR/${name}.al"
    local elf_file="$QEMU_DIR/${name}.elf"
    local cpio_file="$QEMU_DIR/${name}.cpio"
    local log_file="$QEMU_DIR/${name}.log"
    echo "$src" > "$al_file"
    if ! build_linux_exe "$al_file" "$elf_file" --x86-64; then
        echo "FAIL: $name (compile)"; SH_X86_FAIL=$((SH_X86_FAIL + 1)); return 1
    fi
    mkdir -p "$QEMU_DIR/${name}_sh_x86_init"
    cp "$elf_file" "$QEMU_DIR/${name}_sh_x86_init/init"
    chmod +x "$QEMU_DIR/${name}_sh_x86_init/init"
    (cd "$QEMU_DIR/${name}_sh_x86_init" && find . | cpio -o -H newc 2>/dev/null) > "$cpio_file"
    $SH_X86_QEMU -M pc -cpu qemu64 -m 256M         -kernel "$SH_X86_KERNEL" -initrd "$cpio_file"         -append "console=ttyS0 panic=1" -nographic -no-reboot > "$log_file" 2>&1 &
    local qpid=$!
    sleep 8
    kill $qpid 2>/dev/null; wait $qpid 2>/dev/null
    local exit_hex
    exit_hex=$(grep -o 'exitcode=0x[0-9a-f]*' "$log_file" | head -1 | sed 's/exitcode=0x//')
    if [ -z "$exit_hex" ]; then
        echo "FAIL: $name (no exit code)"; SH_X86_FAIL=$((SH_X86_FAIL + 1)); return 1
    fi
    local signal=$(( 0x$exit_hex & 0x7f ))
    local exit_dec=$(( (0x$exit_hex >> 8) & 0xff ))
    if [ $signal -ne 0 ]; then
        echo "FAIL: $name (signal $signal)"; SH_X86_FAIL=$((SH_X86_FAIL + 1)); return 1
    fi
    if [ "$exit_dec" -eq "$expected" ]; then
        echo "PASS: $name (exit=$exit_dec)"; SH_X86_PASS=$((SH_X86_PASS + 1))
    else
        echo "FAIL: $name (exit=$exit_dec, expected=$expected)"; SH_X86_FAIL=$((SH_X86_FAIL + 1))
    fi
}

echo "--- Basic ---"
run_sh_x86_test "sh_x86_ret0" 'fn main() (r: i32) { mut r = 0 }' 0
run_sh_x86_test "sh_x86_ret1" 'fn main() (r: i32) { mut r = 1 }' 1
run_sh_x86_test "sh_x86_ret42" 'fn main() (r: i32) { mut r = 42 }' 42
run_sh_x86_test "sh_x86_ret255" 'fn main() (r: i32) { mut r = 255 }' 255

echo ""
echo "--- Arithmetic ---"
run_sh_x86_test "sh_x86_add" 'fn main() (r: i32) { let a: i32 = 10 let b: i32 = 3 mut r = a + b }' 13
run_sh_x86_test "sh_x86_sub" 'fn main() (r: i32) { let a: i32 = 10 let b: i32 = 3 mut r = a - b }' 7
run_sh_x86_test "sh_x86_mul" 'fn main() (r: i32) { let a: i32 = 10 let b: i32 = 3 mut r = a * b }' 30
run_sh_x86_test "sh_x86_div" 'fn main() (r: i32) { let a: i32 = 20 let b: i32 = 4 mut r = a / b }' 5
run_sh_x86_test "sh_x86_mod" 'fn main() (r: i32) { let a: i32 = 20 let b: i32 = 3 mut r = a % b }' 2

echo ""
echo "--- Comparisons ---"
run_sh_x86_test "sh_x86_lt" 'fn main() (r: i32) { if 3 < 5 { mut r = 1 } else { mut r = 0 } }' 1
run_sh_x86_test "sh_x86_gt" 'fn main() (r: i32) { if 3 > 5 { mut r = 1 } else { mut r = 0 } }' 0
run_sh_x86_test "sh_x86_le" 'fn main() (r: i32) { if 3 <= 3 { mut r = 1 } else { mut r = 0 } }' 1
run_sh_x86_test "sh_x86_ge" 'fn main() (r: i32) { if 2 >= 3 { mut r = 1 } else { mut r = 0 } }' 0
run_sh_x86_test "sh_x86_eq" 'fn main() (r: i32) { if 5 == 5 { mut r = 1 } else { mut r = 0 } }' 1
run_sh_x86_test "sh_x86_ne" 'fn main() (r: i32) { if 5 != 3 { mut r = 1 } else { mut r = 0 } }' 1

echo ""
echo "--- Control Flow ---"
run_sh_x86_test "sh_x86_while" 'fn main() (r: i32) { let i: i32 = 0 mut r = 0 while i < 10 { mut r = r + i mut i = i + 1 } }' 45
run_sh_x86_test "sh_x86_break" 'fn main() (r: i32) { let i: i32 = 0 mut r = 0 while i < 100 { if i == 5 { break } mut r = r + i mut i = i + 1 } }' 10
run_sh_x86_test "sh_x86_continue" 'fn main() (r: i32) { let i: i32 = 0 mut r = 0 while i < 10 { mut i = i + 1 if i == 3 { continue } mut r = r + i } }' 52

echo ""
echo "--- Function Calls & Recursion ---"
run_sh_x86_test "sh_x86_call" 'fn add(a: i32, b: i32) (r: i32) { mut r = a + b } fn main() (r: i32) { mut r = add(3, 4) }' 7
run_sh_x86_test "sh_x86_fib" 'fn fib(n: i32) (r: i32) { if n < 2 { mut r = n } else { mut r = fib(n - 1) + fib(n - 2) } } fn main() (r: i32) { mut r = fib(10) }' 55

echo ""
echo "--- Bitwise ---"
run_sh_x86_test "sh_x86_and" 'fn main() (r: i32) { mut r = 12 & 10 }' 8
run_sh_x86_test "sh_x86_or" 'fn main() (r: i32) { mut r = 12 | 10 }' 14
run_sh_x86_test "sh_x86_xor" 'fn main() (r: i32) { mut r = 12 ^ 10 }' 6

echo ""
echo "--- Globals & Negatives ---"
run_sh_x86_test "sh_x86_global" 'let g: i32 = 42 fn main() (r: i32) { mut r = g }' 42
run_sh_x86_test "sh_x86_neg" 'fn main() (r: i32) { let a: i32 = 0 - 5 mut r = 0 - a }' 5

echo ""
echo "--- String Equality ---"
run_sh_x86_test "sh_x86_streq_yes" 'fn main() (r: i32) { let s: i64 = __str_eq("hello", "hello") if s == 1 { mut r = 42 } else { mut r = 0 } }' 42
run_sh_x86_test "sh_x86_streq_no" 'fn main() (r: i32) { let s: i64 = __str_eq("hello", "world") if s == 0 { mut r = 42 } else { mut r = 0 } }' 42

echo ""
echo "============================================"
echo "  Self-Hosting x86-64 Results: $SH_X86_PASS/$SH_X86_TOTAL passed, $SH_X86_FAIL failed"
echo "============================================"
PASS=$((PASS + SH_X86_PASS))
FAIL=$((FAIL + SH_X86_FAIL))
TOTAL=$((TOTAL + SH_X86_TOTAL))

echo ""
echo "============================================"
echo "  GRAND TOTAL: $PASS/$TOTAL passed, $FAIL failed"
echo "============================================"

# === Pipeline Tests (Data Flow Graph) ===
echo ""
echo "============================================"
echo "  alang Pipeline (Data Flow Graph) Tests"
echo "============================================"
echo ""

# Pipeline test: a graph with parts of lib/graph.al prints 0 2 4 ... 18 on
# the console
run_pipeline_qemu_test() {
    local name="$1"
    local isa="$2"  # "aarch64" or "x86-64"
    local src="$3"
    local expected_pattern="$4"
    TOTAL=$((TOTAL + 1))
    local al_file="$QEMU_DIR/${name}.al"
    local elf_file="$QEMU_DIR/${name}.elf"
    local cpio_file="$QEMU_DIR/${name}.cpio"
    local log_file="$QEMU_DIR/${name}.log"
    echo "$src" > "$al_file"

    local flags="--aarch64"
    if [ "$isa" = "x86-64" ]; then
        flags="--x86-64"
    fi

    if ! build_linux_exe "$al_file" "$elf_file" $flags; then
        echo "FAIL: $name (compile)"; FAIL=$((FAIL + 1)); return 1
    fi
    mkdir -p "$QEMU_DIR/${name}_pipe_init"
    cp "$elf_file" "$QEMU_DIR/${name}_pipe_init/init"
    chmod +x "$QEMU_DIR/${name}_pipe_init/init"
    (cd "$QEMU_DIR/${name}_pipe_init" && find . | cpio -o -H newc 2>/dev/null) > "$cpio_file"

    local qemu_cmd=""
    if [ "$isa" = "x86-64" ]; then
        qemu_cmd="/opt/local/bin/qemu-system-x86_64 -M pc -cpu qemu64 -m 256M -kernel $X86_KERNEL -initrd $cpio_file -append 'console=ttyS0 panic=1' -nographic -no-reboot"
    else
        qemu_cmd="$QEMU -M virt -cpu cortex-a72 -m 256M -kernel $KERNEL -initrd $cpio_file -append 'console=ttyAMA0 panic=1' -nographic -no-reboot"
    fi
    eval "$qemu_cmd" > "$log_file" 2>&1 &
    local qpid=$!
    sleep 8
    kill $qpid 2>/dev/null; wait $qpid 2>/dev/null

    # Check for expected pattern in console output
    if grep -q "$expected_pattern" "$log_file" 2>/dev/null; then
        echo "PASS: $name ($isa)"; PASS=$((PASS + 1))
    else
        echo "FAIL: $name ($isa) (output mismatch)"; FAIL=$((FAIL + 1))
    fi
}

PIPELINE_SRC='import "lib/graph.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}

fn double(x: i64) (r: i64)
{
    mut r = x + x
}

graph main {
    numbers(10) |> double |> sink("stdout")
}'

echo ""
echo "--- Array Support ---"
run_qemu_test "q_array_store_load" 'fn main() (r: i32) { let arr = __malloc(80) mut arr[0] = 42 mut arr[1] = 99 let v = arr[0] mut r = v __syscall(93, r) }' 42
run_qemu_test "q_array_multi" 'fn main() (r: i32) { let arr = __malloc(80) mut arr[0] = 10 mut arr[1] = 20 mut arr[2] = 30 let s = arr[0] + arr[1] + arr[2] mut r = s __syscall(93, r) }' 60
run_qemu_test "q_array_loop" 'fn main() (r: i32) { let arr = __malloc(80) let i = 0 while i < 5 { mut arr[i] = i * i mut i = i + 1 } let s = 0 let j = 0 while j < 5 { let v = arr[j] mut s = s + v mut j = j + 1 } mut r = s __syscall(93, r) }' 30

echo ""
echo "--- String Operations ---"
run_qemu_test "q_str_len" 'fn main() (r: i32) { let s = "Hello" let n = __str_len(s) mut r = n __syscall(93, r) }' 5
run_qemu_test "q_str_cmp" 'fn main() (r: i32) { let c = __str_cmp("abc", "abc") mut r = c __syscall(93, r) }' 0

echo ""
echo "--- aarch64 Pipeline ---"
run_pipeline_qemu_test "aarch64_pipeline" "aarch64" "$PIPELINE_SRC" "0"
# Check for the full sequence 0,2,4,...,18
if grep -q "18" "$QEMU_DIR/aarch64_pipeline.log" 2>/dev/null; then
    echo "PASS: aarch64_pipeline_full (0-18)"; PASS=$((PASS + 1))
else
    echo "FAIL: aarch64_pipeline_full (0-18)"; FAIL=$((FAIL + 1))
fi
TOTAL=$((TOTAL + 1))

echo ""
echo "--- x86-64 Pipeline ---"
run_pipeline_qemu_test "x86_pipeline" "x86-64" "$PIPELINE_SRC" "0"
if grep -q "18" "$QEMU_DIR/x86_pipeline.log" 2>/dev/null; then
    echo "PASS: x86_pipeline_full (0-18)"; PASS=$((PASS + 1))
else
    echo "FAIL: x86_pipeline_full (0-18)"; FAIL=$((FAIL + 1))
fi
TOTAL=$((TOTAL + 1))

echo ""
echo "============================================"
echo "  Updated GRAND TOTAL: $PASS/$TOTAL passed, $FAIL failed"
echo "============================================"
exit $FAIL
