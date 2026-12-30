#!/bin/bash
# Unit test suite for the alang self-hosting compiler.
# Tests individual language features with small .al programs: most are
# built and run, some are only compiled and assembled, and some check the
# DFVM assembly or the messages that the compiler writes.
#
# Usage:
#   ./selfhost/tests/run_tests.sh
#
# The compiler under test is L1 (/tmp/parser_test), which the seed
# (selfhost/seed.sh) builds when it is missing or older than parser.al; set ALANG_COMPILER to
# test another compiler.  The compiler writes DFVM assembly, and the DFVM
# assembler (DFVM_AS, built when not given) writes the executable from it
# with no linker.  Set ALANG_LINK=ld to let the assembler write object
# files that the system linker links instead (see common.sh).
#
# The suite also runs on Linux x86-64, with ALANG_COMPILER and DFVM_AS
# given.

set -e

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0
TOTAL=0

. "$ROOT/selfhost/tests/common.sh"

# Build L1 if it is missing or out of date
if ! use_compiler; then
    echo "FAIL: could not build the compiler (L1) with the seed"
    exit 1
fi
cd "$ROOT"

if ! use_dfvm_as "$TMPDIR"; then
    echo "FAIL: could not build the DFVM assembler (selfhost/dfvm_as.al)"
    exit 1
fi

# The numbers of this machine for the tests that make system calls
# themselves: socketpair, fcntl, close and the flag O_NONBLOCK.  macOS and
# FreeBSD have the same ones.
case "$(uname -s)" in
    Darwin|FreeBSD)
        SYS_SOCKETPAIR=135
        SYS_FCNTL=92
        SYS_CLOSE=6
        O_NONBLOCK=4
        ;;
    *)
        SYS_SOCKETPAIR=53
        SYS_FCNTL=72
        SYS_CLOSE=3
        O_NONBLOCK=2048
        ;;
esac

# report_build_failure NAME RC
# Prints the failure for a build_exe return code (1 = compiler or
# assembler, 2 = linker).
report_build_failure() {
    if [ "$2" -eq 2 ]; then
        echo "FAIL: $1 - linking failed"
    else
        echo "FAIL: $1 - compilation failed"
        cat "$TMPDIR/$1.log"
        echo ""
    fi
    FAIL=$((FAIL + 1))
}

# is_object FILE
# True when FILE is an object file for this machine.
is_object() {
    if [ "$(uname -s)" = "Darwin" ]; then
        otool -h "$1" > /dev/null 2>&1
    else
        [ "$(head -c 4 "$1" | od -An -tx1 | tr -d ' \n')" = "7f454c46" ]
    fi
}

# compile_and_check NAME SOURCE INSTRUCTION
# Compiles SOURCE and checks that the DFVM assembly has the line
# INSTRUCTION.
compile_and_check() {
    local name="$1"
    local src="$2"
    local expected="$3"
    TOTAL=$((TOTAL + 1))

    local al_file="$TMPDIR/${name}.al"
    local asm_file="$TMPDIR/${name}.dfasm"

    printf '%s\n' "$src" > "$al_file"

    if ! compile_asm "$al_file" "$asm_file" "$TMPDIR/${name}.log"; then
        # counted as failed; the suite goes on (the script runs with set -e)
        report_build_failure "$name" 1
        return 0
    fi

    if sed 's/^ *//' "$asm_file" | grep -q -F -x -- "$expected"; then
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name - expected '$expected' in the DFVM assembly"
        echo "--- DFVM assembly ---"
        sed -n '/^\.func @main/,/^\.endfunc/p' "$asm_file" | head -30
        FAIL=$((FAIL + 1))
    fi
}

# compile_only NAME SOURCE
# Just checks that SOURCE compiles and that the assembler makes a valid
# object file for this machine from the DFVM assembly.
compile_only() {
    local name="$1"
    local src="$2"
    TOTAL=$((TOTAL + 1))

    local al_file="$TMPDIR/${name}.al"
    local asm_file="$TMPDIR/${name}.dfasm"
    local o_file="$TMPDIR/${name}.o"

    printf '%s\n' "$src" > "$al_file"

    if ! compile_asm "$al_file" "$asm_file" "$TMPDIR/${name}.log"; then
        report_build_failure "$name" 1
        return 0
    fi
    rm -f "$o_file"
    if "$DFVM_AS" "$asm_file" "$o_file" --object $TARGET_FLAGS >> "$TMPDIR/${name}.log" 2>&1; then
        if is_object "$o_file"; then
            echo "PASS: $name"
            PASS=$((PASS + 1))
        else
            echo "FAIL: $name - the assembler's output is not a valid object file"
            FAIL=$((FAIL + 1))
        fi
    else
        echo "FAIL: $name - the assembler rejected the DFVM assembly"
        cat "$TMPDIR/${name}.log"
        FAIL=$((FAIL + 1))
    fi
}

HEADER='fn main() (r: i32) {'
FOOTER='    mut r = 0 }'

echo "============================================"
echo "  alang Self-Hosting Compiler Unit Tests"
echo "============================================"
echo ""

echo "--- Arithmetic Operators ---"
compile_and_check "add" \
    "$HEADER let a: i64 = 3 let b: i64 = 4 let c: i64 = 0 mut c = a + b $FOOTER" \
    "i64.add"
compile_and_check "sub" \
    "$HEADER let a: i64 = 7 let b: i64 = 2 let c: i64 = 0 mut c = a - b $FOOTER" \
    "i64.sub"
compile_and_check "mul" \
    "$HEADER let a: i64 = 3 let b: i64 = 4 let c: i64 = 0 mut c = a * b $FOOTER" \
    "i64.mul"
compile_and_check "div" \
    "$HEADER let a: i64 = 12 let b: i64 = 4 let c: i64 = 0 mut c = a / b $FOOTER" \
    "i64.div"
compile_and_check "mod" \
    "$HEADER let a: i64 = 10 let b: i64 = 3 let c: i64 = 0 mut c = a % b $FOOTER" \
    "i64.rem"

echo ""
echo "--- Bitwise Operators ---"
compile_and_check "bit_and" \
    "$HEADER let a: i64 = 255 let b: i64 = 15 let c: i64 = 0 mut c = a & b $FOOTER" \
    "i64.and"
compile_and_check "bit_or" \
    "$HEADER let a: i64 = 240 let b: i64 = 15 let c: i64 = 0 mut c = a | b $FOOTER" \
    "i64.or"
compile_and_check "bit_xor" \
    "$HEADER let a: i64 = 255 let b: i64 = 15 let c: i64 = 0 mut c = a ^ b $FOOTER" \
    "i64.xor"

echo ""
echo "--- Shift Operators ---"
compile_and_check "lshift" \
    "$HEADER let a: i64 = 1 let b: i64 = 8 let c: i64 = 0 mut c = a << b $FOOTER" \
    "i64.shl"
compile_and_check "rshift" \
    "$HEADER let a: i64 = 256 let b: i64 = 4 let c: i64 = 0 mut c = a >> b $FOOTER" \
    "i64.shr"

echo ""
echo "--- Comparison Operators ---"
compile_and_check "cmp_eq" \
    "$HEADER let a: i64 = 5 let b: i64 = 5 let c: i64 = 0 mut c = a == b $FOOTER" \
    "i64.eq"
compile_and_check "cmp_ne" \
    "$HEADER let a: i64 = 5 let b: i64 = 3 let c: i64 = 0 mut c = a != b $FOOTER" \
    "i64.ne"
compile_and_check "cmp_lt" \
    "$HEADER let a: i64 = 3 let b: i64 = 5 let c: i64 = 0 mut c = a < b $FOOTER" \
    "i64.lt"
compile_and_check "cmp_gt" \
    "$HEADER let a: i64 = 5 let b: i64 = 3 let c: i64 = 0 mut c = a > b $FOOTER" \
    "i64.gt"

echo ""
echo "--- Hex Literals ---"
compile_and_check "hex_small" \
    "$HEADER let a: i64 = 0x0F $FOOTER" \
    "push_i64 15"
compile_and_check "hex_large" \
    "$HEADER let a: i64 = 0xFFFF $FOOTER" \
    "push_i64 65535"
compile_and_check "hex_with_zero" \
    "$HEADER let a: i64 = 0x80000400 $FOOTER" \
    "push_i64 2147484672"

echo ""
echo "--- Byte Operations (used by emit32/write32) ---"
compile_and_check "byte_extract" \
    "$HEADER let v: i64 = 4277009103 let b1: i64 = 0 mut b1 = (v >> 8) & 255 $FOOTER" \
    "i64.shr"
compile_and_check "byte_mask" \
    "$HEADER let v: i64 = 4277009103 let b0: i64 = 0 mut b0 = v & 255 $FOOTER" \
    "i64.and"

echo ""
echo "--- Function Calls ---"
compile_only "fn_call" \
    'fn helper(x: i64) (r: i64) { mut r = x + 1 }
fn main() (r: i32) { let v: i64 = 0 mut v = helper(5) mut r = 0 }'

echo ""
echo "--- Control Flow ---"
compile_only "if_stmt" \
    "$HEADER let a: i64 = 5 if a > 3 { let b: i64 = 0 mut b = 1 } $FOOTER"
compile_only "while_loop" \
    "$HEADER let i: i64 = 0 while i < 10 { mut i = i + 1 } $FOOTER"

echo ""

echo "--- Enum Constructors ---"
compile_only "enum_construct" \
    'enum Opt { Has(i32), Empty }
fn main() (r: i32) { let x = Has(42) mut r = 0 }'
compile_only "enum_bare" \
    'enum Opt { Has(i32), Empty }
fn main() (r: i32) { let x = Empty mut r = 0 }'
compile_only "enum_match_bind" \
    'enum Opt { Has(i32), Empty }
fn main() (r: i32) { let x = Has(42) match x { Has(v) => mut r = v, Empty => mut r = 0 } }'

echo ""
echo "--- Match Expressions ---"
compile_only "match_3cases" \
    'enum C { Red, Green, Blue }
fn main() (r: i32) { let c = Green match c { Red => mut r = 1, Green => mut r = 2, Blue => mut r = 3 } }'

echo ""
echo "--- Spill (>25 locals) ---"
compile_only "spill_33" \
    'fn main() (r: i32) { let a0: i32 = 1 let a1: i32 = 2 let a2: i32 = 3 let a4: i32 = 5 let a5: i32 = 6 let a6: i32 = 7 let a7: i32 = 8 let a8: i32 = 9 let a9: i32 = 10 let a10: i32 = 11 let a11: i32 = 12 let a12: i32 = 13 let a13: i32 = 14 let a14: i32 = 15 let a15: i32 = 16 let a16: i32 = 17 let a17: i32 = 18 let a18: i32 = 19 let a19: i32 = 20 let a20: i32 = 21 let a21: i32 = 22 let a22: i32 = 23 let a23: i32 = 24 let a24: i32 = 25 let a25: i32 = 26 let a26: i32 = 27 let a27: i32 = 28 let a28: i32 = 29 let a29: i32 = 30 let a30: i32 = 31 let a31: i32 = 32 let a32: i32 = 33 mut r = a0 + a32 }'

echo ""
echo "--- String Builtins ---"
compile_only "str_len" \
    'fn main() (r: i32) { let s = "hello" let n = __str_len(s) mut r = 0 }'
compile_only "str_eq" \
    'fn main() (r: i32) { let eq = __str_eq("a", "b") mut r = 0 }'
compile_only "str_empty" \
    'fn main() (r: i32) { let s = "" let n = __str_len(s) mut r = 0 }'

echo ""
echo "--- Memory Builtins ---"
compile_only "mem_store_load" \
    'fn main() (r: i32) { let buf = __malloc(64) __mem_store(buf, 42) let v = __mem_load(buf) mut r = 0 }'
compile_only "byte_store_load" \
    'fn main() (r: i32) { let buf = __malloc(16) __byte_store(buf, 0, 72) let v = __byte_load(buf, 0) mut r = 0 }'
compile_only "alloca_test" \
    'fn main() (r: i32) { let buf = __alloca(32) __mem_store(buf, 99) mut r = 0 }'

echo ""
echo "--- Large Constants ---"
compile_and_check "const_32bit" \
    "$HEADER let a: i64 = 0x12345678 $FOOTER" \
    "push_i64 305419896"
compile_and_check "const_48bit" \
    "$HEADER let a: i64 = 0x123456789ABC $FOOTER" \
    "push_i64 20015998343868"
compile_and_check "const_64bit" \
    "$HEADER let a: i64 = 0x123456789ABCDEF $FOOTER" \
    "push_i64 81985529216486895"

echo ""
echo "--- Negative Numbers ---"
compile_and_check "neg_one" \
    "$HEADER let a: i64 = -1 $FOOTER" \
    "i64.neg"
compile_and_check "neg_large" \
    "$HEADER let a: i64 = -42 $FOOTER" \
    "i64.neg"

echo ""
echo "--- Deep Control Flow ---"
compile_only "nested_if_4" \
    'fn main(args: [string]) (r: i32) { let argc: i64 = args.len if argc == 1 { mut r = 1 } else { if argc == 2 { mut r = 2 } else { if argc == 3 { mut r = 3 } else { if argc == 4 { mut r = 4 } else { mut r = 99 } } } } }'
compile_only "while_break_continue" \
    'fn main() (r: i32) { let i: i32 = 0 mut i = 0 while i < 100 { mut i = i + 1 if i == 5 { } else { if i == 10 { break } } } mut r = i }'
compile_only "deep_recursion" \
    'fn f(n: i32) (r: i32) { if n <= 0 { mut r = 0 } else { mut r = f(n - 1) + 1 } }
fn main() (r: i32) { mut r = f(10) }'

echo ""
echo "--- Many Arguments ---"
compile_only "fn_8args" \
    'fn s8(a: i32, b: i32, c: i32, d: i32, e: i32, f: i32, g: i32, h: i32) (r: i32) { mut r = a + b + c + d + e + f + g + h }
fn main() (r: i32) { mut r = s8(1, 2, 3, 4, 5, 6, 7, 8) }'

echo ""
# compile_and_run NAME SOURCE EXPECTED_OUTPUT
# Builds SOURCE into an executable, runs it, and checks stdout matches EXPECTED_OUTPUT
compile_and_run() {
    local name="$1"
    local src="$2"
    local expected="$3"
    TOTAL=$((TOTAL + 1))

    local al_file="$TMPDIR/${name}.al"
    local exe_file="$TMPDIR/${name}"
    local rc=0

    printf '%s\n' "$src" > "$al_file"

    build_exe "$al_file" "$exe_file" "$TMPDIR/${name}.log" || rc=$?
    if [ $rc -ne 0 ]; then
        # counted as failed; the suite goes on (the script runs with set -e)
        report_build_failure "$name" $rc
        return 0
    fi

    # No program reads its standard input; one that tries must not wait
    # for whatever the suite was started with.
    local output
    output=$("$exe_file" < /dev/null 2>/dev/null || true)
    local clean_output
    clean_output=$(printf '%s\n' "$output" | tr -d ' \n' | head -c 1000)
    local clean_expected
    clean_expected=$(printf '%s\n' "$expected" | tr -d ' \n')
    # A fourth argument "exact" compares spaces and line breaks too.
    if [ "${4:-}" = "exact" ]; then
        clean_output="$output"
        clean_expected="$expected"
    fi

    if [ "$clean_output" = "$clean_expected" ]; then
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name - expected '$clean_expected', got '$clean_output'"
        FAIL=$((FAIL + 1))
    fi
}

# compile_fails NAME SOURCE MESSAGE
# The compiler must stop with status 1 (not with a signal, and not after
# more than 10 seconds), print MESSAGE and write no output file.
compile_fails() {
    local name="$1"
    local src="$2"
    local msg="$3"
    TOTAL=$((TOTAL + 1))

    local al_file="$TMPDIR/${name}.al"
    local o_file="$TMPDIR/${name}.dfasm"

    printf '%s\n' "$src" > "$al_file"

    local rc=0
    within 10 "$COMPILER" "$al_file" "$o_file" > "$TMPDIR/${name}.log" 2>&1 || rc=$?
    if [ $rc -ne 1 ]; then
        echo "FAIL: $name - the compiler ended with status $rc, not 1"
        FAIL=$((FAIL + 1))
    elif ! grep -a -q "$msg" "$TMPDIR/${name}.log"; then
        echo "FAIL: $name - message '$msg' not printed"
        FAIL=$((FAIL + 1))
    elif [ -e "$o_file" ]; then
        echo "FAIL: $name - an output file was written despite the error"
        FAIL=$((FAIL + 1))
    else
        echo "PASS: $name"
        PASS=$((PASS + 1))
    fi
}

# compile_warns NAME SOURCE MESSAGE WANTED
# The compile must succeed.  WANTED is yes when the compiler must print
# MESSAGE and no when it must not.
compile_warns() {
    local name="$1"
    local src="$2"
    local msg="$3"
    local wanted="$4"
    TOTAL=$((TOTAL + 1))

    local al_file="$TMPDIR/${name}.al"
    local o_file="$TMPDIR/${name}.dfasm"

    printf '%s\n' "$src" > "$al_file"

    local printed=no
    if ! $COMPILER "$al_file" "$o_file" > "$TMPDIR/${name}.log" 2>&1; then
        echo "FAIL: $name - compile failed"
        FAIL=$((FAIL + 1))
        return
    fi
    if grep -a -q "$msg" "$TMPDIR/${name}.log"; then
        printed=yes
    fi
    if [ "$printed" = "$wanted" ]; then
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name - message '$msg' printed: $printed, wanted: $wanted"
        FAIL=$((FAIL + 1))
    fi
}

echo "--- Native Float Operations ---"
compile_and_run "float_add" \
    'fn main() (r: i32) { let x: f64 = 3.14 let y: f64 = 2.86 let z = __fadd(x, y) let i = __f2i(z) println(i) mut r = 0 }' \
    "6"

compile_and_run "float_sub" \
    'fn main() (r: i32) { let x: f64 = 10.0 let y: f64 = 3.0 let z = __fsub(x, y) let i = __f2i(z) println(i) mut r = 0 }' \
    "7"

compile_and_run "float_mul" \
    'fn main() (r: i32) { let x: f64 = 1.0 let i: i32 = 0 mut i = 0 while i < 5 { mut x = __fmul(x, 2.0) mut i = i + 1 } let result = __f2i(x) println(result) mut r = 0 }' \
    "32"

compile_and_run "float_div" \
    'fn main() (r: i32) { let x: f64 = 20.0 let y: f64 = 4.0 let z = __fdiv(x, y) let i = __f2i(z) println(i) mut r = 0 }' \
    "5"

compile_and_run "float_operators" \
    'fn main() (r: i32) { let x: f64 = 42.75 let y: f64 = 1.5 let d: f64 = 0.0 mut d = x - y println(__f2i(d)) mut d = x / y println(__f2i(d)) mut d = x + y println(__f2i(d)) mut d = x * y println(__f2i(d)) mut r = 0 }' \
    "41284464"

compile_and_run "float_mark_not_inherited" \
    'fn first(a: f64, b: f64) (r: i64) { mut r = __f2i(a + b) }
fn second(p: i64) (r: i64) { mut r = 40 mut r = r * p }
fn main() (r: i32) { println(first(1.5, 2.5)) println(second(2)) mut r = 0 }' \
    "480"

compile_and_run "float_i2f_f2i" \
    'fn main() (r: i32) { let x = __i2f(42) let y = __fadd(x, __i2f(8)) let i = __f2i(y) println(i) mut r = 0 }' \
    "50"

compile_and_run "float_fn_params" \
    'fn add_f(a: f64, b: f64) (r: f64) { mut r = __fadd(a, b) }
fn main() (r: i32) { let x = add_f(3.14, 2.86) let i = __f2i(x) println(i) mut r = 0 }' \
    "6"

compile_and_run "float_compare" \
    'fn less_than(a: f64, b: f64) (r: i32) { let c = __fsub(a, b) let i = __f2i(c) if i < 0 { mut r = 1 } else { mut r = 0 } }
fn main() (r: i32) { let x: f64 = 3.14 let y: f64 = 6.28 mut r = less_than(x, y) println(r) }' \
    "1"

compile_and_run "float_fprint" \
    'fn main() (r: i32) { let x: f64 = 42.0 __fprint(x) mut r = 0 }' \
    "42"

echo "--- Integers and Floats Together ---"
# The compiler converts between whole numbers and floats where the
# bootstrap does: when a value is assigned to a variable of the other
# kind, on the whole-number side of + - * / next to a float, and for a
# whole number given to __mem_store_f32.  A float becomes a whole number
# by dropping the fraction.  The numbers of these tests are also what
# the bootstrap gives for the same statements.
compile_and_run "float_conv_assign" \
    'fn main() (r: i32) { let n: i64 = 7 let nf: f64 = 0.0 mut nf = n let a: i64 = 0 mut a = i64(nf * 1.5) println(a) mut a = i64(0.0 - 2.5) println(a) mut r = 0 }' \
    "10-2"

compile_and_run "float_conv_let" \
    'fn main() (r: i32) { let z: f64 = 3 let b: i64 = i64(z / 2.0 * 10.0) println(b) let t: f32 = 4 let ti: i64 = i64(t / 8.0 * 100.0) println(ti) mut r = 0 }' \
    "1550"

compile_and_run "float_conv_arithmetic" \
    'fn main() (r: i32) { let x: f64 = 2.5 let k: i64 = 3 println(__f2i((x + k) * 10.0)) println(__f2i((k - x) * 10.0)) println(__f2i(k * x * 10.0)) println(__f2i(k / x * 100.0)) mut r = 0 }' \
    "55575120"

compile_and_run "float_conv_loop_sum" \
    'fn main() (r: i32) { let acc: f64 = 0 let i: i64 = 0 while i < 4 { mut acc = acc + i mut i = i + 1 } println(__f2i(acc * 10.0)) mut r = 0 }' \
    "60"

# The result variable of a function has the type the function declares,
# and a call of a function with a float result is a float.
compile_and_run "float_conv_function_result" \
    'fn half(n: i64) (r: f64) { mut r = n mut r = r / 2 }
fn twice(x: f64) (r: i64) { mut r = i64(x * 2.0) }
fn main() (r: i32) { let h: f64 = half(5) println(__f2i(h * 10.0)) println(__f2i(half(3) + 1)) println(twice(2.5)) mut r = 0 }' \
    "2525"

compile_and_run "float_conv_negative" \
    'fn main() (r: i32) { let x: f64 = 2.5 let y: f64 = -x println(__f2i(y * 10.0)) let k: i64 = 4 let z: f64 = -k println(__f2i(z * 10.0)) println(__f2i(-x * 4.0)) mut r = 0 }' \
    "-25-40-10"

compile_and_run "float_conv_mem_store_f32" \
    'fn main() (r: i32) { let p = __malloc(16) __mem_store_f32(p, 3) println(__mem_load(p) & 4294967295) let k: i64 = 0 - 2 __mem_store_f32(p + 8, k) println(__mem_load(p + 8) & 4294967295) mut r = 0 }' \
    "10779361283221225472"

compile_and_run "float_conv_match_arm" \
    'enum C { A, B }
fn main() (r: i32) { let f: f64 = 0.0 let c: C = B match c { A => mut f = 1, B => mut f = 2 } println(__f2i(f * 1.5)) mut r = 0 }' \
    "3"

# A whole number is converted in a comparison with a float as well, and
# a local without a type is a float when its first value is one.
compile_and_run "float_conv_compare" \
    'fn main() (r: i32) { let x: f64 = 2.5 let k: i64 = 3 let z: f64 = 3.0 if x < k { println(1) } else { println(0) } if k < x { println(1) } else { println(0) } if x > k { println(1) } else { println(0) } if k > x { println(1) } else { println(0) } if x <= k { println(1) } else { println(0) } if k >= x { println(1) } else { println(0) } if z == k { println(1) } else { println(0) } if z != k { println(1) } else { println(0) } mut r = 0 }' \
    "10011110"

compile_and_run "float_conv_let_without_type" \
    'fn half(n: i64) (r: f64) { mut r = n mut r = r / 2 }
fn main() (r: i32) { let h = half(5) println(__f2i(h * 10.0)) let x: f64 = 2.5 let w = -x println(__f2i(w * 2.0)) mut r = 0 }' \
    "25-5"

# A name declared a second time in a function with another type has the
# new type from there on.
compile_and_run "float_conv_declared_again" \
    'fn main() (r: i32) { let i: i64 = 0 while i < 1 { let t: i64 = 7 println(t / 2) mut i = i + 1 } mut i = 0 while i < 1 { let t: f64 = 7 println(__f2i(t / 2 * 10.0)) mut i = i + 1 } mut r = 0 }' \
    "335"

# A global declared as a float is a float where it is used, and a value
# assigned to it is converted.  Its initial value can only be 0 (the
# bootstrap takes any float literal).
compile_and_run "float_conv_global" \
    'let H: f64 = 0.0
let N: i64 = 0
fn main() (r: i32) { mut H = 2.5 println(__f2i(H * 2.0)) let w: f64 = H println(__f2i(w * 4.0)) mut H = 7 println(__f2i(H * 2.0)) let k: i64 = 3 mut H = k println(__f2i(H + 0.5)) mut N = i64(3.9) println(N) println(__f2i(H + H)) mut r = 0 }' \
    "51014336"

# A float global starts with any float literal or constant whole number;
# the compiler computes its bits.
compile_and_run "float_global_initial_values" \
    'let G: f64 = 1.5
let W: f64 = 3
let N: f64 = -2.25
let E: f64 = 1e-3
fn main() (r: i32) { println(__f2i(G * 4.0)) println(__f2i(W)) println(__f2i(N * 4.0)) println(__f2i(E * 1e6)) mut r = 0 }' \
    "63-91000"

compile_fails "error_float_global_not_a_number" \
    'let G: f64 = "x"
fn main() (r: i32) { mut r = 0 }' \
    "the initial value of a float global must be a number: G"

echo "--- Route Conditions ---"
compile_and_run "route_condition_numbers" \
    'fn big(p: i64) (r: i64) { mut r = 3 }
fn mid(p: i64) (r: i64) { mut r = 2 }
fn other(p: i64) (r: i64) { mut r = 0 }
route R { p if p > 70000 => big, p if p == 65546 => mid, _ => other }
route N { q if q < 0 - 5 => big, q if q == 10 => mid, _ => other }
fn main() (r: i32) { println(R(10)) println(R(65546)) println(R(69999)) println(R(70001)) println(N(0 - 9)) println(N(10)) println(N(3)) mut r = 0 }' \
    "0203320"

compile_and_run "route_condition_expressions" \
    'fn big(p: i64) (r: i64) { mut r = 3 }
fn other(p: i64) (r: i64) { mut r = 0 }
route R { p if 100 < p => big, _ => other }
route S { p if p > 10 && p < 20 => big, _ => other }
fn main() (r: i32) { println(R(500)) println(R(5)) println(S(15)) println(S(25)) println(S(5)) mut r = 0 }' \
    "30300"

echo "--- Module Imports ---"
# Create test module in /tmp (fixed path for import resolution)
mkdir -p /tmp/alang_test_mod
echo 'fn double(x: i32) (r: i32) { mut r = x + x }' > /tmp/alang_test_mod/util.al
echo 'fn square(x: i32) (r: i32) { mut r = x * x }' >> /tmp/alang_test_mod/util.al
echo 'fn max_val(a: i32, b: i32) (r: i32) { if a > b { mut r = a } else { mut r = b } }' >> /tmp/alang_test_mod/util.al

compile_and_run "import_basic" \
    'import "/tmp/alang_test_mod/util.al"
fn main() (r: i32) { println(double(21)) mut r = 0 }' \
    "42"

compile_and_run "import_multi_fn" \
    'import "/tmp/alang_test_mod/util.al"
fn main() (r: i32) { println(double(21)) println(square(7)) println(max_val(3, 8)) mut r = 0 }' \
    "42498"

compile_and_run "import_and_call" \
    'import "/tmp/alang_test_mod/util.al"
fn compute(x: i32) (r: i32) { mut r = square(double(x)) }
fn main() (r: i32) { println(compute(3)) mut r = 0 }' \
    "36"

compile_and_run "use_as_import" \
    'use "/tmp/alang_test_mod/util.al"
fn main() (r: i32) { println(double(21)) println(square(7)) mut r = 0 }' \
    "4249"

echo "--- Visibility (pub keyword) ---"
echo 'pub fn triple(x: i32) (r: i32) { mut r = x * 3 }' >> /tmp/alang_test_mod/util.al
echo 'pub fn half(x: i32) (r: i32) { mut r = x / 2 }' >> /tmp/alang_test_mod/util.al

compile_and_run "pub_fn" \
    'import "/tmp/alang_test_mod/util.al"
fn main() (r: i32) { println(triple(7)) mut r = 0 }' \
    "21"

compile_and_run "pub_fn_multi" \
    'import "/tmp/alang_test_mod/util.al"
fn main() (r: i32) { println(triple(7)) println(half(10)) mut r = 0 }' \
    "215"

echo "--- Channel Builtins ---"
compile_and_run "chan_create"     "fn main() (r: i32) { let ch = __chan_create(4) println(ch > 0) mut r = 0 }"     "true"

compile_and_run "chan_send_recv"     "fn main() (r: i32) { let ch = __chan_create(4) let s = __chan_send(ch, 42) let v = __chan_recv(ch) println(s) println(v) mut r = 0 }"     "142"

compile_and_run "chan_multi_send_recv"     "fn main() (r: i32) { let ch = __chan_create(8) let s1 = __chan_send(ch, 10) let s2 = __chan_send(ch, 20) let s3 = __chan_send(ch, 30) let v1 = __chan_recv(ch) let v2 = __chan_recv(ch) let v3 = __chan_recv(ch) println(v1) println(v2) println(v3) mut r = 0 }"     "102030"

compile_and_run "chan_full"     "fn main() (r: i32) { let ch = __chan_create(2) let s1 = __chan_send(ch, 1) let s2 = __chan_send(ch, 2) let s3 = __chan_send(ch, 3) println(s1) println(s2) println(s3) mut r = 0 }"     "110"

compile_and_run "chan_empty"     "fn main() (r: i32) { let ch = __chan_create(4) let v = __chan_recv(ch) println(v) mut r = 0 }"     "0"

compile_and_run "chan_wraparound"     "fn main() (r: i32) { let ch = __chan_create(2) let a = __chan_send(ch, 100) let b = __chan_send(ch, 200) let c = __chan_send(ch, 300) let v1 = __chan_recv(ch) let d = __chan_send(ch, 300) let v2 = __chan_recv(ch) let v3 = __chan_recv(ch) println(v1) println(v2) println(v3) mut r = 0 }"     "100200300"

compile_and_run "chan_fifo_order"     "fn main() (r: i32) { let ch = __chan_create(4) let i = 0 while i < 4 { let s = __chan_send(ch, i * 10 + 5) mut i = i + 1 } let v0 = __chan_recv(ch) let v1 = __chan_recv(ch) let v2 = __chan_recv(ch) let v3 = __chan_recv(ch) println(v0) println(v1) println(v2) println(v3) mut r = 0 }"     "5152535"

echo "--- Coroutines (Native) ---"
compile_and_run "coro_single_yield"     "coro gen() (r: i32) { yield 42 }
fn main() (r: i32) { let s = __coro_create(gen); let v = __coro_resume(s); println(v); mut r = 0 }"     "42"

compile_and_run "coro_multi_yield"     "coro doubler() (r: i32) { yield 100; yield 200; yield 300 }
fn main() (r: i32) { let s = __coro_create(doubler); let v1 = __coro_resume(s); println(v1); let v2 = __coro_resume(s); println(v2); let v3 = __coro_resume(s); println(v3); mut r = 0 }"     "100200300"

compile_and_run "coro_with_params"     "coro counter(n: i32) (r: i32) { yield n; yield n + 1; yield n + 2 }
fn main() (r: i32) { let s = __coro_create(counter, 5); let v1 = __coro_resume(s); println(v1); let v2 = __coro_resume(s); println(v2); let v3 = __coro_resume(s); println(v3); mut r = 0 }"     "567"

compile_and_run "coro_done"     "coro gen() (r: i32) { yield 42 }
fn main() (r: i32) { let s = __coro_create(gen); let v = __coro_resume(s); let v2 = __coro_resume(s); let d = __coro_done(s); println(d); mut r = 0 }"     "1"

compile_and_run "coro_interleaved"     "coro gen1() (r: i32) { yield 10; yield 20 }
coro gen2() (r: i32) { yield 100; yield 200 }
fn main() (r: i32) { let s1 = __coro_create(gen1); let s2 = __coro_create(gen2); let a = __coro_resume(s1); println(a); let b = __coro_resume(s2); println(b); let c = __coro_resume(s1); println(c); let d = __coro_resume(s2); println(d); mut r = 0 }"     "1010020200"

echo "--- Stream Types ---"
compile_and_run "stream_coro_ret"     "coro gen() (r: stream<i32>) { yield 42 }
fn main() (r: i32) { let s = __coro_create(gen); let v = __coro_resume(s); println(v); mut r = 0 }"     "42"

compile_and_run "stream_coro_multi"     "coro gen() (r: stream<i32>) { yield 1; yield 2; yield 3 }
fn main() (r: i32) { let s = __coro_create(gen); let v1 = __coro_resume(s); let v2 = __coro_resume(s); let v3 = __coro_resume(s); println(v1); println(v2); println(v3); mut r = 0 }"     "123"

compile_and_run "stream_coro_params"     "coro counter(n: i32) (r: stream<i32>) { yield n; yield n + 1; yield n + 2 }
fn main() (r: i32) { let s = __coro_create(counter, 10); let v1 = __coro_resume(s); let v2 = __coro_resume(s); let v3 = __coro_resume(s); println(v1); println(v2); println(v3); mut r = 0 }"     "101112"

compile_and_run "stream_var_decl"     "fn main() (r: i32) { let x: stream<i32> = 0; let y: stream<i64> = 0; println(99); mut r = 0 }"     "99"

compile_and_run "stream_coro_with_chan"     "coro producer(ch: i64) (r: stream<i32>) { let s = __chan_send(ch, 77); yield 1 }
fn main() (r: i32) { let ch = __chan_create(8); let p = __coro_create(producer, ch); let d = __coro_resume(p); let v = __chan_recv(ch); println(v); mut r = 0 }"     "77"

echo "--- Channel + Coroutine Integration ---"
compile_and_run "chan_coro_send"     "coro producer(ch: i64) (r: i32) { let s = __chan_send(ch, 42); yield 1 }
fn main() (r: i32) { let ch = __chan_create(8); let p = __coro_create(producer, ch); let d = __coro_resume(p); let v = __chan_recv(ch); println(v); mut r = 0 }"     "42"

compile_and_run "chan_coro_recv"     "coro consumer(ch: i64) (r: i64) { let v = __chan_recv(ch); yield v }
fn main() (r: i32) { let ch = __chan_create(8); let s = __chan_send(ch, 99); let c = __coro_create(consumer, ch); let v = __coro_resume(c); println(v); mut r = 0 }"     "99"

compile_and_run "chan_coro_producer_consumer"     "coro producer(ch: i64) (r: i64) { let i = 0; while i < 3 { let s = __chan_send(ch, i * i); yield i; mut i = i + 1 }; yield 999 }
coro consumer(ch: i64) (r: i64) { let i = 0; while i < 3 { let v = __chan_recv(ch); yield v; mut i = i + 1 }; yield 999 }
fn main() (r: i32) { let ch = __chan_create(8); let p = __coro_create(producer, ch); let c = __coro_create(consumer, ch); let i = 0; while i < 3 { let d1 = __coro_resume(p); let v = __coro_resume(c); println(v); mut i = i + 1 }; mut r = 0 }"     "014"

compile_and_run "chan_coro_multi_send"     "coro producer(ch: i64) (r: i32) { let s1 = __chan_send(ch, 10); let s2 = __chan_send(ch, 20); let s3 = __chan_send(ch, 30); yield 1 }
fn main() (r: i32) { let ch = __chan_create(8); let p = __coro_create(producer, ch); let d = __coro_resume(p); let v1 = __chan_recv(ch); let v2 = __chan_recv(ch); let v3 = __chan_recv(ch); println(v1); println(v2); println(v3); mut r = 0 }"     "102030"

echo "--- Await Loop ---"

compile_and_run "await_from_main"     "coro gen() (r: i64) { yield 42; mut r = 0 }
fn main() { let s = __coro_create(gen); let v = await s; println(v) }"     "42"

compile_and_run "await_coro_simple"     "coro producer() (r: i64) { yield 42; mut r = 0 }
coro consumer() (r: i64) { let s = __coro_create(producer); let v = await s; yield v; mut r = 0 }
fn main() { let s = __coro_create(consumer); let v = __coro_resume(s); println(v) }"     "42"

compile_and_run "await_loop_multi"     "coro producer() (r: i64) { yield 10; yield 20; yield 30; mut r = 0 }
coro consumer() (r: i64) { let s = __coro_create(producer); let v1 = await s; yield v1; let v2 = await s; yield v2; let v3 = await s; yield v3; mut r = 0 }
fn main() { let s = __coro_create(consumer); let v1 = __coro_resume(s); println(v1); let v2 = __coro_resume(s); println(v2); let v3 = __coro_resume(s); println(v3) }"     "10
20
30"

echo "--- Multi-Port Coroutines ---"

compile_and_run "multiport_basic" \
    'coro gen() (r: i64) { __yield_to(0, 42); mut r = 0 } fn main() { let s = __coro_create(gen); let v = __coro_resume(s); let p = __coro_port(s); println(v); println(p) }' \
    "42
0"

compile_and_run "multiport_alternating" \
    'coro gen() (r: i64) { __yield_to(0, 100); __yield_to(1, 200); __yield_to(0, 300); __yield_to(1, 400); mut r = 0 } fn main() { let s = __coro_create(gen); let v1 = __coro_resume(s); let p1 = __coro_port(s); let v2 = __coro_resume(s); let p2 = __coro_port(s); let v3 = __coro_resume(s); let p3 = __coro_port(s); let v4 = __coro_resume(s); let p4 = __coro_port(s); println(v1); println(p1); println(v2); println(p2); println(v3); println(p3); println(v4); println(p4) }' \
    "100
0
200
1
300
0
400
1"

echo "--- Cooperative Scheduler ---"
compile_and_run "sched_basic"     "coro gen() (r: stream<i32>) { yield 42 }
fn main() (r: i32) { let q = __sched_create(); let c = __coro_create(gen); __sched_spawn(q, c); __sched_run(q); println(111); mut r = 0 }"     "111"

compile_and_run "sched_multi_coro"     "coro gen() (r: stream<i32>) { yield 42 }
coro gen2() (r: stream<i32>) { yield 99 }
fn main() (r: i32) { let q = __sched_create(); let c1 = __coro_create(gen); let c2 = __coro_create(gen2); __sched_spawn(q, c1); __sched_spawn(q, c2); __sched_run(q); println(777); mut r = 0 }"     "777"

echo "--- Blocking Channels ---"
compile_and_run "chan_send_b"     "coro producer(ch: i64) (r: stream<i32>) { let s = __chan_send_b(ch, 42); yield 1 }
fn main() (r: i32) { let ch = __chan_create(4); let q = __sched_create(); let p = __coro_create(producer, ch); __sched_spawn(q, p); __sched_run(q); let v = __chan_recv(ch); println(v); mut r = 0 }"     "42"

compile_and_run "chan_blocking_pc"     "coro producer(ch: i64) (r: stream<i32>) { let i = 1; while i <= 3 { let s = __chan_send_b(ch, i * i); yield 0; mut i = i + 1 }; yield 0 }
coro consumer(ch: i64) (r: stream<i32>) { let i = 0; while i < 3 { let v = __chan_recv_b(ch); println(v); yield 0; mut i = i + 1 }; yield 0 }
fn main() (r: i32) { let ch = __chan_create(2); let q = __sched_create(); let p = __coro_create(producer, ch); let c = __coro_create(consumer, ch); __sched_spawn(q, p); __sched_spawn(q, c); __sched_run(q); mut r = 0 }"     "149"

compile_and_run "chan_blocking_backpressure"     "coro producer(ch: i64) (r: stream<i32>) { let i = 0; while i < 5 { let s = __chan_send_b(ch, i * 10); yield 0; mut i = i + 1 }; yield 0 }
coro consumer(ch: i64) (r: stream<i32>) { let i = 0; while i < 5 { let v = __chan_recv_b(ch); println(v); yield 0; mut i = i + 1 }; yield 0 }
fn main() (r: i32) { let ch = __chan_create(1); let q = __sched_create(); let p = __coro_create(producer, ch); let c = __coro_create(consumer, ch); __sched_spawn(q, p); __sched_spawn(q, c); __sched_run(q); mut r = 0 }"     "010203040"

echo "--- Closures ---"
compile_and_run "closure_basic"     'fn main() (r: i32) { let f = |x| x * 2; let result = __call_fn(f, 21); println(result); mut r = 0 }'     "42"

compile_and_run "closure_multi_param"     'fn main() (r: i32) { let add = |x, y| x + y; let result = __call_fn(add, 15, 27); println(result); mut r = 0 }'     "42"

compile_and_run "closure_no_param"     'fn main() (r: i32) { let f = || 42; let result = __call_fn(f); println(result); mut r = 0 }'     "42"

compile_and_run "closure_three_params"     'fn main() (r: i32) { let f = |a, b, c| a * 100 + b * 10 + c; let result = __call_fn(f, 1, 2, 3); println(result); mut r = 0 }'     "123"

compile_and_run "closure_multiple_calls"     'fn main() (r: i32) { let double = |x| x * 2; let r1 = __call_fn(double, 5); let r2 = __call_fn(double, 10); println(r1); println(r2); mut r = 0 }'     "1020"

compile_and_run "closure_address_nonzero"     'fn main() (r: i32) { let f = |x| x + 1; let addr = f; if addr > 0 { println(1) } else { println(0) }; mut r = 0 }'     "1"

echo "--- Graph Pipeline Closures ---"
# The parts of lib/graph.al with closures; the numbers come from a file
printf '\001\000\000\000\000\000\000\000\002\000\000\000\000\000\000\000\003\000\000\000\000\000\000\000' > "$TMPDIR/graph_cl_input.bin"

compile_and_run "graph_closure_identity" \
    'import "lib/graph.al"
graph main { source("file:'"$TMPDIR"'/graph_cl_input.bin") |> map(|x| x) |> sink("stdout") }' \
    "123"

compile_and_run "graph_closure_double" \
    'import "lib/graph.al"
graph main { source("file:'"$TMPDIR"'/graph_cl_input.bin") |> map(|x| x * 2) |> sink("stdout") }' \
    "246"

compile_and_run "graph_closure_add1" \
    'import "lib/graph.al"
graph main { source("file:'"$TMPDIR"'/graph_cl_input.bin") |> map(|x| x + 1) |> sink("stdout") }' \
    "234"

compile_and_run "graph_closure_filter" \
    'import "lib/graph.al"
graph main { source("file:'"$TMPDIR"'/graph_cl_input.bin") |> filter(|x| x > 1) |> sink("stdout") }' \
    "23"

# A file sink replaces the file.  It was opened with the Linux flag value
# on every system, which has no O_TRUNC on macOS: a longer old file kept
# its tail.  The input is 24 bytes, the old output file 40.
printf '%s' "0123456789012345678901234567890123456789" > "$TMPDIR/graph_sink_out.bin"
compile_and_run "graph_file_sink_runs" \
    'import "lib/graph.al"
graph main { source("file:'"$TMPDIR"'/graph_cl_input.bin") |> map(|x| x * 2) |> sink("file:'"$TMPDIR"'/graph_sink_out.bin") }' \
    ""
TOTAL=$((TOTAL + 1))
SINK_SIZE=$(wc -c < "$TMPDIR/graph_sink_out.bin" | tr -d ' ')
if [ "$SINK_SIZE" = "24" ]; then
    echo "PASS: graph_file_sink_truncates"
    PASS=$((PASS + 1))
else
    echo "FAIL: graph_file_sink_truncates - the output file has $SINK_SIZE bytes, wanted 24"
    FAIL=$((FAIL + 1))
fi

compile_and_run "graph_closure_reduce" \
    'import "lib/graph.al"
graph main { source("file:'"$TMPDIR"'/graph_cl_input.bin") |> reduce(|x, acc| x + acc, 0) |> sink("stdout") }' \
    "6"

echo "--- Operator Chains ---"
# Operators of one precedence level group from the left when they are
# mixed.  The parser used to read each operator in a loop of its own, so
# a - b + c stopped after a - b and the rest was lost.
compile_and_run "chain_sub_add" \
    'fn main() (r: i64) { let a: i64 = 50 let b: i64 = 20 let c: i64 = 3 println(a - b + c) println((a - b + c) * 2) println(2 * (a - b + c)) println(a - b - c + 1 - 2 + a) mut r = 0 }' \
    "33666676"

compile_and_run "chain_div_mod_mul" \
    'fn main() (r: i64) { let a: i64 = 50 let b: i64 = 20 let c: i64 = 3 println(a / c * 2) println(a % b * c) println(a % b / c) println(a * c / b % 4) mut r = 0 }' \
    "323033"

compile_and_run "chain_shift_and_or" \
    'fn main() (r: i64) { let a: i64 = 50 let c: i64 = 3 println(c << 2 | 1) println(a >> 1 & 7) mut r = 0 }' \
    "131"

compile_and_run "chain_compare" \
    'fn main() (r: i64) { let a: i64 = 50 let b: i64 = 20 let c: i64 = 3 if a - b + c > 30 { println(1) } else { println(0) } if c <= 3 == true { println(1) } else { println(0) } if a != 50 == false { println(1) } else { println(0) } mut r = 0 }' \
    "111"

echo "--- Regressions: review fixes of December 2026 ---"

# Every closure stage used to share the slot fp-160, so a graph with two
# closures called the last one for both stages (printed 201 202 203).
compile_and_run "graph_closure_two_stages" \
    'import "lib/graph.al"
graph main { source("file:'"$TMPDIR"'/graph_cl_input.bin") |> map(|x| x * 2) |> map(|y| y + 100) |> sink("stdout") }' \
    "102104106"

compile_and_run "graph_closure_three_stages" \
    'import "lib/graph.al"
graph main { source("file:'"$TMPDIR"'/graph_cl_input.bin") |> map(|x| x * 2) |> filter(|y| y > 2) |> map(|z| z + 100) |> sink("stdout") }' \
    "104106"

# Coroutines between the parts.  Every coroutine stage used to keep its
# handle in x21, and a stage after a coroutine was ignored by the sink.
compile_and_run "graph_coro_two_stages" \
    'import "lib/graph.al"
coro gen(from: chan<i64>, to: chan<i64>) { for v in from { __chan_send_b(to, v * 10) } }
coro gen2(from: chan<i64>, to: chan<i64>) { for v in from { __chan_send_b(to, v / 10 + 6) } }
graph main { source("file:'"$TMPDIR"'/graph_cl_input.bin") |> gen |> gen2 |> sink("stdout") }' \
    "789"

compile_and_run "graph_coro_then_closure" \
    'import "lib/graph.al"
coro gen(from: chan<i64>, to: chan<i64>) { for v in from { __chan_send_b(to, v * 10) } }
graph main { source("file:'"$TMPDIR"'/graph_cl_input.bin") |> gen |> map(|x| x + 1) |> sink("stdout") }' \
    "112131"

compile_and_run "graph_coro_then_fn" \
    'import "lib/graph.al"
coro gen(from: chan<i64>, to: chan<i64>) { for v in from { __chan_send_b(to, v * 10) } }
fn inc(x: i64) (r: i64) { mut r = x + 5 }
graph main { source("file:'"$TMPDIR"'/graph_cl_input.bin") |> gen |> inc |> sink("stdout") }' \
    "152535"

# x1/vs and c1/as have the same djb2 hash, and so do ts/v1 and sz/u8.
# Names used to be compared by hash only (printed 22 22 44 44).
compile_and_run "name_collision_locals" \
    'fn main() (r: i32) { let x1: i64 = 11 let vs: i64 = 22 let c1: i64 = 33 let as: i64 = 44 println(x1) println(vs) println(c1) println(as) mut r = 0 }' \
    "11223344"

compile_and_run "name_collision_globals_and_functions" \
    'let ts: i64 = 5
let v1: i64 = 6
fn sz(a: i64) (r: i64) { mut r = a + 1 }
fn u8(a: i64) (r: i64) { mut r = a + 100 }
fn main() (r: i32) { println(ts) println(v1) println(sz(1)) println(u8(1)) mut r = 0 }' \
    "562101"

# A channel used to be one 4096-byte page whatever its capacity, so more
# than 508 slots overflowed it.
compile_and_run "chan_capacity_2000" \
    'fn main() (r: i32) { let ch = __chan_create(2000) let i = 0 while i < 2000 { let s = __chan_send(ch, i * 3); mut i = i + 1 } let full = __chan_send(ch, 1) let sum = 0 mut i = 0 while i < 2000 { let v = __chan_recv(ch); mut sum = sum + v; mut i = i + 1 } println(full) println(sum) mut r = 0 }' \
    "05997000"

# __socket_send and __socket_recv used to issue link(2) and geteuid(2) on
# macOS.  The pair of sockets comes from the socketpair system call.
compile_and_run "socket_send_recv_socketpair" \
    "fn main() (r: i32) { let sv = __malloc(16) let rc = __syscall($SYS_SOCKETPAIR, 1, 1, 0, sv) let fds = __mem_load(sv) let a = fds & 4294967295 let b = fds >> 32 let buf = __malloc(16) let buf2 = __malloc(16) __mem_store(buf, 12345) let n = __socket_send(a, buf, 8, 0) let m = __socket_recv(b, buf2, 8, 0) println(rc) println(n) println(m) println(__mem_load(buf2)) mut r = 0 }" \
    "08812345"

# __socket_close used to be compiled as connect(2), so the descriptor
# stayed open.  A closed descriptor number is handed out again.
compile_and_run "socket_close_closes" \
    'fn main() (r: i32) { let a = __socket_create(2, 1, 0) let c = __socket_close(a) let b = __socket_create(2, 1, 0) if a == b { println(1) } else { println(0) } println(c) mut r = 0 }' \
    "10"

# __fcntl_set_nonblock used to set 0x80, which is O_SYNC on macOS and
# FreeBSD; O_NONBLOCK is 4 there and 2048 on Linux.  The test reads the
# flags with fcntl (3 = F_GETFL).
compile_and_run "fcntl_set_nonblock_sets_the_flag" \
    "fn main() (r: i32) { let sv = __malloc(16) let rc = __syscall($SYS_SOCKETPAIR, 1, 1, 0, sv) let fds = __mem_load(sv) let a = fds & 4294967295 let before = __syscall($SYS_FCNTL, a, 3, 0) let s = __fcntl_set_nonblock(a) let after = __syscall($SYS_FCNTL, a, 3, 0) println(before & $O_NONBLOCK) println(s) println(after & $O_NONBLOCK) mut r = 0 }" \
    "00$O_NONBLOCK"

# Arguments 7 and 8 of a call used to be dropped (only X0 to X5 were
# loaded), and a ninth was refused.  DFVM passes arguments on its stack,
# so their number has no limit.
compile_and_run "call_with_eight_arguments" \
    'fn w8(a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64) (r: i64) { mut r = a + b * 10 + c * 100 + d * 1000 + e * 10000 + f * 100000 + g * 1000000 + h * 10000000 }
fn w7(a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64) (r: i64) { let t: i64 = 0 mut t = w8(g, f, e, d, c, b, a, 9) mut r = t + g }
fn main() (r: i32) { println(w8(1, 2, 3, 4, 5, 6, 7, 8)) println(w7(1, 2, 3, 4, 5, 6, 7)) mut r = 0 }' \
    "8765432191234574"

compile_and_run "call_with_twelve_arguments" \
    'fn w12(a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64, i: i64, j: i64, k: i64, l: i64) (r: i64) { mut r = a * 100000 + f * 1000 + i * 100 + k * 10 + l }
fn main() (r: i32) { println(w12(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12)) mut r = 0 }' \
    "107022"

# A call with another number of arguments than the function has
# parameters used to compile: missing arguments were whatever the
# registers held.
# A word of the language as a name: the name of the function was lost, and
# the compiler read address 0; the parameter and the variable were
# skipped, and the program did something else.
compile_fails "error_parameter_is_keyword" \
'fn f(in: i64) (r: i64) { mut r = in }
fn main() (r: i32) { println(f(3)) mut r = 0 }' \
    "error: line 1: a parameter needs a name"

compile_fails "error_variable_is_keyword" \
'fn main() (r: i32) {
    let route: i64 = 3
    mut r = 0 }' \
    "error: line 2: a variable needs a name"

compile_fails "error_function_without_name" \
'fn route(x: i64) (r: i64) { mut r = x }
fn main() (r: i32) { mut r = 0 }' \
    "a function needs a name"

# true and false as names: a variable of that name was made, and every use
# of it was the literal (let true = 5 then println(true) printed 1).
compile_fails "error_variable_is_true" \
'fn main() (r: i32) {
    let true = 5
    println(true)
    mut r = 0 }' \
    "error: line 2: a variable needs a name that is not a word of the language (such as in or loop): true"

compile_fails "error_parameter_is_false" \
'fn f(false: i64) (r: i64) { mut r = 1 }
fn main() (r: i32) { mut r = f(0) }' \
    "a variable needs a name that is not a word of the language (such as in or loop): false"

compile_fails "error_function_is_true" \
'fn true() (r: i64) { mut r = 1 }
fn main() (r: i32) { mut r = 0 }' \
    "error: line 1: a function needs a name that is not a word of the language (such as route or loop): true"

compile_fails "error_global_is_false" \
'let false: i64 = 3
fn main() (r: i32) { mut r = 0 }' \
    "error: line 1: a global needs a name that is not a word of the language (such as in or loop): false"

compile_fails "error_wrong_argument_count" \
    'fn f(a: i64, b: i64) (r: i64) { mut r = a + b }
fn main() (r: i32) { mut r = f(1, 2, 3) }' \
    "wrong number of arguments: f"

# A match arm with a block used to parse into a match that did nothing.
# An arm may be a block with any number of statements.
compile_and_run "match_arm_block" \
    'enum Color { Red, Green }
fn pick(c: Color) (r: i64) { mut r = 0 match c { Red => { let a = 1 mut r = a + 10 }, Green => mut r = 2 } }
fn main() (r: i64) { println(pick(Red)) println(pick(Green)) mut r = 0 }' \
    "11 2"

# A name that starts like __mem_load or __mem_store used to be compiled as
# that builtin (__mem_load_bf16, __mem_load_f32 and __mem_store_f32 were,
# before they became builtins of their own: see float_memory_f32).
compile_fails "error_unknown_mem_builtin" \
    'fn main() (r: i32) { let p = __malloc(64) __mem_store_f16(p, 1.5) println(__mem_load_f16(p)) mut r = 0 }' \
    "unknown builtin function: __mem_store_f16"

# A main without a result used to exit with whatever was left in X0 (255
# here), which the example runner can take for a crash.  It exits 0.
compile_and_run "main_without_result_runs" \
    'fn work(a: i64) (r: i64) { mut r = a + 200 }
fn main() { println(5) let x = work(55) }' \
    "5"
TOTAL=$((TOTAL + 1))
MAIN_RC=0
"$TMPDIR/main_without_result_runs" > /dev/null 2>&1 || MAIN_RC=$?
if [ "$MAIN_RC" = "0" ]; then
    echo "PASS: main_without_result_exits_0"
    PASS=$((PASS + 1))
else
    echo "FAIL: main_without_result_exits_0 - exit status $MAIN_RC, wanted 0"
    FAIL=$((FAIL + 1))
fi

# A failed system call gives a negative number.  macOS returns the positive
# error number with the carry flag set; the code did not read the flag, so
# close(99) gave 9 instead of -9 (EBADF).
compile_and_run "syscall_error_is_negative" \
    "fn main() (r: i32) { println(__syscall($SYS_CLOSE, 99)) if __syscall($SYS_CLOSE, 0 - 1) < 0 { println(1) } else { println(0) } let s = __socket_listen(99, 1) if s < 0 { println(1) } else { println(0) } mut r = 0 }" \
    "-911"

# A struct local took one stack slot, so its second field shared memory
# with the next local (p.y read 22 here).
compile_and_run "struct_local_keeps_its_fields" \
    'struct P { x: i64, y: i64, z: i64 }
struct Q { a: i64, b: i64 }
fn main() (r: i32) { let before: i64 = 11 let p: P = P { x: 1, y: 2 } let q: Q = Q { a: 5, b: 6 } let after: i64 = 22 mut p.z = 7 mut q.b = q.b + p.z println(p.x) println(p.y) println(p.z) println(q.a) println(q.b) println(before) println(after) mut r = 0 }' \
    "1275131122"

# The same for a let without a type: the local takes the slots of the
# fields that the literal sets.
compile_and_run "struct_local_without_type" \
    'struct Q { a: i64, b: i64 }
fn main() (r: i32) { let q = Q { a: 5, b: 6 } let after: i64 = 22 println(q.a) println(q.b) println(after) mut r = 0 }' \
    "5622"

# On x86-64 __malloc left the stack pointer 160 bytes low, so a __malloc
# inside an expression lost the values the expression had pushed before it.
compile_and_run "malloc_inside_an_expression" \
    'fn main() (r: i32) { let s: i64 = 0 mut s = __malloc(24) let a: i64 = 0 mut a = 1000000 + (__malloc(64) & 0) println(a) __mem_store(s + 8, __malloc(64) & 0) __mem_store(s + 16, 7) println(__mem_load(s + 8) + __mem_load(s + 16)) mut r = 0 }' \
    "10000007"

# examples/lang/modules/stdlib.al has no main, so no test ran it.  72 of
# its memory stores had become loads (nothing was ever written),
# insertion_sort lost the place of the key, and crc32 read two table
# entries as one.  This runs its lists, stack, vector, queue, hash maps,
# tuples, sorts, fat strings, crc32 and str_split.
compile_and_run "stdlib_data_structures" "$(cat "$ROOT/examples/lang/modules/stdlib.al")"'
fn main() (r: i32) {
    let h: i64 = 0
    mut h = ll_push(h, 11)
    mut h = ll_push(h, 22)
    mut h = ll_push(h, 33)
    println(ll_len(h))
    println(ll_get(h, 0))
    println(ll_get(h, 2))
    let s: i64 = stack_new(8)
    stack_push(s, 5)
    stack_push(s, 6)
    stack_push(s, 7)
    println(stack_size(s))
    println(stack_pop(s))
    println(stack_pop(s))
    println(stack_size(s))
    let v: i64 = vec_new()
    let i: i64 = 0
    while i < 20 {
        vec_push(v, i * 3)
        mut i = i + 1
    }
    println(vec_len(v))
    println(vec_get(v, 19))
    vec_set(v, 3, 1000)
    println(vec_get(v, 3))
    println(vec_pop(v))
    println(vec_len(v))
    let q: i64 = queue_new(4)
    queue_enqueue(q, 41)
    queue_enqueue(q, 42)
    queue_enqueue(q, 43)
    println(queue_size(q))
    println(queue_dequeue(q))
    println(queue_dequeue(q))
    println(queue_size(q))
    let m: i64 = hashmap_new(16)
    hashmap_insert(m, 7, 70)
    hashmap_insert(m, 23, 230)
    hashmap_insert(m, 7, 71)
    println(hashmap_size(m))
    println(hashmap_get(m, 7))
    println(hashmap_get(m, 23))
    println(hashmap_contains(m, 99))
    hashmap_remove(m, 7)
    println(hashmap_size(m))
    let t: i64 = tuple3(1, 2, 3)
    tuple_set(t, 1, 20)
    println(tuple_get(t, 0) + tuple_get(t, 1) + tuple_get(t, 2))
    let a: i64 = __malloc(64)
    let b: i64 = __malloc(64)
    __mem_store(a + 0, 9)
    __mem_store(a + 8, 3)
    __mem_store(a + 16, 7)
    __mem_store(a + 24, 1)
    arr_copy(b, a, 4)
    println(__mem_load(b + 16))
    insertion_sort(a, 4)
    println(__mem_load(a + 0) * 1000 + __mem_load(a + 8) * 100 + __mem_load(a + 16) * 10 + __mem_load(a + 24))
    selection_sort(b, 4)
    println(__mem_load(b + 0) * 1000 + __mem_load(b + 8) * 100 + __mem_load(b + 16) * 10 + __mem_load(b + 24))
    __mem_store(a + 0, 9)
    __mem_store(a + 8, 3)
    __mem_store(a + 16, 7)
    __mem_store(a + 24, 1)
    quicksort(a, 4)
    println(__mem_load(a + 0) * 1000 + __mem_load(a + 8) * 100 + __mem_load(a + 16) * 10 + __mem_load(a + 24))
    vec_clear(v)
    println(vec_len(v))
    let t2: i64 = tuple2(40, 2)
    println(tuple_get(t2, 0) + tuple_get(t2, 1))
    let ls: i64 = lstr_new("hello")
    println(lstr_len(ls))
    println(lstr_get(ls, 1))
    let lp: i64 = lstr_from_parts("abcdef", 3)
    println(lstr_len(lp))
    println(crc32("123456789", 9))
    let sm: i64 = strhashmap_new(16)
    strhashmap_insert(sm, "one", 1)
    strhashmap_insert(sm, "two", 2)
    strhashmap_insert(sm, "one", 11)
    println(strhashmap_size(sm))
    println(strhashmap_get(sm, "one") + strhashmap_get(sm, "two"))
    let parts: i64 = __malloc(64)
    let np: i64 = str_split(parts, "ab,cde,f", 44)
    println(np)
    println(strlen(__mem_load(parts + 8)))
    mut r = 0
}' \
    "3 33 11 3 7 6 1 20 57 1000 57 19 3 41 42 1 2 71 230 0 1 24 7 1379 1379 1379 0 42 5 101 3 3421780262 2 13 3 3"

# A function whose body ends in an expression returns that expression.
# The expression used to run twice (bump() counted 2, println printed twice).
compile_and_run "implicit_return_runs_once" \
    'let g_count: i64 = 0
fn bump() (r: i64) { mut g_count = g_count + 1 mut r = g_count }
fn last_call() (r: i64) { bump() }
fn double(x: i64) (r: i64) { x + x }
fn main() (r: i32) { println(last_call()) println(g_count) println(double(21)) mut r = 0 }' \
    "1142"

compile_and_run "implicit_return_println_once" \
    'fn main() (r: i32) { let q: i64 = 7 mut r = 5 println(q) }' \
    "7"

# x86-64 only: the dividend was sign-extended with the 32-bit CDQ, so a
# negative dividend or one with bit 31 set made the 64-bit IDIV trap.
compile_and_run "signed_div_negative_and_large" \
    'fn main() (r: i64) { let a: i64 = 0 - 73 let b: i64 = 10 println(a / b) println(a % b) let c: i64 = 3000000000 let d: i64 = 7 println(c / d) println(c % d) mut r = 0 }' \
    "-7-34285714284"

# Precedence as in SYNTAX.md and the C bootstrap, tightest first: shifts,
# then & ^ | on a level each, then < <= > >=, then == !=.  The bitwise
# operators bind tighter than the comparisons (as in Rust, unlike C), so
# a & 6 == 2 is (a & 6) == 2.  The parser first had & | ^ << >> on one
# level, then the C order with & ^ | below the comparisons.
compile_and_run "precedence_bit_shift_compare" \
    'fn main() (r: i32) { let a: i64 = 50 let b: i64 = 3 println(a & 6 == 2) println(a | 1 == 51) println(a ^ 1 < 60) println(b | 1 << 4) println(a >> 1 < 30) println(a ^ 1 & 3) println(1 | 2 ^ 3 & 4) println(a & 12 << 1) println(a + b << 1) println(b << 2 + 1) println(a - b + 2 & 12) println(a & 6 == 2 && b | 4 == 7) println(a == 50 & 1) println(a < b | 64) println(false == 1 < 3) mut r = 0 }' \
    "truetruetrue19true51316106240truefalsetruefalse"

# Unary !, as in Rust: the logical not of a bool and the bitwise not of an
# integer.  There is no ~.  A bool is true or false, a comparison, an && or
# an ||, the ! of a bool, a name or a function result declared bool, or a
# let without a type that holds one of these.  Everything else is an
# integer.  (The self-hosted compiler once generated no code for ! at all.)
compile_and_run "unary_not_bool" \
    'fn small(a: i64) (r: bool) { mut r = a < 10 } fn inv(b: bool) (r: bool) { mut r = !b } fn main() (r: i32) { let five: i64 = 5 let t: bool = true let c: bool = five < 3 let u = five > 3 println(!t) println(!false) println(!c) println(!u) println(!(five < 3)) println(!!(five == 5)) println(!small(five)) println(!late(3)) println(inv(c)) if !c { println(7) } if !t || !small(50) { println(8) } while !u { mut u = true } mut r = 0 } fn late(a: i64) (r: bool) { mut r = a > 2 }' \
    "falsetruetruefalsetruetruefalsefalsetrue78"

compile_and_run "unary_not_integer" \
    'fn sq(v: i64) (r: i64) { mut r = v * v } fn main() (r: i32) { let z: i64 = 0 let five: i64 = 5 let w = five - 5 println(!z + 10) println(!five + 10) println(five & !(1 << 2)) println(!sq(2) + 10) println(-!five) println(!!five) println(!w + 3) if !five == 0 - 6 { println(7) } mut r = 0 }' \
    "94156527"

# The ! of an integer is an integer.  As a condition it would be 0 only for
# -1, so it is an error, as in Rust, in place of a guess.
compile_fails "error_not_of_integer_as_condition" \
    'fn main() (r: i64) { let x: i64 = 3 if !x { mut x = 0 } mut r = 0 }' \
    "cannot be a condition"

compile_fails "error_not_of_integer_in_logical_and" \
    'fn f(a: i64) (r: i64) { mut r = a } fn main() (r: i64) { let t: bool = true if t && !f(2) { mut r = 1 } mut r = 0 }' \
    "cannot be a condition"

compile_fails "error_tilde_operator" \
    'fn main() (r: i64) { let x: i64 = 3 println(~x) mut r = 0 }' \
    "there is no ~ operator"

# __alloca: on aarch64 it did not move SP, so two buffers in one function
# were the same bytes; on x86-64 it moved SP and the function then
# returned through a wrong stack pointer.
compile_and_run "alloca_two_buffers" \
    'fn add3(a: i64, b: i64, c: i64) (r: i64) { mut r = a + b + c } fn two(n: i64) (r: i64) { let a: i64 = 0 let b: i64 = 0 mut a = __alloca(64) mut b = __alloca(24) __mem_store(a, n) __mem_store(b, n + 1) __byte_store(a, 63, 7) __byte_store(b, 23, 9) let s: i64 = 0 mut s = add3(__mem_load(a), __mem_load(b), __byte_load(a, 63) + __byte_load(b, 23)) if a == b { mut s = 0 - 1 } mut r = s } fn main() (r: i32) { println(two(100)) println(two(200)) mut r = 0 }' \
    "217417"

# break and continue.  A loop kept the position of one break only, so with
# two the first stayed a branch to itself and the program hung.
compile_and_run "loop_two_breaks" \
    'fn main() (r: i32) { let i: i64 = 0 while i < 100 { if i == 3 { break } if i == 50 { break } mut i = i + 1 } println(i) let j: i64 = 0 while j < 100 { if j == 70 { break } if j == 5 { break } mut j = j + 1 } println(j) mut r = 0 }' \
    "35"

# The start of the loop around was saved in one global, so with three
# loops inside each other a continue in the outermost went to a wrong one.
compile_and_run "loop_nested_continue" \
    'fn main() (r: i32) { let n: i64 = 0 let i: i64 = 0 while i < 3 { mut i = i + 1 let j: i64 = 0 while j < 2 { let k: i64 = 0 while k < 2 { mut k = k + 1 } mut j = j + 1 } mut n = n + 1 if n < 100 { continue } mut n = n + 1000 } println(n) mut r = 0 }' \
    "3"

# continue in a for loop went to the condition and skipped the increment,
# so the loop never ended (examples/lang/basics/continue_test.al).
compile_and_run "for_continue_increments" \
    'fn main() (r: i32) { let s: i64 = 0 for i in 0..6 { if i == 2 { continue } mut s = s + i } println(s) mut r = 0 }' \
    "13"

compile_and_run "loop_break_continue_mixed" \
    'fn main() (r: i32) { let s: i64 = 0 for i in 0..10 { if i == 7 { break } for j in 0..10 { if j == 1 { continue } if j == i { break } if j == 4 { break } mut s = s + 1 } if i == 3 { continue } mut s = s + 100 } println(s) let w: i64 = 0 let t: i64 = 0 while w < 20 { mut w = w + 1 if w == 2 { continue } if w == 4 { continue } for k in 0..5 { if k == 1 { continue } if k == 3 { continue } mut t = t + 1 } if w == 9 { break } if w == 15 { break } } println(t) println(w) mut r = 0 }' \
    "615219"

# loop BLOCK runs until a break.  The self-hosting compiler did not know
# the keyword and read "loop" as a name
# (examples/lang/basics/while_break.al); the C bootstrap and SYNTAX.md
# have it.
compile_and_run "loop_until_break" \
    'fn main() (r: i32) { let i: i64 = 0 loop { if i == 5 { break } mut i = i + 1 } println(i) let n: i64 = 0 let s: i64 = 0 loop { mut n = n + 1 if n == 3 { continue } if n > 6 { break } let k: i64 = 0 loop { mut k = k + 1 if k == n { break } } mut s = s + k } println(s) mut r = 0 }' \
    "518"

# Outside a loop, break compiled into a branch to itself and continue into
# a branch to wherever the last loop had been.
compile_fails "error_break_outside_loop" \
    'fn main() (r: i64) { let i: i64 = 0 break mut r = 0 }' \
    "break outside of a loop"

compile_fails "error_continue_outside_loop" \
    'fn main() (r: i64) { let i: i64 = 0 while i < 3 { mut i = i + 1 } continue mut r = 0 }' \
    "continue outside of a loop"

# Errors used to be silent: no message, an output file, exit status 0.
compile_fails "error_undefined_variable" \
    'fn main() (r: i64) { let a: i64 = 3 println(a + no_such_var) mut r = 0 }' \
    "undefined variable or function: no_such_var"

# A closure parameter may have a type.  The parser used to wait for the
# closing bar forever when it met one
# (examples/lang/types/test_closure2.al), and then for some time a type
# was an error.
compile_and_run "closure_typed_parameter" \
    'fn main() (r: i64) { let f = |x: i64| x + 1 let g = |a: i64, b| a * b println(f(41)) println(g(6, 7)) mut r = 0 }' \
    "4242"

# What is not a parameter name ends the list with an error.
compile_fails "error_closure_parameter_list" \
    'fn main() (r: i64) { let f = |x, 3| x + 1 mut r = 0 }' \
    "closure: expected a parameter name"

# A closure sees its parameters, the globals and the variables of the
# function that makes it.  Of those variables it gets a copy when it is
# made: it keeps and changes its copy, and the function does not see that.
# (They used to be an error, "a closure cannot use a variable of the
# function around it"; examples/lang/types/test_closure2.al needs such a
# closure.)
compile_and_run "closure_copies_outer_variable" \
    'fn main() (r: i64) {
    let n: i64 = 10
    let f = |x| x + n
    mut n = 100
    println(f(5))
    println(__call_fn(f, 6))
    println(n)
    let g = |x: i64| (r: i64) {
        mut n = n + x
        mut r = n
    }
    println(g(1))
    println(g(1))
    println(n)
    mut r = 0
}' \
    "1516100101102100"

# Every closure value has its own copies: two counters from one function
# count on their own.  The parameter of make is the variable taken over.
compile_and_run "closure_counters_are_independent" \
    'fn make(start: i64) (r: fn(i64) (i64)) {
    mut r = |step| (r: i64) {
        mut start = start + step
        mut r = start
    }
}
fn main() (r: i64) {
    let a = make(0)
    let b: fn(i64) (i64) = make(100)
    println(a(1))
    println(a(1))
    println(b(5))
    println(a(1))
    println(b(5))
    mut r = 0
}' \
    "121053110"

# A closure with copies, a closure without and a function are all function
# values: each can be handed to a function and called there, by name with
# arguments or with __call_fn.
compile_and_run "closure_values_are_called_alike" \
    'fn apply(f: fn(i64) (i64), x: i64) (r: i64) { mut r = f(x) }
fn apply2(f: i64, x: i64) (r: i64) { mut r = __call_fn(f, x) }
fn twice(x: i64) (r: i64) { mut r = x * 2 }
fn main() (r: i64) {
    let k: i64 = 7
    let add = |x| x + k
    let plain = |x| x * 3
    println(apply(add, 1))
    println(apply2(add, 2))
    println(apply(twice, 4))
    println(apply2(twice, 5))
    println(apply(plain, 4))
    println(apply2(plain, 5))
    println(__call_fn(add, __call_fn(plain, add(1))))
    mut r = 0
}' \
    "89810121531"

# Closures in closures: the inner one takes over variables of the outer
# one and, through it, of the function; a closure can return a closure; a
# closure can call another one it took over; one made in a loop has the
# values of that turn.
compile_and_run "closure_nested_and_returned" \
    'fn adder(a: i64) (r: fn(i64) (fn(i64) (i64))) { mut r = |b| |c| a + b + c }
fn main() (r: i64) {
    let a: i64 = 1
    let b: i64 = 20
    let outer = |x| (r: i64) {
        let inner = |y| y + a + b + x
        mut r = inner(300)
    }
    println(outer(4000))
    let f = adder(1)
    let g = f(20)
    println(g(300))
    let add = |x| x + a
    let two = |x| add(add(x))
    println(two(5))
    let i: i64 = 0
    let sum: i64 = 0
    while i < 3 {
        let h = |x| x * i
        mut sum = sum + h(10)
        mut i = i + 1
    }
    println(sum)
    mut r = 0
}' \
    "4321321730"

# The other forms: a block without a result declaration (its value is the
# variable r), no parameters, a float taken over, a closure in a global
# that another function calls, a loop inside a closure.
compile_and_run "closure_blocks_floats_and_globals" \
    'let g_f: i64 = 0
let g_step: i64 = 3
fn use_global(x: i64) (r: i64) { mut r = g_f(x) }
fn main() (r: i64) {
    let scale: f64 = 2.5
    let f = |x: f64| x * scale
    println(__f2i(f(4.0)))
    let k: i64 = 5
    mut g_f = |x| x + k + g_step
    println(g_f(1))
    println(use_global(2))
    mut g_f = |x| x * g_step
    println(use_global(2))
    let c: i64 = 0
    let next = || (r: i64) {
        mut c = c + 1
        mut r = c
    }
    println(next())
    println(next())
    let seven = || 7
    println(seven())
    let total = |n: i64| (r: i64) {
        let s: i64 = k
        for i in 0..n {
            mut s = s + i
        }
        mut r = s
    }
    println(total(4))
    println(c)
    mut r = 0
}' \
    "109106127110"

# A call of a variable that got a closure with a float result as its
# value is a float: it can stand next to a float in + - * / and go into a
# float variable as it is.  Through a parameter the compiler does not know
# what the function value gives and takes the result for a whole number;
# __fadd(f(x), 0.0) says that it is a float.
compile_and_run "closure_float_results" \
    'fn apply(f: fn(f64) (f64), x: f64) (r: f64) { mut r = f(x) }
fn main() (r: i64) {
    let scale: f64 = 2.5
    let half = |x: f64| (r: f64) { mut r = x / 2 }
    println(__f2i(half(9.0) * 10.0))
    let y: f64 = half(3.0)
    println(__f2i(y * 100.0))
    let mul = |x: f64| x * scale
    let z = mul(4.0) + 0.5
    println(__f2i(z * 10.0))
    let both = |x: f64| half(mul(x))
    println(__f2i(both(8.0)))
    println(__f2i(__call_fn(mul, 2.0) * 10.0))
    let n: i64 = 3
    let whole = |x| x + n
    let w: f64 = whole(4)
    println(__f2i(w * 1.5))
    println(__f2i(apply(mul, 6.0)))
    mut r = 0
}' \
    "4515010510501015"

# Writing a closure took the float marks off the first variables of the
# function around it, as many as the closure has parameters: here `a + 1`
# became a whole-number addition of the bits of 1.5.
compile_and_run "closure_keeps_float_marks" \
    'fn g(a: f64) (r: f64) { let f = |x| x mut r = a + 1 }
fn main() (r: i64) { println(__f2i(g(1.5) * 10.0)) mut r = 0 }' \
    "25"

# The forms of SYNTAX.md, "Closures".  A block without a result gives none.
compile_and_run "closure_forms" \
    'fn main() (r: i64) {
    let double = |x| x * 2
    let add = |a: i64, b: i64| a + b
    let answer = || 42
    let clamp = |x: i64| (r: i64) {
        mut r = x
        if x > 100 { mut r = 100 }
    }
    println(double(21))
    println(__call_fn(add, 15, 27))
    println(answer())
    println(clamp(7))
    println(clamp(700))
    let none = |x| { println(x) }
    none(0)
    mut r = 0
}' \
    "42424271000"

# examples/lang/types/test_closure2.al is the program these closures were
# built for: a counter that a function returns.  It ends with status 82.
compile_and_run "example_test_closure2_runs" "$(cat "$ROOT/examples/lang/types/test_closure2.al")" ""
TOTAL=$((TOTAL + 1))
CL2_RC=0
"$TMPDIR/example_test_closure2_runs" > /dev/null 2>&1 || CL2_RC=$?
if [ "$CL2_RC" = "82" ]; then
    echo "PASS: example_test_closure2_exits_82"
    PASS=$((PASS + 1))
else
    echo "FAIL: example_test_closure2_exits_82 - exit status $CL2_RC, wanted 82"
    FAIL=$((FAIL + 1))
fi

# What a closure cannot take over is an error with the name: the variable
# the closure is being stored in (it has no value yet when the copy would
# be made), and a struct variable.
compile_fails "error_closure_uses_its_own_variable" \
    'fn main() (r: i64) { let f = |n| f(n - 1) println(f(3)) mut r = 0 }' \
    "a closure cannot use the variable it is stored in (the variable has no value yet when the closure is made): f"

# Every word of a struct variable is taken over.
compile_and_run "closure_uses_struct_variable" \
    'struct Point { x: i64, y: i64 }
fn main() (r: i64) { let p: Point = Point { x: 1, y: 2 } let f = |n| n + p.y mut p.y = 50 println(f(3)) mut r = 0 }' \
    "5"

compile_fails "error_closure_result_without_block" \
    'fn main() (r: i64) { let g = |x: i64| (r: i64) x + 1 mut r = 0 }' \
    "closure: expected '{' after the result declaration"

compile_and_run "closure_uses_global_and_parameters" \
    'let g_step: i64 = 7
fn main() (r: i64) { let n: i64 = 10 let f = |x, n| x + n + g_step println(__call_fn(f, 5, 30)) println(n) mut r = 0 }' \
    "4210"

# The initial value of a global is a constant expression.  It used to be
# kept only when it was one number token: `-5` started as 0, `2 + 3` as 2.
compile_and_run "global_initial_values" \
    'let g_neg: i64 = -5
let g_sum: i64 = 2 + 3
let g_hex: i64 = 0x10 % 7 + 100 / 3
let g_bits: i64 = (6 << 2) | 1
let g_shr: i64 = -(3 * 4) >> 1
let g_not: i64 = !5
let g_yes: bool = !(3 > 4)
let g_cmp: i64 = (7 > 3) + (2 == 2) * 4 + (1 != 1) + (3 <= 3) + (3 >= 4) + (5 ^ 1)
let g_div: i64 = -7 / 2 + -7 % 3
let g_min: i64 = -9223372036854775807 - 1
fn main() (r: i64) { println(g_neg) println(g_sum) println(g_hex) println(g_bits) println(g_shr) println(g_not) println(g_yes) println(g_cmp) println(g_div) println(g_min) mut r = 0 }' \
    "-553525-6-6true10-4-9223372036854775808"

compile_and_run "global_initial_value_from_earlier_globals" \
    'let g_page: i64 = 4096
let g_pages: i64 = 3
let g_size: i64 = g_page * g_pages + 8
let g_mask: i64 = !(g_page - 1)
fn main() (r: i64) { println(g_size) println(g_mask) mut g_page = 1 println(g_size) mut r = 0 }' \
    "12296-409612296"

compile_fails "error_global_initial_value_not_constant" \
    'fn seven() (r: i64) { mut r = 7 }
let g_x: i64 = seven()
fn main() (r: i64) { println(g_x) mut r = 0 }' \
    "the initial value of a global must be a constant: g_x"

compile_fails "error_global_initial_value_is_a_string" \
    'let g_s: i64 = "abc"
fn main() (r: i64) { println(g_s) mut r = 0 }' \
    "line 1: expected i64, and this is string: g_s"

compile_fails "error_global_initial_value_uses_itself" \
    'let g_x: i64 = g_x + 1
fn main() (r: i64) { println(g_x) mut r = 0 }' \
    "the initial value of a global must be a constant: g_x"

compile_fails "error_global_initial_value_uses_a_later_global" \
    'let g_a: i64 = g_b + 1
let g_b: i64 = 2
fn main() (r: i64) { println(g_a) mut r = 0 }' \
    "the initial value of a global must be a constant: g_a"

compile_fails "error_global_initial_value_divides_by_zero" \
    'let g_x: i64 = 5 / (3 - 3)
fn main() (r: i64) { println(g_x) mut r = 0 }' \
    "the initial value of a global divides by zero: g_x"

compile_fails "error_whole_global_with_a_float" \
    'let g_n: i64 = 2.5
fn main() (r: i64) { mut r = 0 }' \
    "the initial value of a whole-number global cannot be a float: g_n"

# A name that starts like a builtin but is not one this compiler has used
# to compile into nothing, and the program crashed when it ran.
compile_fails "error_unknown_builtin" \
    'fn main() (r: i64) { let a = __arena_alloc(16) __byte_store(a, 0, 7) mut r = 0 }' \
    "unknown builtin function: __arena_alloc"

compile_fails "error_missing_import" \
    'import "no_such_file.al"
fn main() { println(1) }' \
    "line 1: import: there is no such file next to this file, in the folder the compiler runs in, or in \$ALANG_HOME: no_such_file.al"

# The unreachable-code warning could never fire: check_stmt_types reset
# its result to 0 after seeing a return.
compile_warns "warn_unreachable_after_return" \
    'fn f(a: i64) (r: i64) { return a + 1 mut r = 99 }
fn main() (r: i64) { println(f(4)) mut r = 0 }' \
    "unreachable code after return" yes

compile_warns "warn_none_when_return_is_last" \
    'fn f(a: i64) (r: i64) { if a > 3 { return 7 } return a + 1 }
fn main() (r: i64) { println(f(1)) mut r = 0 }' \
    "unreachable code after return" no

echo "--- Allocators, prefetch and floats in memory (builtins from 37 on) ---"
# The region and slab allocators, __prefetch and the float loads and
# stores of 4 and 2 bytes were builtins of the C bootstrap only
# (examples/lang/memory/test_memory.al, test_prefetch.al and
# gemma_inference.al did not compile).  The allocators are written in
# alang (dfvm_rt.al).

# A region hands out pieces that are multiples of 8, one after the other,
# and 0 when it is full; after a reset it starts again.
compile_and_run "region_allocator" \
    'fn main() (r: i32) { let reg = __region_create(64) let a = __region_alloc(reg, 1) let b = __region_alloc(reg, 9) let c = __region_alloc(reg, 40) println(a - reg) println(b - a) println(c - b) println(__region_alloc(reg, 1)) println(__region_alloc(reg, 0 - 8)) println(__region_reset(reg)) let e = __region_alloc(reg, 64) println(e - a) __mem_store(e + 56, 77) println(__mem_load(e + 56)) println(__region_alloc(reg, 1)) println(__region_destroy(reg)) println(__region_alloc(0, 8)) mut r = 0 }' \
    "24816000077000"

# A slab hands out its objects in order (20 bytes with alignment 16 are 32
# bytes each), 0 when all are taken, and a freed object first.
compile_and_run "slab_allocator" \
    'fn main() (r: i32) { let pool = __slab_create(20, 3, 16) let o1 = __slab_alloc(pool) let o2 = __slab_alloc(pool) let o3 = __slab_alloc(pool) println(o1 - pool) println(o2 - o1) println(o3 - o2) println(__slab_alloc(pool)) println(__slab_free(pool, o2)) println(__slab_free(pool, o1)) println(__slab_alloc(pool) - o1) println(__slab_alloc(pool) - o2) println(__slab_alloc(pool)) println(__slab_destroy(pool)) let small = __slab_create(1, 2, 1) let s1 = __slab_alloc(small) let s2 = __slab_alloc(small) println(s2 - s1) mut r = 0 }' \
    "32323200000008"

# A program that uses an allocator and strings gets both parts of the
# runtime written in alang.
compile_and_run "region_with_strings" \
    'fn main() (r: i32) { let reg = __region_create(4096) let p = __region_alloc(reg, 16) __byte_store(p, 0, 104) __byte_store(p, 1, 105) __byte_store(p, 2, 0) __print_str_ln(__str_cat(p, __str_fmt_int(__str_len(p)))) mut r = 0 }' \
    "hi2"

# __release gives memory from __malloc back (8192 bytes: to the heap): 0,
# and a negative number for an address that the kernel refuses.
# __prefetch changes nothing and gives 0.
compile_and_run "release_and_prefetch" \
    'fn main() (r: i32) { let m = __malloc(8192) __mem_store(m + 8184, 7) println(__prefetch(m + 8184)) println(__mem_load(m + 8184)) println(__release(m, 8192)) if __release(1, 4096) < 0 { println(1) } else { println(0) } mut r = 0 }' \
    "0701"

# Floats of 4 bytes: 0x40200000 is 2.5; 1.5 is stored as 0x3FC00000 and
# -0.375 as 0xBEC00000 without touching the 4 bytes behind; 0.1 is rounded
# to 0x3DCCCCCD.
compile_and_run "float_memory_f32" \
    'fn main() (r: i32) { let p = __malloc(64) __mem_store(p, 1075838976) let x: f64 = __mem_load_f32(p) println(__f2i(x * 4.0)) __mem_store_f32(p + 8, 1.5) println(__mem_load(p + 8)) __mem_store(p + 16, 0 - 1) let m: f64 = 0.0 - 0.375 println(__mem_store_f32(p + 16, m)) println(__mem_load(p + 16) & 4294967295) println(__mem_load(p + 16) >> 32) __mem_store_f32(p + 32, 0.1) println(__mem_load(p + 32)) mut r = 0 }' \
    "10106954752003200253952-11036831949"

# A bf16 is the upper half of a 4-byte float: 0x4020 is 2.5 and 0xC100 is
# -8.0.  The loads are floats for the operators around them.
compile_and_run "float_memory_bf16" \
    'fn main() (r: i32) { let p = __malloc(16) __mem_store(p, 16416 | (49408 << 16)) let h: f64 = __mem_load_bf16(p) println(__f2i(h * 2.0)) println(__f2i(__mem_load_bf16(p + 2))) __mem_store(p + 8, 1075838976) println(__f2i(__mem_load_f32(p + 8) + __mem_load_bf16(p))) mut r = 0 }' \
    "5-85"

# The argument counts are checked by the compiler
# (examples/lang/modules/demo_stdlib.al called __region_alloc with a size
# alone).
compile_fails "error_region_alloc_one_argument" \
    'fn main() (r: i64) { let p = __region_alloc(24) mut r = 0 }' \
    "wrong number of arguments: __region_alloc"

compile_fails "error_mem_store_f32_one_argument" \
    'fn main() (r: i64) { let p = __malloc(8) __mem_store_f32(p) mut r = 0 }' \
    "wrong number of arguments: __mem_store_f32"

# A name that only starts like a builtin is still unknown.
compile_fails "error_unknown_region_builtin" \
    'fn main() (r: i64) { let p = __region_allocate(0, 24) mut r = 0 }' \
    "unknown builtin function: __region_allocate"

echo ""
echo "--- System calls by name (builtins from 50 on) ---"
# A program names the system calls it makes (__os_read, __os_write, ...);
# the DFVM assembler writes each one the way its target makes it.  The
# compiler knows no system call number, so the DFVM assembly of a program
# is the same for every system.
compile_and_check "os_write_is_a_named_call" \
    'fn main() (r: i64) { mut r = __os_write(1, "x", 1) }' \
    "call_builtin os_write 3"
compile_and_check "os_open_is_a_named_call" \
    'fn main() (r: i64) { mut r = __os_open("x", 0) }' \
    "call_builtin os_open 2"
compile_and_check "os_alloc_is_a_named_call" \
    'fn main() (r: i64) { mut r = __os_alloc(64) }' \
    "call_builtin os_alloc 1"
compile_and_check "os_release_is_a_named_call" \
    'fn main() (r: i64) { mut r = __os_release(4096, 64) }' \
    "call_builtin os_release 2"
compile_and_check "malloc_is_alloc" \
    'fn main() (r: i64) { mut r = __malloc(64) }' \
    "call_builtin alloc 1"
compile_and_check "socket_close_is_os_close" \
    'fn main() (r: i64) { mut r = __socket_close(3) }' \
    "call_builtin os_close 1"
compile_and_check "poll_is_a_named_call" \
    'fn main() (r: i64) { let p = __malloc(16) mut r = __poll(p, 1, 0) }' \
    "call_builtin os_poll 3"
compile_and_check "socket_send_is_a_named_call" \
    'fn main() (r: i64) { let p = __malloc(16) mut r = __socket_send(3, p, 8, 0) }' \
    "call_builtin socket_send 4"

# Files: a new file is written, read from its fifth byte on, opened again
# to be written at its end, and removed.  A call that fails has a negative
# result on every system (-9 is EBADF).  Memory that mprotect has made
# read-only can still be read.
compile_and_run "os_file_calls" \
    "fn main() (r: i64) {
    let path: string = 0
    let fd: i64 = 0
    let buf: i64 = 0
    let buf2: i64 = 0
    mut path = \"$TMPDIR/os_file_calls.bin\"
    mut fd = __os_create(path, 420)
    if fd >= 3 { println(1) } else { println(0) }
    mut buf = __malloc(4096)
    mut buf2 = __malloc(4096)
    __mem_store(buf, 81985529216486895)
    println(__os_write(fd, buf, 8))
    println(__os_close(fd))
    mut fd = __os_open(path, 0)
    if fd >= 3 { println(1) } else { println(0) }
    println(__os_seek(fd, 4, 0))
    println(__os_read(fd, buf2, 8))
    println(__mem_load(buf2))
    println(__os_close(fd))
    mut fd = __os_open(path, 1)
    println(__os_seek(fd, 0, 2))
    println(__os_write(fd, buf, 3))
    println(__os_seek(fd, 0, 1))
    println(__os_close(fd))
    println(__os_unlink(path))
    if __os_open(path, 0) < 0 { println(1) } else { println(0) }
    if __os_unlink(path) < 0 { println(1) } else { println(0) }
    println(__os_close(99))
    println(__os_mprotect(buf, 4096, 1))
    println(__mem_load(buf))
    println(__os_write(1, \"written\", 7))
    mut r = 0
}" \
    "1 8 0 1 4 4 19088743 0 8 3 11 0 0 1 1 -9 0 81985529216486895 written7"

# __os_exit ends the program at once with the given status.
TOTAL=$((TOTAL + 1))
printf '%s\n' 'fn main() (r: i64) { println(1) mut r = __os_exit(7) println(2) }' > "$TMPDIR/os_exit_status.al"
os_exit_out=""
os_exit_rc=0
if build_exe "$TMPDIR/os_exit_status.al" "$TMPDIR/os_exit_status" "$TMPDIR/os_exit_status.log"; then
    os_exit_out=$("$TMPDIR/os_exit_status" < /dev/null 2>/dev/null) || os_exit_rc=$?
fi
if [ "$os_exit_out" = "1" ] && [ $os_exit_rc -eq 7 ]; then
    echo "PASS: os_exit_status"
    PASS=$((PASS + 1))
else
    echo "FAIL: os_exit_status - printed '$os_exit_out' and returned $os_exit_rc, expected '1' and 7"
    FAIL=$((FAIL + 1))
fi

# A program can ask which system and which processor it was built for:
# __target_os() is 0 on macOS, 1 on Linux and 2 on FreeBSD, __target_cpu()
# is 0 on aarch64 and 1 on x86-64.  __socket_inet() is the start of an
# IPv4 socket address, which is the family (2) in two bytes on Linux and
# the length (16) and the family in one byte each elsewhere.
case "$(uname -s)" in
    Darwin)  WANT_OS=0; WANT_INET=528 ;;
    FreeBSD) WANT_OS=2; WANT_INET=528 ;;
    *)       WANT_OS=1; WANT_INET=2 ;;
esac
case "$(uname -m)" in
    x86_64|amd64) WANT_CPU=1 ;;
    *)            WANT_CPU=0 ;;
esac
compile_and_run "target_os_and_cpu" \
    'fn main() (r: i64) { println(__target_os()) println(__target_cpu()) println(__socket_inet()) mut r = 0 }' \
    "$WANT_OS $WANT_CPU $WANT_INET"

# A TCP connection inside one program, on 127.0.0.1: a socket that
# listens, one that connects to it, and the accepted one.  The address is
# built with __socket_inet().  Up to 20 ports are tried, in case one is in
# use.  __poll: nothing to read at first (at once and after 20 ms), one
# descriptor once 8 bytes were sent (with a time limit and without one).
# After __fcntl_set_nonblock a read with nothing to read fails instead of
# waiting.
compile_and_run "socket_tcp_on_this_machine" \
    "fn addr_of(port: i64) (r: i64) {
    let a: i64 = 0
    mut a = __malloc(16)
    __mem_store(a + 8, 0)
    __mem_store(a, __socket_inet() | (((port >> 8) & 255) << 16) | ((port & 255) << 24) | (16777343 << 32))
    mut r = a
}
fn main() (r: i64) {
    let port: i64 = 0
    let tries: i64 = 0
    let bound: i64 = 0
    let s: i64 = 0
    let c: i64 = 0
    let a: i64 = 0
    let buf: i64 = 0
    let buf2: i64 = 0
    let pf: i64 = 0
    mut port = $((20000 + $$ % 20000))
    mut s = __socket_create(2, 1, 0)
    if s >= 3 { println(1) } else { println(0) }
    mut bound = 0 - 1
    mut tries = 0
    while tries < 20 {
        mut bound = __socket_bind(s, addr_of(port), 16)
        if bound == 0 {
            mut tries = 20
        } else {
            mut port = port + 1
            mut tries = tries + 1
        }
    }
    println(bound)
    println(__socket_listen(s, 5))
    mut c = __socket_create(2, 1, 0)
    println(__socket_connect(c, addr_of(port), 16))
    mut a = __socket_accept(s)
    if a >= 3 { println(1) } else { println(0) }
    mut buf = __malloc(16)
    mut buf2 = __malloc(16)
    mut pf = __malloc(16)
    __mem_store(pf, a + (1 << 32))
    println(__poll(pf, 1, 0))
    println(__poll(pf, 1, 20))
    __mem_store(buf, 12345)
    println(__socket_send(c, buf, 8, 0))
    println(__poll(pf, 1, 1500))
    println(__poll(pf, 1, 0 - 1))
    println(__socket_recv(a, buf2, 8, 0))
    println(__mem_load(buf2))
    println(__fcntl_set_nonblock(a))
    if __socket_recv(a, buf2, 8, 0) < 0 { println(1) } else { println(0) }
    println(__socket_close(a))
    println(__socket_close(c))
    println(__socket_close(s))
    println(__socket_listen(99, 1))
    mut r = 0
}" \
    "1 0 0 0 1 0 0 8 1 1 8 12345 0 1 0 0 0 -9"

compile_fails "error_os_call_argument_count" \
    'fn main() (r: i64) { mut r = __os_write(1, 2) }' \
    "wrong number of arguments: __os_write"
compile_fails "error_target_os_takes_no_argument" \
    'fn main() (r: i64) { mut r = __target_os(1) }' \
    "wrong number of arguments: __target_os"
# A name that only starts like a system call is unknown.  (__fclose used
# to be compiled as __fcntl_set_nonblock: only two letters were compared.)
compile_fails "error_unknown_os_builtin" \
    'fn main() (r: i64) { mut r = __os_chmod(1, 2) }' \
    "unknown builtin function: __os_chmod"
compile_fails "error_fclose_is_not_fcntl" \
    'fn main() (r: i64) { mut r = __fclose(3) }' \
    "unknown builtin function: __fclose"

# The compiler has no option for the system or the processor: they are
# options of the assembler.
for opt in --target=linux --target=macos --target=freebsd --x86-64 --aarch64; do
    TOTAL=$((TOTAL + 1))
    printf '%s\n' "$HEADER $FOOTER" > "$TMPDIR/target_option.al"
    rm -f "$TMPDIR/target_option.dfasm"
    if $COMPILER "$TMPDIR/target_option.al" "$TMPDIR/target_option.dfasm" $opt > "$TMPDIR/target_option.log" 2>&1; then
        echo "FAIL: compiler_refuses_$opt - the compiler returned 0"
        FAIL=$((FAIL + 1))
    elif ! grep -a -q "give this option to dfvm-as: $opt" "$TMPDIR/target_option.log"; then
        echo "FAIL: compiler_refuses_$opt - the message does not name dfvm-as"
        FAIL=$((FAIL + 1))
    elif [ -e "$TMPDIR/target_option.dfasm" ]; then
        echo "FAIL: compiler_refuses_$opt - an output file was written despite the error"
        FAIL=$((FAIL + 1))
    else
        echo "PASS: compiler_refuses_$opt"
        PASS=$((PASS + 1))
    fi
done

echo ""
echo "--- Vector kernels (builtins from 100 on) ---"
# A kernel works on floats of 4 bytes in memory: an address and a count
# of elements.  dfvm-as writes each kernel once at the end of the code,
# with NEON instructions for aarch64 and with SSE2 and AVX2 instructions
# for x86-64.  run_vec_tests.sh compares every bit of every result with a
# reference; these tests check that the compiler knows the names, the
# argument counts and which results and arguments are floats.

# The square root of a float.  A whole number is converted first, and a
# local without a type that starts as a square root is a float.
compile_and_run "vec_fsqrt" \
    'fn main() (r: i32) { let x: f64 = 2.0 println(__f2i(__fsqrt(x) * 1000000.0)) println(__f2i(__fsqrt(2) * 1000000.0)) let s = __fsqrt(16.0) println(__f2i(s * 2.5)) let k: i64 = 81 println(__f2i(__fsqrt(k))) mut r = 0 }' \
    "14142131414213109"

# 1*1 + ... + 40*40 = 22140 and 1 + ... + 40 = 820.  The sums are floats
# for the operators around them; no elements give 0.
compile_and_run "vec_sums" \
    'fn main() (r: i32) { let a = __malloc(1024) let i: i64 = 0 while i < 40 { __mem_store_f32(a + i * 4, i + 1) mut i = i + 1 } let d = __vec_dot_f32(a, a, 40) println(__f2i(d)) println(__f2i(__vec_sumsq_f32(a, 40) / 2)) let s: f64 = __vec_sum_f32(a, 40) println(__f2i(s + 0.5)) println(__f2i(__vec_sum_f32(a + 4, 3) * 1.5)) println(__f2i(__vec_sum_f32(a, 0))) mut r = 0 }' \
    "2214011070820130"

# The largest element and the place of the first one that is the largest:
# 49 at 27 among all 50, 48 at 4 among the first 10.  No elements give
# minus infinity and the place -1.
compile_and_run "vec_max" \
    'fn main() (r: i32) { let a = __malloc(1024) let i: i64 = 0 while i < 50 { __mem_store_f32(a + i * 4, (i * 37) % 50) mut i = i + 1 } println(__f2i(__vec_max_f32(a, 50))) println(__vec_argmax_f32(a, 50)) let m = __vec_max_f32(a, 10) println(__f2i(m + 0.5)) println(__vec_argmax_f32(a, 10)) println(__vec_argmax_f32(a, 0)) if __vec_max_f32(a, 0) < 0.0 - 1000000.0 { println(1) } else { println(0) } mut r = 0 }' \
    "4927484-11"

# Element by element.  The number to scale by, to add a multiple of and
# to fill with is a float: a whole number is converted (3 and 9 here).
# The destination may be a source.  The result of such a kernel is 0.
compile_and_run "vec_elementwise" \
    'fn main() (r: i32) { let a = __malloc(1024) let b = __malloc(1024) let c = __malloc(1024) let i: i64 = 0 while i < 20 { __mem_store_f32(a + i * 4, i) __mem_store_f32(b + i * 4, 100 - i) mut i = i + 1 } __vec_add_f32(c, a, b, 20) println(__f2i(__vec_sum_f32(c, 20))) __vec_sub_f32(c, b, a, 20) println(__f2i(__mem_load_f32(c + 76))) __vec_mul_f32(c, a, b, 20) println(__f2i(__mem_load_f32(c + 76))) __vec_scale_f32(c, a, 3, 20) println(__f2i(__mem_load_f32(c + 76))) let h: f64 = 0.5 __vec_axpy_f32(c, h, b, 20) println(__f2i(__mem_load_f32(c + 76) * 2.0)) __vec_fill_f32(c, 9, 20) __vec_sqrt_f32(c, c, 19) println(__f2i(__vec_sum_f32(c, 20))) println(__vec_fill_f32(c, 1.5, 0)) mut r = 0 }' \
    "200062153957195660"

# bf16 weights: 0x4020 is 2.5, 0xC100 is -8.0 and 0x3F80 is 1.0, so the
# product with (2, 0.5, 7) is 8, and as floats of 4 bytes the first is
# 0x40200000.
compile_and_run "vec_bf16" \
    'fn main() (r: i32) { let w = __malloc(64) let x = __malloc(64) let d = __malloc(64) __mem_store(w, 16416 | (49408 << 16) | (16256 << 32)) __mem_store_f32(x, 2) __mem_store_f32(x + 4, 0.5) __mem_store_f32(x + 8, 7) println(__f2i(__vec_dot_bf16_f32(w, x, 3))) __vec_bf16_to_f32(d, w, 3) println(__mem_load(d) & 4294967295) println(__f2i(__mem_load_f32(d + 4))) println(__f2i(__mem_load_f32(d + 8))) mut r = 0 }' \
    "81075838976-81"

# A program with globals, strings and kernels: on x86-64 the word that
# remembers which instructions the processor has lies behind the strings
# of the program, and neither disturbs the other.
compile_and_run "vec_with_globals_and_strings" \
    'let G1: i64 = 0
let G2: i64 = 0
fn main() (r: i32) { mut G1 = 11 mut G2 = 22 let a = __malloc(4096) __vec_fill_f32(a, 2, 1000) __print_str_ln("before") println(__f2i(__vec_sum_f32(a, 1000))) __print_str_ln(__str_cat("in ", "between")) println(__f2i(__vec_dot_f32(a, a, 999))) println(G1 + G2) __print_str_ln("after") mut r = 0 }' \
    "before2000inbetween399633after"

# Kernels in a coroutine: its slots and the values on its stack move to
# its frame at every yield, and the kernels of two coroutines that take
# turns do not disturb each other.  1 + ... + n is n (n + 1) / 2.
compile_and_run "vec_in_coroutines" \
    'coro sums(a: i64, step: i64) (r: i64) { let n: i64 = step while n <= 100 { yield __f2i(__vec_sum_f32(a, n)) + __f2i(__vec_dot_f32(a, a, 1)) - 1 mut n = n + step } }
fn main() (r: i32) { let a = __malloc(1024) let i: i64 = 0 while i < 100 { __mem_store_f32(a + i * 4, i + 1) mut i = i + 1 } let c1 = __coro_create(sums, a, 40) let c2 = __coro_create(sums, a, 33) println(__coro_resume(c1)) println(__coro_resume(c2)) println(__coro_resume(c1)) println(__coro_resume(c2)) println(__coro_resume(c2)) mut r = 0 }' \
    "820561324022114950"

# A matrix of bf16 values times a vector: row r of the matrix starts at
# w + 2 * r * cols.  The rows here are (2.5, -8, 1) and (1, 1, 1), the
# vector is (2, 0.5, 7): 8 and 9.5.  exp, tanh and GELU element by
# element: exp(0) = 1, exp(2) = 7.389, tanh(0.5) = 0.462,
# tanh(-3) = -0.995, gelu(1) = 0.841, gelu(-1) = -0.159.
compile_and_run "vec_matvec_and_functions" \
    'fn main() (r: i32) { let w = __malloc(64) let x = __malloc(64) let d = __malloc(64) __mem_store(w, 16416 | (49408 << 16) | (16256 << 32) | (16256 << 48)) __mem_store(w + 8, 16256 | (16256 << 16)) __mem_store_f32(x, 2) __mem_store_f32(x + 4, 0.5) __mem_store_f32(x + 8, 7) println(__vec_matvec_bf16_f32(d, w, x, 2, 3)) println(__f2i(__mem_load_f32(d))) println(__f2i(__mem_load_f32(d + 4) * 2.0)) __mem_store_f32(x, 0) __mem_store_f32(x + 4, 2) __mem_store_f32(x + 8, 0.5) __mem_store_f32(x + 12, 0 - 3) __mem_store_f32(x + 16, 1) __mem_store_f32(x + 20, 0 - 1) __vec_exp_f32(d, x, 2) println(__f2i(__mem_load_f32(d))) println(__f2i(__mem_load_f32(d + 4) * 1000.0)) __vec_tanh_f32(d, x + 8, 2) println(__f2i(__mem_load_f32(d) * 1000.0)) println(__f2i(__mem_load_f32(d + 4) * 1000.0)) __vec_gelu_tanh_f32(d, x + 16, 2) println(__f2i(__mem_load_f32(d) * 1000.0)) println(__f2i(__mem_load_f32(d + 4) * 1000.0)) mut r = 0 }' \
    "081917389462-995841-158"

compile_fails "error_vec_matvec_four_arguments" \
    'fn main() (r: i64) { let a = __malloc(64) __vec_matvec_bf16_f32(a, a, a, 4) mut r = 0 }' \
    "wrong number of arguments: __vec_matvec_bf16_f32"

compile_fails "error_vec_dot_two_arguments" \
    'fn main() (r: i64) { let a = __malloc(64) let d = __vec_dot_f32(a, a) mut r = 0 }' \
    "wrong number of arguments: __vec_dot_f32"

compile_fails "error_fsqrt_two_arguments" \
    'fn main() (r: i64) { let d = __fsqrt(2.0, 3.0) mut r = 0 }' \
    "wrong number of arguments: __fsqrt"

compile_fails "error_vec_add_three_arguments" \
    'fn main() (r: i64) { let a = __malloc(64) __vec_add_f32(a, a, 4) mut r = 0 }' \
    "wrong number of arguments: __vec_add_f32"

# A name that only starts like a kernel is still unknown.
compile_fails "error_unknown_vec_builtin" \
    'fn main() (r: i64) { let a = __malloc(64) let d = __vec_dot_f64(a, a, 4) mut r = 0 }' \
    "unknown builtin function: __vec_dot_f64"

echo ""
echo "--- Syntax that was taken in silence (design document 12, 2026-12-16) ---"

# and and or are not operators (as in Rust): the condition ended before
# the word and the rest was dropped, so the first if took a == 2 alone.
compile_fails "error_and_is_no_operator" \
    'fn main() (r: i64) { let a = 2 if a == 2 and a < 2 { println(1) } mut r = 0 }' \
    "line 1: and is not an operator: write &&"
compile_fails "error_or_is_no_operator" \
    'fn main() (r: i64) { let a = 2
    while a == 3 or a == 4 { mut a = 0 } mut r = 0 }' \
    "line 2: or is not an operator: write ||"
# A name and or or is still a name.
compile_and_run "and_or_as_names" \
    'fn and(x: i64) (r: i64) { mut r = x + 1 }
fn main() (r: i64) { let or = 3 let x = and(or) println(x)
    and(1) mut r = 0 }' \
    "4" exact
# Words before the { of a block were dropped.
compile_fails "error_block_needs_its_brace" \
    'fn main() (r: i64) { let a = 2 if a == 2 a < 2 { println(1) } mut r = 0 }' \
    "line 1: expected { to open a block"

# -> T after the parameters is not syntax: the function had no result,
# and a call gave 0.
compile_fails "error_result_with_arrow" \
    'fn dbl(x: i64) -> i64 { x * 2 }
fn main() (r: i64) { println(dbl(21)) mut r = 0 }' \
    "line 1: a result is declared as (T) or (NAME: T) after the parameters, not with ->: dbl"
compile_fails "error_result_without_parentheses" \
    'fn dbl(x: i64) i64 { x * 2 }
fn main() (r: i64) { println(dbl(21)) mut r = 0 }' \
    "line 1: a result is declared as (T) or (NAME: T) after the parameters: dbl"

# else if took the statements after the whole if into its else branch.
compile_and_run "else_if_chain" \
    'fn pick(x: i64) (r: i64) {
    if x == 1 { mut r = 10 } else if x == 2 { mut r = 20 } else if x == 3 { mut r = 30 } else { mut r = 40 }
    if x == 9 { mut r = 90 } else if x == 8 { mut r = 80 }
    mut r = r + 1
}
fn main() (r: i64) { println(pick(1)) println(pick(2)) println(pick(3)) println(pick(4)) println(pick(8)) mut r = 0 }' \
    "11
21
31
41
81" exact

# let p: *T = e left p at 0 (the * was not read, nor what came after
# it), and a field of type *T made the compiler loop for ever.
compile_and_run "pointer_types" \
    'struct Node { val: i64, next: *Node }
let g: *u8 = 0
fn first(p: *i64) (r: i64) { mut r = __mem_load(p) }
fn main() (r: i64) {
    let a = __malloc(64)
    let p: *i64 = a
    __mem_store(p, 7)
    let q: *f64 = i64(p)
    println(first(i64(q)))
    let n: Node = Node { val: 5, next: a }
    println(n.next == a)
    mut g = a
    println(i64(g) == i64(p))
    mut r = 0
}' \
    "7
true
true" exact
compile_fails "error_struct_unexpected_token" \
    'struct S { x: i64; y: i64 }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: expected , or } after a field, not: ;"

# return alone gives the result variable (it gave 0), and a result
# without a name, (f64), is a float (its bits came back as a whole number).
compile_and_run "return_alone_and_unnamed_result" \
    'fn find(a: i64, b: i64) (r: i64) { if a > 0 { mut r = a return } if b > 0 { mut r = b return } mut r = 0 }
fn half(x: i64) (f64) { __i2f(x) * 0.5 }
fn main() (r: i64) { println(find(5, 10) + find(0 - 1, 7) + find(0 - 1, 0 - 1)) println(__f2i(half(9) * 2.0)) mut r = 0 }' \
    "12
9" exact

# yield PORT <- VALUE sends VALUE on the result PORT of the coroutine, as
# __yield_to does; it was read as yield PORT < -VALUE.
compile_and_run "yield_to_a_port" \
    'coro split(n: i64) (even: i64, odd: i64) {
    for i in 0..n { if i % 2 == 0 { yield even <- i } else { yield odd <- i * 10 } }
}
fn main() (r: i64) {
    let c = __coro_create(split, 4)
    for k in 0..4 { let v = __coro_resume(c) println(__coro_port(c) * 1000 + v) }
    mut r = 0
}' \
    "0
1010
2
1030" exact
compile_fails "error_yield_to_unknown_port" \
    'coro c(n: i64) (out: i64) { yield bad <- n }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: yield PORT <- VALUE: the port is a result of the coroutine"
compile_fails "error_yield_to_port_in_a_function" \
    'fn f(n: i64) (out: i64) { yield out <- n }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: yield PORT <- VALUE stands in a coroutine (coro)"
# <- is one token, as in the bootstrap: a<-1 is no longer a < -1.
compile_fails "error_arrow_outside_yield" \
    'fn main() (r: i64) { let a = 2 if a<-1 { println(1) } mut r = 0 }' \
    "line 1: <- stands only in yield PORT <- VALUE"
compile_and_run "less_than_negative" \
    'fn main() (r: i64) { let a = 0 - 2 if a < -1 { println(1) } mut r = 0 }' \
    "1"

# Several results: let (a, b) = f(...) takes them all (a call gave the
# first alone).  Two words come back with ret2, 3 to 8 with retn.
compile_and_run "several_results" \
    'fn div_mod(a: i64, b: i64) (q: i64, rem: i64) { mut q = a / b mut rem = a % b }
fn order(a: i64, b: i64) (lo: i64, hi: f64) {
    if a < b { mut lo = a mut hi = __i2f(b) return }
    mut lo = b
    mut hi = __i2f(a)
}
fn check(x: i64) (ok: bool, v: i64) { mut ok = x > 0 mut v = x * 2 }
fn three(a: i64) (x: i64, y: i64, z: i64) { mut x = a mut y = a * 10 mut z = a * 100 }
fn squares(n: i64) (s: [i64], total: i64) {
    mut s = make([i64], n)
    mut total = 0
    for i in 0..n { mut s[i] = i * i mut total += i * i }
}
fn eight() (a: i64, b: i64, c: i64, d: i64, e: i64, f: f64, g: i64, h: i64) {
    mut a = 1 mut b = 2 mut c = 3 mut d = 4 mut e = 5 mut f = 6.5 mut g = 7 mut h = 8
}
fn two_slices(n: i64) (p: [i64], q: [i32]) { mut p = make([i64], n) mut q = make([i32], n + 1) mut p[0] = 42 mut q[n] = 7 }
coro gen(n: i64) (r: i64) {
    for i in 0..n { let (x, y, z) = three(i) yield x + y + z }
    mut r = 0
}
fn main() (r: i64) {
    let (q, rem) = div_mod(7, 2)
    println(q * 10 + rem)
    let (lo, hi) = order(9, 4)
    println(lo * 10 + __f2i(hi))
    mut (q, _) = div_mod(100, 7)
    println(q)
    let (ok, v) = check(5)
    if !ok { println(0) } else { println(v) }
    let (ok2, v2) = check(0 - 5)
    if !ok2 { println(1) } else { println(v2) }
    let (x, y, z) = three(3)
    println(x + y + z)
    let (s, t) = squares(5)
    println(s.len * 1000 + s[4] * 10 + t)
    let (a, b, c, d, e, f, g, h) = eight()
    println(a + b + c + d + e + g + h + __f2i(f * 2.0))
    let (sp, sq) = two_slices(3)
    println(sp.len * 1000 + sq.len * 100 + sp[0] + sq[3])
    let (_, _, w) = three(9)
    println(w)
    let co = __coro_create(gen, 3)
    for k in 0..3 { println(__coro_resume(co)) }
    div_mod(1, 1)
    mut r = 0
}' \
    "31
49
14
10
1
333
5190
43
3449
900
0
111
222" exact
compile_fails "error_several_results_as_one_value" \
    'fn div_mod(a: i64, b: i64) (q: i64, rem: i64) { mut q = a / b mut rem = a % b }
fn main() (r: i64) { println(div_mod(7, 2)) mut r = 0 }' \
    "line 2: the function gives several results, not one value: take them with let (a, b) = f(...): div_mod"
compile_fails "error_several_results_count" \
    'fn div_mod(a: i64, b: i64) (q: i64, rem: i64) { mut q = a / b mut rem = a % b }
fn main() (r: i64) { let (a, b, c) = div_mod(7, 2) mut r = 0 }' \
    "line 2: the number of names is not the number of results of the function: div_mod"
compile_fails "error_several_results_of_one" \
    'fn one(a: i64) (r: i64) { mut r = a }
fn main() (r: i64) { let (a, b) = one(7) mut r = 0 }' \
    "line 2: the function gives one result: write let NAME = ...: one"
compile_fails "error_several_results_without_names" \
    'fn two(a: i64) (i64, i64) { a }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: a function with several results names each one with its type"
compile_fails "error_several_results_return_value" \
    'fn two(a: i64) (q: i64, rem: i64) { return a }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: a function with several results returns them with return alone"
compile_fails "error_several_results_from_a_closure" \
    'fn main() (r: i64) { let f = |x: i64| (a: i64, b: i64) { mut a = x mut b = x } mut r = 0 }' \
    "a closure gives one result"
compile_fails "error_several_results_of_a_value" \
    'fn main() (r: i64) { let f = |x: i64| x let (a, b) = f(1) mut r = 0 }' \
    "line 1: let (a, b) = CALL takes the results of a call of a function of the program by its name"
compile_fails "error_several_results_too_many_words" \
    'fn nine() (a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64, i: i64) { mut a = 1 }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: several results of a function take 8 words at most (a slice is 2, a struct the words of its fields): nine"

echo ""
echo "--- Literals, escapes and the last expression ---"

# The escapes of design document 01 in a string: every byte is printed.
compile_and_run "string_escapes" \
    'fn main() (r: i32) { let s = "\a\b\f\n\r\t\v\\\x27\"\x41\101é\U0001F600" let i = 0 while __byte_load(s, i) != 0 { println(__byte_load(s, i)) mut i = i + 1 } mut r = 0 }' \
    "781210139119239346565195169240159152128"

compile_and_run "character_literals" \
    "fn main() (r: i32) { println('a') println('\\n') println('\\'') println('é') println('\\u3042') println('\\x41') mut r = 0 }" \
    "9710392331235465"

# Exponents, a leading point, a trailing point; the bits of a literal are
# those of the nearest double (0.1, -0.0, the smallest subnormal, the
# largest double).
compile_and_run "float_literal_forms_and_bits" \
    'fn bits(x: f64) (r: i64) { let p = __malloc(8) __mem_store(p, x) mut r = __mem_load(p) }
fn main() (r: i32) { println(__f2i(2.5e3 + .5e1 + 1e-6 * 1e6 + 1.e1)) println(bits(0.1)) println(bits(-0.0)) println(bits(5e-324)) println(bits(1.7976931348623157e308)) println(bits(2.2250738585072011e-308)) mut r = 0 }' \
    "2516 4591870180066957722 -9223372036854775808 1 9218868437227405311 4503599627370495"

compile_fails "error_float_literal_too_large" \
    'fn main() (r: i32) { let x: f64 = 1e400 mut r = 0 }' \
    "line 1: a float literal too large for an f64"

compile_fails "error_unknown_escape" \
    'fn main() (r: i32) { __print_str("a\qb") mut r = 0 }' \
    "line 1: unknown escape in a string or character literal"

compile_fails "error_zero_byte_in_a_string" \
    'fn main() (r: i32) { __print_str("a\x00b") mut r = 0 }' \
    "a string cannot hold a zero byte"

# Comments (SYNTAX.md, "Comments"): // to the end of the line, and /* */,
# which nest as in Rust, so that a comment can go around code that has
# comments; // means nothing inside one, and a*/*c*/b is a * b with a
# comment between.
compile_and_run "block_comments" \
    '/* before the program */ /**/ /***/ /*/ still in */
fn main() (r: i32) {
    let a: i64 = 6 /* inline */ * 7
    println(a)
    /* around code that has comments:
    println(1) // not printed
    /* println(2) */
    println(3)
    */
    println(a*/*times*/2)
    println("/* a string */") // /* in a line comment
    /* // */ println(4)
    let x: i64 = 1 /* over
        lines */ + 2
    println(x)
    /*
     * a block
     * /* nested */
     */
    mut r = 0
}
/* at the end */' \
    "4284/*astring*/43"

compile_fails "error_block_comment_not_closed" \
    'fn main() (r: i32) {
    mut r = 0
}
/* never closed
fn f() (r: i64) { mut r = 1 }' \
    "line 4: a block comment without its closing"

# the line where the outer comment begins: the inner one is closed
compile_fails "error_nested_block_comment_not_closed" \
    'fn main() (r: i32) {
    /* one /* two */
    mut r = 0
}' \
    "line 2: a block comment without its closing"

compile_fails "error_block_comment_end_without_its_begin" \
    'fn main() (r: i32) {
    mut r = 0 */ 1
}' \
    "line 2: a \*/ without a /\* before it"

# The value of the last expression is the result only when the function
# never assigns its result variable (design document 05, D2): f and h
# keep the r they set.
compile_and_run "result_last_expression_only_when_unassigned" \
    'fn g() (r: i64) { mut r = 7 }
fn f() (r: i64) { mut r = 5
    g() }
fn h(p: i64) (r: i64) { mut r = 3
    __mem_store(p, 9) }
fn k(x: i64) (r: i64) { x + 1 }
fn m() (r: i64) { g() }
fn n(x: i64) (r: i64) { if x > 0 { mut r = 1 }
    x * 10 }
fn main() (r: i32) { let p = __malloc(16) println(f()) println(h(p)) println(k(1)) println(m()) println(n(4)) mut r = 0 }' \
    "53271"

echo ""
echo "--- f32 and slices ---"

# f32 values are the doubles of f32 numbers, and + - * / of f32 values
# are rounded to f32; a literal next to an f32 is the f32 nearest to it.
# println prints the bits of a float; the expected values come from
# numpy.float32.
compile_and_run "f32_values_bit_exact" \
    'let G: f32 = 0.1
let H: f64 = 0.1

fn third(x: f32) (r: f32)
{
    mut r = x / 3
}

fn lit() (r: f32)
{
    return 0.1
}

fn last(x: f32) (r: f32)
{
    x * 0.1
}

fn wide(x: f64) (r: f64)
{
    mut r = x
}

fn main() (r: i64)
{
    let a: f32 = 0.1
    let b: f32 = 0.2
    let c: f32 = a + b
    println(__f64_bits(c))
    let d: f32 = a * 3
    println(__f64_bits(d))
    let e: f32 = 1.0 / 3.0
    println(__f64_bits(e))
    let f: f64 = a + 0.1
    println(__f64_bits(f))
    let g: f64 = a
    println(__f64_bits(g))
    let h: f32 = g * 1.1
    println(__f64_bits(h))
    let n: i64 = 7
    let i: f32 = n
    println(__f64_bits(i))
    let j: i64 = i64(c * 100.0)
    println(j)
    println(a < 0.1)
    println(a == 0.1)
    println(H == 0.1)
    let big: f32 = 16777217
    println(__f64_bits(big))
    let s: f32 = 0.0
    let k: i64 = 0
    while k < 10 {
        mut s = s + 0.1
        mut k = k + 1
    }
    println(__f64_bits(s))
    println(__f64_bits(third(1)))
    println(__f64_bits(lit()))
    println(__f64_bits(last(a)))
    println(__f64_bits(G * G))
    println(__f64_bits(-a))
    let x: f64 = 0.3
    println(__f64_bits(a + x))
    println(__f64_bits(wide(a)))
    println(__f64_bits(wide(2)))
    let m: f32 = 0.1 * 0.1 + 1
    println(__f64_bits(m))
    mut r = 0
}' \
    '4599075939685498880
4599075939685498880
4599676419600023552
4596373779801702400
4591870180174331904
4592590755964387328
4619567317775286272
30
false
true
true
4715268809856909312
4607182419336888320
4599676419600023552
4591870180174331904
4576918229712109568
4576918229712109568
-4631501856680443904
4600877379348542259
4591870180174331904
4611686018427387904
4607227454753341440' exact

compile_and_check "f32_round_after_add" \
    'fn main() (r: i64) { let a: f32 = 0.1 let b: f32 = a + a println(b) mut r = 0 }' \
    "call_builtin f32_round 1"

compile_fails "error_f32_literal_too_large" \
    'fn main() (r: i64) { let a: f32 = 1e39 mut r = 0 }' \
    "line 1: a float literal too large for an f32"

compile_fails "error_bf16_value" \
    'fn main() (r: i64) { let b: bf16 = 1.0 mut r = 0 }' \
    "bf16 is a type of slice elements only"

# Every element type, stored and loaded with the instruction of its size;
# the whole numbers keep their low bytes.
compile_and_run "slice_element_types" \
    'fn main() (r: i64) {
    let b8: [i8] = make([i8], 2)
    mut b8[0] = 200
    mut b8[1] = 0 - 1
    println(b8[0])
    println(b8[1])
    let u8: [u8] = make([u8], 2)
    mut u8[0] = 300
    mut u8[1] = 0 - 1
    println(u8[0])
    println(u8[1])
    let h: [i16] = make([i16], 1)
    mut h[0] = 70000
    println(h[0])
    let uh: [u16] = make([u16], 1)
    mut uh[0] = 0 - 1
    println(uh[0])
    let w: [i32] = make([i32], 1)
    mut w[0] = 3000000000
    println(w[0])
    let uw: [u32] = make([u32], 1)
    mut uw[0] = 0 - 1
    println(uw[0])
    let q: [u64] = make([u64], 1)
    mut q[0] = 0 - 7
    println(q[0])
    let xs: [f32] = make([f32], 2)
    mut xs[0] = 0.1
    mut xs[1] = 1.5
    println(xs[0])
    let d: [f64] = make([f64], 2)
    mut d[0] = 0.1
    mut d[1] = d[0] + xs[0]
    println(d[0])
    println(d[1])
    let bf: [bf16] = make([bf16], 3)
    mut bf[0] = 1.0 / 3.0
    mut bf[1] = 0.1
    mut bf[2] = xs[1]
    println(bf[0])
    println(bf[1])
    println(bf[2])
    let bytes: [u8] = view([u8], xs.ptr, xs.len * 4)
    println(bytes.len)
    println(bytes[0] + bytes[1] * 256 + bytes[2] * 65536 + bytes[3] * 16777216)
    mut r = 0
}' \
    "-56
-1
44
255
4464
65535
-1294967296
4294967295
18446744073709551609
0.1
0.1
0.20000000149011612
0.33398438
0.100097656
1.5
8
1036831949" exact

# A value of a narrow type is cut where it is stored, whatever the last
# operator of it is.  Only + - * / and << were taken for values that can
# leave the range of their type: a | 298 left 510 in a u8, and (a + 1) | 1
# left 257 (also as an argument, a result, a field and under u8(x)).
compile_and_run "narrow_cut_after_bit_operators" \
    'struct S { a: u8, b: i8 }
fn low(v: u8) (u8) { (v + 1) | 1 }
fn same(v: u8) (r: u8) { mut r = (v + 1) ^ 0 }
fn wide(v: u8) (r: i64) { mut r = i64(v) }
fn main() (r: i64) {
    let a: u8 = 254
    mut a |= 298
    println(a)
    let b: u8 = 254
    mut b ^= 298
    println(b)
    let c: i8 = -2
    mut c &= 1023
    println(c)
    let v: u8 = 255
    let d: u8 = (v + 1) | 1
    println(d)
    let e: u8 = (v + 1) % 1000
    println(e)
    let f: u8 = (v + 1) >> 0
    println(f)
    let g: u8 = (v | 298) & 1023
    println(g)
    let h: u16 = v | 298
    println(h)
    println(low(v))
    println(same(v))
    println(wide(v | 298))
    println(wide((v + 1) | 1))
    println(i64(u8(v | 298)))
    let s = S { a: v | 298, b: 100 }
    mut s.a ^= 1298
    mut s.b |= 128
    println(s.a)
    println(s.b)
    // these stay in the range of the type, and are what they were
    let i: u8 = (v + 1) & 255
    println(i)
    let j: i8 = (c * 100) & 127
    println(j)
    let k: u8 = v % 7
    println(k)
    let m: u8 = (v >> 1) | 128
    println(m)
    mut r = 0
}' \
    "254
212
-2
1
0
0
255
511
1
0
255
1
255
237
-28
0
56
3
255" exact

# Parts share the memory of the slice; a slice variable set from another
# one too.
compile_and_run "slice_parts" \
    'fn mk(n: i64) (r: [i64]) {
    mut r = make([i64], n)
    let i: i64 = 0
    while i < n {
        mut r[i] = i * i
        mut i = i + 1
    }
}
fn main() (r: i64) {
    let m = mk(6)
    println(m[5])
    let p = m[2..5]
    println(p.len)
    println(p[0])
    println(m[..].len)
    println(m[4..][1])
    println(m[..2].len)
    println(mk(4)[3])
    println(mk(4)[1..3][1])
    println(mk(7).len)
    println(m[6..].len)
    mut p[0] = 99
    println(m[2])
    mut p = m
    mut p[0] = 98
    println(m[0])
    let k: i64 = 1
    println(m[k + 1])
    println(m[m[3] - 6])
    let e: [f32] = view([f32], 0, 0)
    println(e.len)
    mut r = 0
}' \
    "25
3
4
6
25
2
9
4
7
0
99
98
99
9
0" exact

# A slice as a parameter (two words), as a result (ret2 and push_ret2),
# as the last expression of a function, in a global and in a closure,
# which takes a copy of the address and the length.
compile_and_run "slice_functions_globals_closures" \
    'let GS: [i64]
fn sum(xs: [f32]) (r: f32) {
    let i: i64 = 0
    while i < xs.len {
        mut r = r + xs[i]
        mut i = i + 1
    }
}
fn tail(xs: [f32]) (r: [f32]) {
    xs[1..]
}
fn first_two(xs: [f32]) (r: [f32]) {
    return xs[..2]
}
fn fill(xs: [f32], v: f32, k: i64) (r: i64) {
    let i: i64 = 0
    while i < xs.len {
        mut xs[i] = v * i + k
        mut i = i + 1
    }
    mut r = xs.len
}
fn gsum() (r: i64) {
    let i: i64 = 0
    while i < GS.len {
        mut r = r + GS[i]
        mut i = i + 1
    }
}
fn main() (r: i64) {
    let xs: [f32] = make([f32], 4)
    mut xs[0] = 0.1
    mut xs[1] = 0.2
    mut xs[2] = xs[0] + xs[1]
    mut xs[3] = 3
    println(xs[2])
    println(sum(xs))
    let t = tail(xs)
    println(t.len)
    println(sum(t))
    let u: [f32] = first_two(xs)
    println(u.len)
    println(sum(u))
    println(fill(xs, 0.5, 1))
    println(xs[3])
    mut GS = make([i64], 5)
    mut GS[4] = 7
    mut GS[1] = 3
    println(gsum())
    let m: [i64] = make([i64], 6)
    mut m[5] = 25
    let get = |i: i64| m[i] * 2
    println(get(5))
    let put = |i: i64, v: i64| (r: i64) {
        mut m[i] = v
        mut r = m.len
    }
    println(put(1, 11))
    println(m[1])
    mut r = 0
}' \
    "0.3
3.6
3
3.5
2
0.3
4
2.5
10
50
6
11" exact

# A closure takes and gives slices as a function does: a slice parameter
# is two words of the call, a slice result comes back with ret2 (also
# through __call_fn and from a closure that took variables over).
compile_and_run "slice_closures_take_and_give" \
    'fn main() (r: i64) {
    let xs: [f32] = make([f32], 8)
    let i: i64 = 0
    while i < 8 {
        mut xs[i] = i * 1.5
        mut i = i + 1
    }
    let sum = |s: [f32]| (t: f32) {
        let j: i64 = 0
        while j < s.len {
            mut t = t + s[j]
            mut j = j + 1
        }
    }
    println(__f2i(sum(xs) * 10.0))
    let tail = |s: [f32], k: i64| (o: [f32]) {
        mut o = s[k..]
    }
    let t2: [f32] = tail(xs, 3)
    println(t2.len)
    println(__f2i(t2[0] * 10.0))
    let head = |s: [f32]| s[..2]
    let h = head(xs)
    println(h.len)
    let some = |s: [f32], k: i64| (o: [f32]) {
        if k > 0 {
            return s[k..k + 2]
        }
        s[..1]
    }
    println(some(xs, 2).len)
    let u: [f32] = some(xs, 0)
    println(u.len)
    let off: i64 = 1
    let pick = |s: [f32]| (o: [f32]) { mut o = s[off..off + 3] }
    let p: [f32] = pick(t2)
    println(__f2i(p[2] * 10.0))
    println(__f2i(sum(p) * 10.0))
    println(__f2i(__call_fn(sum, xs[4..]) * 10.0))
    mut r = 0
}' \
    "420
5
45
2
2
1
90
225
330" exact

# A slice field of a struct takes two slots of its local, the address and
# the length: set by a literal or by mut, read, indexed, cut and passed on
# like a slice variable, also in a struct in a struct.
# [a, b, c] makes a slice of the values: the type of the first element
# (an i64 for a number written as such, an f64 for such a float), or the
# element type of the slice that is wanted; structs, strings, slices of
# slices; in a region from its arena; free gives it back.
compile_and_run "slice_literals" \
    'struct P { x: i64, y: i64 }
struct Q { id: i64 }
fn total(xs: [i64]) (r: i64) { for v in xs { mut r = r + v } }
fn bytes(b: [u8]) (r: i64) { for v in b { mut r = r + v } }
fn ids(qs: [Q]) (r: i64) { for q in qs { mut r = r * 10 + q.id } }
fn main() (r: i64) {
    for n in [0, 1, 3, 55] { print(n) print(" ") }
    println("")
    let xs = [10, 20, 30]
    println(total(xs))
    println(total([1, 2, 3, 4]))
    println(bytes([200, 100]))
    let b: [u8] = [1, 2, 250]
    println(b[2])
    let f = [1.5, 2, 3.25]
    println(f[1] + f[2])
    let g: [f32] = [1, 2.5]
    println(g[1])
    println(["one", "two"][1])
    let k = 7
    println([k, k * 2, total(xs)][2])
    let ps = [P { x: 1, y: 2 }, P { x: 3, y: 4 }]
    println(ps[1].x + ps[0].y)
    let q = Q { id: 7 }
    println(ids([q, Q { id: 8 }, q]))
    let nested: [[u8]] = [[1], [2, 3, 4]]
    println(nested[1][2])
    free(xs)
    let first = 0
    let same = 0
    for i in 0..1000 {
        region {
            let t = [i, i + 1]
            if i == 0 { mut first = i64(t.ptr) }
            if i64(t.ptr) == first { mut same = same + 1 }
        }
    }
    println(same)
    mut r = 0
}' "0 1 3 55 60 10 300 250 5.25 2.5 two 60 5 787 4 1000"
compile_fails "slice_literal_empty" 'fn main() (r: i64) {
    let xs = []
    mut r = 0 }' "error: line 2: a slice without elements is make"
compile_fails "slice_literal_types" 'fn main() (r: i64) {
    let xs = [1, "a"]
    mut r = 0 }' "error: line 2: expected i64, and this is string"
compile_fails "slice_literal_unclosed" 'fn main() (r: i64) {
    let xs = [1, 2
    mut r = 0 }' "error: line 3: expected , or ] behind an element of the slice"
compile_fails "slice_literal_too_large" 'fn main() (r: i64) {
    let b: [u8] = [1, 256]
    mut r = 0 }' "error: line 2: this number does not fit in the type u8"
compile_fails "slice_literal_out_of_region" 'fn main() (r: i64) {
    let keep: [i64] = make([i64], 1)
    region {
        mut keep = [1, 2]
    }
    mut r = 0 }' "error: line 4: this value may be memory of the region"
compile_and_run "slice_struct_fields" \
    'struct Buf {
    id: i64,
    data: [f32],
    n: i64,
}
struct Pair {
    a: Buf,
    tag: [u8],
}
fn total(xs: [f32]) (r: f32) {
    let i: i64 = 0
    while i < xs.len {
        mut r = r + xs[i]
        mut i = i + 1
    }
}
fn main() (r: i64) {
    let b: Buf = Buf { id: 7, data: make([f32], 4), n: 3 }
    mut b.data[1] = 2.5
    mut b.data[3] = b.data[1] * 2
    println(b.id)
    println(b.data.len)
    println(b.n)
    println(__f2i(total(b.data) * 10.0))
    let part = b.data[1..]
    println(part.len)
    mut b.data = make([f32], 9)
    println(b.data.len)
    println(b.id + b.n)
    let c = Buf { data: part, n: 1 }
    println(c.data.len)
    println(__f2i(c.data[2] * 10.0))
    mut c.n = c.data.ptr - part.ptr
    println(c.n)
    let msg: [u8] = make([u8], 3)
    mut msg[0] = 104
    let p: Pair = Pair { tag: msg }
    mut p.a.data = part[..2]
    println(p.a.data.len)
    println(p.tag[0])
    println(__f2i(total(p.a.data[..1]) * 10.0))
    mut r = 0
}' \
    "7
4
3
75
3
9
10
3
50
0
2
104
25" exact

# After a syntax error the compiler of an installation says when the
# sources are others than those it was built from (PREFIX/SOURCE); it read
# a byte behind a name of the environment, which Linux did not map.
TOTAL=$((TOTAL + 1))
mkdir -p "$TMPDIR/inst/bin"
cp "$COMPILER" "$TMPDIR/inst/bin/parser"
echo 5 > "$TMPDIR/inst/SOURCE"
printf 'fn main() (r: i64) {\n    let x = )\n    mut r = 0\n}\n' > "$TMPDIR/note.al"
note_rc=0
ALANG_HOME="$ROOT" ALANG_COMPILER="$TMPDIR/inst/bin/parser" A_LONG_NAME_OF_THE_ENVIRONMENT=1 \
    "$TMPDIR/inst/bin/parser" "$TMPDIR/note.al" "$TMPDIR/note.dfasm" > "$TMPDIR/note.log" 2>&1 || note_rc=$?
if [ "$note_rc" = 1 ] && grep -q "note: the compiler in .* was built from other sources" "$TMPDIR/note.log"; then
    echo "PASS: tools_note"
    PASS=$((PASS + 1))
else
    echo "FAIL: tools_note - status $note_rc"
    cat "$TMPDIR/note.log"
    FAIL=$((FAIL + 1))
fi

# for x in s: every element in turn, with the type of the elements; the
# slice is taken once before the loop; break, continue, a loop in a loop,
# a part, a field and an empty slice.
compile_and_run "slice_for_in" \
    'struct Box {
    vals: [i32],
}
fn main() (r: i64) {
    let xs: [f32] = make([f32], 5)
    let i: i64 = 0
    while i < 5 {
        mut xs[i] = i * 0.5
        mut i = i + 1
    }
    let t: f32 = 0.0
    for x in xs {
        mut t = t + x
    }
    println(__f2i(t * 10.0))
    let bs: [u8] = make([u8], 4)
    mut bs[0] = 200
    mut bs[1] = 7
    mut bs[2] = 255
    mut bs[3] = 1
    let n: i64 = 0
    for b in bs {
        if b == 7 {
            continue
        }
        if b == 1 {
            break
        }
        for y in xs[3..] {
            mut n = n + b
        }
    }
    println(n)
    let bx: Box = Box { vals: make([i32], 3) }
    mut bx.vals[0] = 0 - 5
    mut bx.vals[2] = 9
    let s: i64 = 0
    for v in bx.vals {
        mut s = s * 10 + v
    }
    println(s)
    let ys = xs
    let k: i64 = 0
    for y in ys {
        mut ys = xs[..1]
        mut k = k + 1
    }
    println(k)
    let e: [f64] = make([f64], 0)
    for z in e {
        println(999)
    }
    let ws: [bf16] = make([bf16], 2)
    mut ws[1] = 1.25
    for w in ws {
        println(__f2i(w * 100.0))
    }
    mut r = 0
}' \
    "50
910
-491
5
0
125" exact

# s[i] is checked with one comparison without the sign; a failed check
# writes FILE:LINE and the numbers and stops the program with status 101.
compile_and_check "slice_index_check_is_unsigned" \
    'fn main() (r: i64) { let xs: [i64] = make([i64], 3) let i: i64 = 2 println(xs[i]) mut r = 0 }' \
    "i64.lt_u"

# compile_and_run_fails NAME SOURCE STATUS MESSAGE [OPTION]
# The program builds, and running it ends with the exit status STATUS and
# writes MESSAGE on the standard error.
compile_and_run_fails() {
    local name="$1"
    local src="$2"
    local status="$3"
    local msg="$4"
    TOTAL=$((TOTAL + 1))
    local al_file="$TMPDIR/${name}.al"
    local exe_file="$TMPDIR/${name}"
    local rc=0
    printf '%s\n' "$src" > "$al_file"
    build_exe "$al_file" "$exe_file" "$TMPDIR/${name}.log" || rc=$?
    if [ $rc -ne 0 ]; then
        report_build_failure "$name" $rc
        return 0
    fi
    rc=0
    "$exe_file" < /dev/null > /dev/null 2> "$TMPDIR/${name}.err" || rc=$?
    if [ $rc -ne "$status" ]; then
        echo "FAIL: $name - exit status $rc, expected $status"
        FAIL=$((FAIL + 1))
    elif ! grep -a -q -F -- "$msg" "$TMPDIR/${name}.err"; then
        echo "FAIL: $name - expected '$msg' on the standard error, got '$(head -c 200 "$TMPDIR/${name}.err")'"
        FAIL=$((FAIL + 1))
    else
        echo "PASS: $name"
        PASS=$((PASS + 1))
    fi
}

compile_and_run_fails "slice_index_out_of_range" \
    'fn main() (r: i64) {
    let xs: [i64] = make([i64], 3)
    let i: i64 = 3
    println(xs[i - 1])
    println(xs[i])
    mut r = 0
}' 101 "slice_index_out_of_range.al:5: index 3 out of range for length 3"

compile_and_run_fails "slice_negative_index" \
    'fn main() (r: i64) {
    let xs: [i32] = make([i32], 3)
    mut xs[0 - 1] = 5
    mut r = 0
}' 101 ":3: index -1 out of range for length 3"

compile_and_run_fails "slice_range_end_out_of_range" \
    'fn main() (r: i64) {
    let xs: [u8] = make([u8], 10)
    let p = xs[2..11]
    mut r = 0
}' 101 ":3: range end 11 out of range for length 10"

compile_and_run_fails "slice_range_backwards" \
    'fn main() (r: i64) {
    let xs: [u8] = make([u8], 10)
    let p = xs[5..4]
    mut r = 0
}' 101 ":3: range starts at 5 but ends at 4"

# make([T], n) with n * size beyond 2^48 bytes (here it wraps around to 8
# bytes), a negative n, or no memory for it would give a slice longer than
# its memory, whose s[i] writes anywhere: the program ends instead.
compile_and_run_fails "make_slice_too_long" \
    'fn main() (r: i64) {
    let n: i64 = 2305843009213693953
    let xs: [i64] = make([i64], n)
    mut xs[1000] = 7
    mut r = xs[1000]
}' 101 "make_slice_too_long.al:3: no memory for 2305843009213693953 elements of 8 bytes"

compile_and_run_fails "make_slice_negative" \
    'fn main() (r: i64) {
    let n: i64 = 0 - 5
    region {
        let xs: [i32] = make([i32], n)
        println(xs.len)
    }
    mut r = 0
}' 101 ":4: no memory for -5 elements of 4 bytes"

compile_and_run_fails "make_slice_no_memory" \
    'struct Big { a: i64, b: i64, c: i64, d: i64 }
fn main() (r: i64) {
    let n: i64 = 1 << 43
    let xs: [Big] = make([Big], n)
    mut r = xs.len
}' 101 ":4: no memory for 8796093022208 elements of 32 bytes"

# --no-bounds-check leaves the checks out.
TOTAL=$((TOTAL + 1))
printf '%s\n' 'fn main() (r: i64) { let xs: [i64] = make([i64], 3) let i: i64 = 3 println(xs[i]) mut r = 0 }' > "$TMPDIR/no_bounds_check.al"
if "$COMPILER" --no-bounds-check "$TMPDIR/no_bounds_check.al" "$TMPDIR/no_bounds_check.dfasm" > "$TMPDIR/no_bounds_check.log" 2>&1 \
    && [ -s "$TMPDIR/no_bounds_check.dfasm" ] \
    && ! grep -q "bounds_fail" "$TMPDIR/no_bounds_check.dfasm" \
    && ! grep -q "i64.lt_u" "$TMPDIR/no_bounds_check.dfasm"; then
    echo "PASS: no_bounds_check"
    PASS=$((PASS + 1))
else
    echo "FAIL: no_bounds_check - the checks are still there (or the compile failed)"
    FAIL=$((FAIL + 1))
fi

compile_fails "error_slice_as_one_word" \
    'fn main() (r: i64) {
    let xs: [f32] = make([f32], 3)
    let x: i64 = xs
    mut r = 0
}' "line 3: a slice is two words; use s.ptr or s.len here"

compile_fails "error_slice_types_differ" \
    'fn f(xs: [f64]) (r: i64) { mut r = xs.len }
fn main() (r: i64) {
    let xs: [f32] = make([f32], 3)
    mut r = f(xs)
}' "line 4: expected \[f64\], and this is \[f32\]: f"

compile_fails "error_slice_expected" \
    'fn f(xs: [f32]) (r: i64) { mut r = xs.len }
fn main() (r: i64) { mut r = f(5) }' \
    "line 2: expected a slice of type: \[f32\]"

compile_fails "error_slice_field" \
    'fn main() (r: i64) {
    let xs: [f32] = make([f32], 3)
    mut r = xs.size
}' "line 3: a slice has the fields len and ptr only: size"

compile_fails "error_slice_set_length" \
    'fn main() (r: i64) {
    let xs: [f32] = make([f32], 3)
    mut xs.len = 2
    mut r = 0
}' "line 3: the address and the length of a slice cannot be set"

compile_fails "error_slice_element_type" \
    'fn main() (r: i64) { let xs: [f16] = make([f16], 3) mut r = 0 }' \
    "this type is not built yet: f16"

compile_fails "error_slice_global_value" \
    'let G: [i64] = 5
fn main() (r: i64) { mut r = 0 }' \
    "a global slice starts empty"

compile_fails "error_for_in_needs_range_or_slice" \
    'fn main() (r: i64) {
    let n: i64 = 5
    for i in n {
        println(i)
    }
    mut r = 0
}' "line 3: for x in E: E is a range a..b or a slice: i"

compile_fails "error_slice_from_a_closure_without_slice" \
    'fn main() (r: i64) {
    let f = |n: i64| n * 2
    let xs: [f32] = f(3)
    mut r = 0
}' "line 3: expected a slice of type: \[f32\]"

# Text the parser does not expect inside ( ) or [ ] is an error; it used
# to be skipped, and a[i][j] lost [j].
compile_and_run "index_twice" \
    'fn main() (r: i64) { let a = __malloc(64) __mem_store(a, a + 16) __mem_store(a + 24, 42) let b: i64 = a[0][1] println(b) mut r = 0 }' \
    "42"

compile_fails "error_text_in_arguments" \
    'fn main() (r: i64) {
    let a: i64 = 5
    println(a ] 7)
    mut r = 0
}' "line 3: expected , or ) in the arguments of: println"

compile_fails "error_text_in_index" \
    'fn main() (r: i64) {
    let a = __malloc(16)
    println(a[1 2])
    mut r = 0
}' "line 3: expected \] after the index"

compile_fails "error_part_of_a_number" \
    'fn main() (r: i64) {
    let n: i64 = 4
    println(n[1..2].len)
    mut r = 0
}' "line 3: expected a slice"

echo "--- String Operations ---"

compile_and_run "str_cat_basic" \
    'fn main() { let s = __str_cat("Hello, ", "World!"); __print_str(s) }' \
    "Hello, World!"

compile_and_run "str_cmp_equal" \
    'fn main() { let r = __str_cmp("abc", "abc"); println(r) }' \
    "0"

compile_and_run "str_cmp_less" \
    'fn main() { let r = __str_cmp("abc", "abd"); println(r) }' \
    "-1"

compile_and_run "str_cmp_greater" \
    'fn main() { let r = __str_cmp("abd", "abc"); println(r) }' \
    "1"

compile_and_run "str_at_basic" \
    'fn main() { let c = __str_at("Hello", 1); println(c) }' \
    "101"

compile_and_run "str_len_basic" \
    'fn main() { let n = __str_len("Hello"); println(n) }' \
    "5"

compile_and_run "print_str_basic" \
    'fn main() { __print_str("Hi") }' \
    "Hi"

compile_and_run "str_fmt_int_positive" \
    'fn main() { __print_str(__str_fmt_int(42)) }' \
    "42"

compile_and_run "str_fmt_int_zero" \
    'fn main() { __print_str(__str_fmt_int(0)) }' \
    "0"

compile_and_run "str_fmt_int_negative" \
    'fn main() { __print_str(__str_fmt_int(-123)) }' \
    "-123"

compile_and_run "str_fmt_int_combined" \
    'fn main() { __print_str(__str_cat("count=", __str_fmt_int(99))) }' \
    "count=99"

echo "--- Module System ---"

# Create a helper module file
cat > "$TMPDIR/mod_helper.al" << 'MODHELPER'
fn mod_add(a: i64, b: i64) (r: i64) {
    mut r = a + b
}
MODHELPER

# Test mod declaration (compiler must run from the directory with the mod files)
TOTAL=$((TOTAL + 1))
cat > "$TMPDIR/mod_basic.al" << 'MODSRC'
mod mod_helper;
fn main() { let v = mod_add(3, 4); println(v) }
MODSRC
set +e
SAVED_PWD="$(pwd)"
cd "$TMPDIR"
build_exe mod_basic.al mod_basic mod_basic.log
COMP_RC=$?
cd "$SAVED_PWD"
if [ $COMP_RC -eq 0 ]; then
    output=$("$TMPDIR/mod_basic" 2>&1)
    if [ "$output" = "7" ]; then
        echo "PASS: mod_basic"
        PASS=$((PASS + 1))
    else
        echo "FAIL: mod_basic - got '$output'"
        FAIL=$((FAIL + 1))
    fi
elif [ $COMP_RC -eq 2 ]; then
    echo "FAIL: mod_basic - linking failed"
    FAIL=$((FAIL + 1))
else
    echo "FAIL: mod_basic - compilation failed"
    FAIL=$((FAIL + 1))
fi
set -e

echo "--- Array Support ---"

compile_and_run "array_basic" \
    'fn main() { let arr = __malloc(80); mut arr[0] = 42; println(arr[0]) }' \
    "42"

compile_and_run "array_multi" \
    'fn main() { let arr = __malloc(80); mut arr[0] = 10; mut arr[1] = 20; mut arr[2] = 30; println(arr[0]); println(arr[1]); println(arr[2]) }' \
    "10
20
30"

compile_and_run "array_index_expr" \
    'fn main() { let arr = __malloc(80); mut arr[0] = 100; mut arr[1] = 200; let i = 1; println(arr[i]) }' \
    "200"

# __print_str_ln was compiled as __print_str: no newline.  The comparison
# without line breaks could not see it, so this case is exact.
compile_and_run "print_str_ln" \
    'fn main() { __print_str_ln("Hello"); __print_str("Wor"); __print_str_ln("ld"); __print_str_ln("") }' \
    "Hello
World" exact

echo "--- Logical operators ---"
# && and || look at the right side only when the left one does not decide;
# otherwise the value is the one of the side looked at last.
compile_and_run "logic_stops_early" \
    'fn say(n: i64, v: i64) (r: i64) { print(n) mut r = v }
fn main() (r: i64) {
    if say(1, 0) != 0 && say(2, 1) != 0 { println(100) }
    if say(3, 1) != 0 || say(4, 1) != 0 { println(101) }
    if say(5, 1) != 0 && say(6, 1) != 0 { println(102) }
    if say(7, 0) != 0 || say(8, 0) != 0 { println(103) } else { println(104) }
    let z: i64 = 0
    if z != 0 && 10 / z > 1 { println(105) }
    let p: i64 = 0
    while p != 0 && __mem_load(p) > 0 { mut p = __mem_load(p) }
    let a = z == 0 || __mem_load(p) == 1
    if a { println(106) }
    say(9, 0) == 0 && say(10, 1) == 1
    println(0)
    mut r = 0
}' \
    "1 3 101 5 6 102 7 8 104 106 9 10 0"


echo "--- match on values ---"
compile_and_run "match_numbers" \
    'fn f(x: i64) (r: i64) {
    match x {
        0 => mut r = 100,
        -1 => mut r = 200,
        0xff => { let y = x * 2 mut r = y },
        _ => mut r = 300
    }
}
fn main() (r: i64) { println(f(0)) println(f(0 - 1)) println(f(255)) println(f(7)) mut r = 0 }' \
    "100 200 510 300"
compile_and_run "match_strings_and_bools" \
    'fn f(s: string) (r: i64) { match s { "add" => mut r = 1, "sub" => mut r = 2, "" => mut r = 3, _ => mut r = 9 } }
fn g(b: bool) (r: i64) { match b { true => mut r = 1, false => mut r = 0 } }
fn main() (r: i64) { println(f("add")) println(f("sub")) println(f("")) println(f("addd")) println(g(3 > 2)) println(g(2 > 3)) mut r = 0 }' \
    "1 2 3 9 1 0"
compile_and_run "match_first_arm_wins_and_is_read_once" \
    'fn next(p: i64) (r: i64) { mut r = __mem_load(p) + 1 __mem_store(p, r) }
fn main() (r: i64) { let p = __alloca(8) __mem_store(p, 0)
    match next(p) { 2 => println(2), 1 => println(1), _ => println(9) }
    println(__mem_load(p)) mut r = 0 }' \
    "1 1"
compile_and_run "match_variants_with_wildcard" \
    'enum Op { Add(i64), Sub(i64), Nop, Halt }
fn f(o: Op) (r: i64) { match o { Add(n) => mut r = n, Sub(_) => mut r = 5, _ => mut r = 7 } }
fn main() (r: i64) { println(f(Add(3))) println(f(Sub(4))) println(f(Nop)) println(f(Halt)) mut r = 0 }' \
    "3 5 7 7"
compile_and_run "if_and_match_as_values" \
    'fn f(x: i64) (r: i64) {
    let a = if x > 10 { 1 } else if x > 5 { 2 } else { let t = x * 10 t }
    let b: i64 = match a { 1 => 100, 2 => 200, _ => a }
    mut r = if b == 100 { 0 } else { b }
    mut r = r + 1
}
fn main() (r: i64) { println(f(11)) println(f(6)) println(f(3)) mut r = 0 }' \
    "1 201 31"
compile_and_run "ranges_and_assignment_operators" \
    'fn main() (r: i64) {
    let s: i64 = 0
    for i in 1..=4 { mut s += i }
    println(s)
    for i in 1..4 { mut s <<= 1 }
    println(s) mut s >>= 2 println(s) mut s |= 3 println(s) mut s &= 22 println(s) mut s ^= 0b101 println(s)
    mut r = 0
}' \
    "10 80 20 23 22 19"

compile_fails "error_match_not_exhaustive" \
    'fn main() (r: i64) { let x = 3 let y = match x { 1 => 10, 2 => 20 } mut r = y }' \
    "line 1: "
compile_fails "error_match_unknown_variant" \
    'enum Color { Red, Green }
fn main() (r: i64) { let c = Red match c { Red => println(1), Blue => println(2) } mut r = 0 }' \
    "line 2: "
compile_fails "error_match_mixed_patterns" \
    'enum Color { Red, Green }
fn main() (r: i64) { let c = Red match c { Red => println(1), 3 => println(2) } mut r = 0 }' \
    "line 2: "

echo "--- Programs that must not compile ---"
# Source that is no alang, which the compiler used to skip or to read as
# something else.
compile_fails "error_assignment_without_mut" \
    'fn main() (r: i64) {
    let x = 1
    x = 2
    mut r = x
}' \
    "line 3: an assignment begins with mut"
compile_fails "error_assignment_operator_without_mut" \
    'fn main() (r: i64) { let x = 1
    x += 2
    mut r = x }' \
    "line 2: an assignment begins with mut"
compile_fails "error_yield_in_a_function" \
    'fn f() (r: i64) {
    yield 1
    mut r = 0 }
fn main() (r: i64) { mut r = f() }' \
    "line 2: yield stands in a coroutine"
compile_fails "error_value_not_used" \
    'fn main() (r: i64) { let x = 1
    x == 2
    mut r = x }' \
    "line 2: nothing uses the value of this expression"
compile_fails "error_value_not_used_in_loop" \
    'fn main() (r: i64) { let x = 1
    while x < 3 {
        mut x = x + 1
        x
    }
    mut r = x }' \
    "line 4: nothing uses the value of this expression"
compile_fails "error_question_mark" \
    'fn f() (r: i64) { mut r = 1 }
fn main() (r: i64) { let x = f()? mut r = x }' \
    "line 2: ? takes a Result or an Option (the enums Result<T, E> and Option<T> of the prelude); this is: i64"
compile_fails "error_missing_parenthesis" \
    'fn main() (r: i64) {
    println((1 + 2)
    mut r = 0
}' \
    "line 3: expected"
compile_fails "error_missing_brace" \
    'fn main() (r: i64) {
    if 1 == 1 { println(1)
    mut r = 0
}' \
    "has no } at its end"
compile_fails "error_block_without_brace" \
    'fn main() (r: i64) {
    if 1 == 1 println(1)
    mut r = 0
}' \
    "line 2: expected { to open a block"
compile_fails "error_missing_operand" \
    'fn main() (r: i64) { let x = 1 + mut r = x }' \
    "line 1: expected an expression"
compile_fails "error_junk_at_the_top" \
    'fn main() (r: i64) { mut r = 0 }
main()' \
    "line 2: "
compile_fails "error_brace_at_the_top" \
    'fn main() (r: i64) { mut r = 0 }
}' \
    "line 2: "
compile_fails "error_let_without_type_and_value" \
    'fn main() (r: i64) { let x mut r = 0 }' \
    "line 1: a new variable needs a type or a value: let NAME: TYPE = VALUE: x"
compile_fails "error_type_missing" \
    'fn f(a: ) (r: i64) { mut r = a }
fn main() (r: i64) { mut r = f(1) }' \
    "line 1: expected a type"
compile_fails "error_parameter_without_comma" \
    'fn f(a: i64 b: i64) (r: i64) { mut r = a + b }
fn main() (r: i64) { mut r = f(1, 2) }' \
    "line 1: expected , or ) after a parameter, not: b"
compile_fails "error_closure_parameter_without_comma" \
    'fn main() (r: i64) { let f = |a b| a + b mut r = f(1, 2) }' \
    "line 1: expected , or | after a parameter of the closure, not: b"
compile_fails "error_closure_in_call_without_comma" \
    'fn f(a: i64, b: i64) (r: i64) { mut r = a + b }
fn main() (r: i64) { mut r = f(1 2) }' \
    "line 2: "
compile_fails "error_route_extend" \
    'fn f(p: i64) (r: i64) { mut r = p }
route R { p if p == 1 => f }
route extend R { p if p == 2 => f }
fn main() (r: i64) { mut r = R(1) }' \
    "line 3: "
compile_fails "error_pipeline" \
    'fn main() (r: i64) { mut r = 0 }
pipeline P { a |> b }' \
    "line 2: "
compile_fails "error_variant_twice" \
    'enum A { X, Y }
enum B { Y, Z }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: there is a variant of this name already"
compile_fails "error_number_too_large" \
    'fn main() (r: i64) { let x = 18446744073709551616 mut r = 0 }' \
    "line 1: a whole number has at most 64 bits"
compile_fails "error_hex_number_too_large" \
    'fn main() (r: i64) { let x = 0x10000000000000000 mut r = 0 }' \
    "line 1: a whole number has at most 64 bits"
compile_fails "error_letters_after_a_number" \
    'fn main() (r: i64) { let x = 12abc mut r = 0 }' \
    "line 1: a number ends before a letter"
compile_fails "error_parallel_for" \
    'fn main() (r: i64) {
    par for i in 0..4 { println(i) }
    mut r = 0 }' \
    "line 2: nothing uses the value"
for bad in 'f(1)' 'map(f, 1)' 'filter()' 'reduce(f)' 'reduce(f, 1) |> f' 'map(|a, b| a)' '3' '|> f'; do
    compile_fails "error_graph_stage: $bad" \
        'import "lib/graph.al"
fn f(x: i64) (r: i64) { mut r = x }
graph g { source("file:x") |> '"$bad"' |> sink("stdout") }' \
        "error: line 3: "
done
compile_fails "error_graph_source_uri" \
    'import "lib/graph.al"
graph g { source("x") |> sink("stdout") }' \
    "line 2: a source is file:PATH, tcp-listen:PORT, tcp:PORT, udp:PORT, listen:PORT, store:NAME or stdin: x"
compile_fails "error_graph_sink_uri" \
    'import "lib/graph.al"
graph g { source("file:x") |> sink("out") }' \
    "line 2: a sink is stdout, file:PATH, tcp:PORT, udp:PORT or store:NAME: out"
compile_fails "error_graph_without_sink" \
    'import "lib/graph.al"
graph g { source("file:x") }' \
    "line 2: a source reads no edge and writes one"

# A stage whose name begins with s was taken for a source or a sink and
# left out.
printf '\003\000\000\000\000\000\000\000' > "$TMPDIR/graph_square.bin"
compile_and_run "graph_stage_named_square" \
    'import "lib/graph.al"
fn square(x: i64) (r: i64) { mut r = x * x }
graph g { source("file:'"$TMPDIR"'/graph_square.bin") |> square |> sink("stdout") }' \
    "9"
compile_and_run "graph_reduce_from_a_constant" \
    'import "lib/graph.al"
let START: i64 = 40
fn add(x: i64, acc: i64) (r: i64) { mut r = x + acc }
graph g { source("file:'"$TMPDIR"'/graph_square.bin") |> reduce(add, -START - 2) |> sink("stdout") }' \
    "-39"

# The error names the file when it is not the one given to the compiler.
printf 'fn broken() (r: i64) {\n    let x = 1\n    x = 2\n    mut r = x\n}\n' > "$TMPDIR/broken_part.al"
compile_fails "error_in_an_imported_file" \
    'import "'"$TMPDIR"'/broken_part.al"
fn main() (r: i64) { mut r = broken() }' \
    "error: $TMPDIR/broken_part.al: line 3: an assignment begins with mut"
compile_fails "error_after_an_import_names_its_own_line" \
    'import "lib/buf.al"
fn main() (r: i64) {
    nothing_there(1)
    mut r = 0 }' \
    "error: line 3: unknown function: nothing_there"

# A parameter list that ends at a brace kept the parser waiting for its ).
compile_fails "error_parameters_without_end" \
    'fn main() (r: i64) { mut r = 0 }
fn broken( {' \
    "line 2: expected a parameter, NAME: TYPE, or ), not: {"

# Programs with tokens left out, doubled and changed: the compiler ends,
# with a message when it writes nothing (parser_fuzz.py).
TOTAL=$((TOTAL + 1))
if python3 selfhost/tests/parser_fuzz.py "$COMPILER" "$TMPDIR/parser_fuzz" \
    "${PARSER_FUZZ_SEED:-1}" "${PARSER_FUZZ:-300}" > "$TMPDIR/parser_fuzz.log" 2>&1; then
    echo "PASS: damaged_programs"
    PASS=$((PASS + 1))
else
    echo "FAIL: damaged_programs"
    tail -20 "$TMPDIR/parser_fuzz.log"
    FAIL=$((FAIL + 1))
fi

# Several errors of one program are reported in one run.
compile_fails "error_second_of_two" \
    'fn main() (r: i64) {
    let x = 1
    x = 2
    let y = 1 +
    mut r = x
}' \
    "line 5: expected an expression"

echo "--- if and match that give a value ---"
compile_and_run "if_at_the_end_of_a_function" \
    'fn f(x: i64) (r: i64) { if x > 1 { 5 } else if x == 1 { return 7 } else { 6 } }
fn half(x: i64) (r: f64) { if x > 10 { x / 4.0 } else { 1 } }
fn tail(xs: [i64]) (r: [i64]) { if xs.len > 1 { xs[1..] } else { xs } }
fn set(x: i64) (r: i64) { mut r = 9 if x > 1 { 5 } else { 6 } }
fn main() (r: i64) {
    let xs: [i64] = make([i64], 5)
    println(f(3)) println(f(1)) println(f(0)) __fprint(half(14) * 10)
    println(tail(xs).len) println(tail(xs[..1]).len) println(set(3)) mut r = 0
}' \
    "5 7 6 35 4 1 9"
compile_and_run "match_at_the_end_of_a_function" \
    'enum E { A(i64), B, C }
fn g(x: i64) (r: i64) { match x { 1 => 5, 2 => { let y = x * 100 y }, _ => 6 } }
fn h(e: E) (r: i64) { match e { A(n) => n, B => 2, C => 3 } }
fn main() (r: i64) { println(g(1)) println(g(2)) println(g(3)) println(h(A(42))) println(h(B)) println(h(C)) mut r = 0 }' \
    "5 200 6 42 2 3"
compile_and_run "return_an_if_or_a_match" \
    'fn f(x: i64) (r: i64) { return if x > 1 { 5 } else { 6 } }
fn g(x: i64) (r: i64) { if x == 9 { return match x { 9 => 1, _ => 2 } } mut r = 3 }
fn main() (r: i64) { println(f(3)) println(f(0)) println(g(9)) println(g(8)) mut r = 0 }' \
    "5 6 1 3"
compile_fails "error_if_as_an_argument" \
    'fn main() (r: i64) {
    println(if 1 == 1 { 3 } else { 4 }) mut r = 0 }' \
    "line 2: if and match give a value only behind"
compile_fails "error_pattern_twice" \
    'fn main() (r: i64) { let x = 3
    match x { 1 => println(1),
              1 => println(2), _ => println(3) } mut r = 0 }' \
    "line 3: this arm never runs"

echo "--- Names that are missing or there twice ---"
compile_fails "error_mut_of_an_unknown_name" \
    'fn main() (r: i64) { let count = 1
    mut cuont = 2 mut r = count }' \
    "line 2: mut changes a variable, and there is none of this name here (let makes a new one): cuont"
compile_fails "error_mut_of_an_unknown_name_in_a_closure" \
    'fn main() (r: i64) {
    let c = |x: i64| (r: i64) { mut z = 3 mut r = x } println(c(1)) mut r = 0 }' \
    "line 2: mut changes a variable"
compile_fails "error_field_of_no_struct" \
    'struct P { x: i64 }
let G: i64 = 0
fn main() (r: i64) { mut G.x = 3
    mut r = 0 }' \
    "line 3: a value of type i64 has no fields"
compile_fails "error_reading_a_field_of_no_struct" \
    'struct P { x: i64 }
let G: i64 = 0
fn main() (r: i64) { println(G.x) mut r = 0 }' \
    "line 3: a value of type i64 has no fields"
compile_fails "error_global_twice" \
    'let G: i64 = 1
let G: i64 = 2
fn main() (r: i64) { println(G) mut r = 0 }' \
    "line 2: there is a global of this name already: G"
compile_fails "error_struct_twice" \
    'struct P { x: i64 }
struct P { y: i64 }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: there is a struct of this name already: P"
compile_fails "error_field_twice" \
    'struct P { x: i64, x: i64 }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: there is a field of this name already: x"
compile_fails "error_parameter_twice" \
    'fn f(a: i64, a: i64) (r: i64) { mut r = a }
fn main() (r: i64) { println(f(1, 2)) mut r = 0 }' \
    "line 1: there is a parameter or a result of this name already: a"

echo "--- Functions that are missing or there twice ---"
compile_fails "error_undefined_function" \
    'fn main() (r: i64) { let a: i64 = 3
    println(no_such_fn(a)) mut r = 0 }' \
    "line 2: unknown function: no_such_fn"
compile_fails "error_function_defined_twice" \
    'fn f() (r: i64) { mut r = 1 }
fn f() (r: i64) { mut r = 2 }
fn main() (r: i64) { println(f()) mut r = 0 }' \
    "line 2: defined twice: f"

echo "--- Object File Output ---"
compile_only "valid_object" "$HEADER $FOOTER"

# The first bytes of the object file: Mach-O on macOS, ELF on Linux
TOTAL=$((TOTAL + 1))
echo "$HEADER $FOOTER" > "$TMPDIR/magic_test.al"
compile_asm "$TMPDIR/magic_test.al" "$TMPDIR/magic_test.dfasm" "$TMPDIR/magic_test.log" || true
"$DFVM_AS" "$TMPDIR/magic_test.dfasm" "$TMPDIR/magic_test.o" --object $TARGET_FLAGS >/dev/null 2>/dev/null || true
magic=$(head -c 4 "$TMPDIR/magic_test.o" 2>/dev/null | od -An -tx1 | tr -d ' \n')
if [ "$(uname -s)" = "Darwin" ]; then
    want_magic=cffaedfe
else
    want_magic=7f454c46
fi
if [ "$magic" = "$want_magic" ]; then
    echo "PASS: object_magic_bytes"
    PASS=$((PASS + 1))
else
    echo "FAIL: object_magic_bytes - got $magic, expected $want_magic"
    FAIL=$((FAIL + 1))
fi

# The entry symbol is defined in the object file: _main on macOS, _start
# on Linux and FreeBSD
TOTAL=$((TOTAL + 1))
if [ "$(uname -s)" = "Darwin" ]; then
    sym_type=$(nm -m "$TMPDIR/magic_test.o" 2>/dev/null | grep " _main$" | grep -o "external" || true)
else
    sym_type=$(nm "$TMPDIR/magic_test.o" 2>/dev/null | grep " T _start$" | sed 's/.*/external/' || true)
fi
if echo "$sym_type" | grep -q "external"; then
    echo "PASS: main_symbol_defined"
    PASS=$((PASS + 1))
else
    echo "FAIL: main_symbol_defined - the entry symbol is '$sym_type'"
    FAIL=$((FAIL + 1))
fi

# A call of a function that the file declares with extern fn is left to the
# linker in an object file, so that a program can be compiled file by
# file.  With ALANG_LINK=ld the two object files are linked and run too.
TOTAL=$((TOTAL + 1))
echo 'extern fn lib_add(a: i64, b: i64) (r: i64)
fn main() (r: i64) { println(lib_add(40, 2)) mut r = 0 }' > "$TMPDIR/two_main.al"
echo 'fn lib_add(a: i64, b: i64) (r: i64) { mut r = a + b }' > "$TMPDIR/two_lib.al"
two_result=""
for part in two_main two_lib; do
    compile_asm "$TMPDIR/$part.al" "$TMPDIR/$part.dfasm" "$TMPDIR/$part.log" \
        && "$DFVM_AS" "$TMPDIR/$part.dfasm" "$TMPDIR/$part.o" --object $TARGET_FLAGS >> "$TMPDIR/$part.log" 2>&1 \
        || two_result="$part.al does not become an object file"
done
if [ -z "$two_result" ] && ! nm "$TMPDIR/two_main.o" 2>/dev/null | grep -q " U _\{0,1\}dfvm\.lib_add$"; then
    two_result="dfvm.lib_add is not an undefined symbol of two_main.o"
fi
if [ -z "$two_result" ] && [ "${ALANG_LINK:-}" = "ld" ]; then
    if ! link_object "$TMPDIR/two_files" "$TMPDIR/two_main.o" "$TMPDIR/two_lib.o" > "$TMPDIR/two_files.link.log" 2>&1; then
        two_result="the linker does not accept the two object files"
    elif [ "$("$TMPDIR/two_files" 2>&1)" != "42" ]; then
        two_result="the linked program does not print 42"
    fi
fi
if [ -z "$two_result" ]; then
    echo "PASS: call_between_object_files"
    PASS=$((PASS + 1))
else
    echo "FAIL: call_between_object_files - $two_result"
    FAIL=$((FAIL + 1))
fi

echo "--- Executable Output (dfvm-as --exec, no linker) ---"
set +e
echo 'fn main() (r: i32) { println(42) mut r = 0 }' > "$TMPDIR/exec_test.al"

# exec_build SRC EXE: the compiler and the assembler, no linker
exec_build() {
    compile_asm "$1" "$2.dfasm" "$2.log" \
        && "$DFVM_AS" "$2.dfasm" "$2" --exec $TARGET_FLAGS >> "$2.log" 2>&1
}

# The assembler writes a runnable file: executable mode, correct output
TOTAL=$((TOTAL + 1))
exec_build "$TMPDIR/exec_test.al" "$TMPDIR/exec_a"
output=$("$TMPDIR/exec_a" 2>&1)
if [ -x "$TMPDIR/exec_a" ] && [ "$output" = "42" ]; then
    echo "PASS: exec_runs"
    PASS=$((PASS + 1))
else
    echo "FAIL: exec_runs - got '$output'"
    FAIL=$((FAIL + 1))
fi

# The ad-hoc code signature written by the assembler is valid (macOS)
if [ "$(uname -s)" = "Darwin" ]; then
    TOTAL=$((TOTAL + 1))
    if codesign --verify --strict "$TMPDIR/exec_a" > "$TMPDIR/exec_codesign.log" 2>&1; then
        echo "PASS: exec_signature_valid"
        PASS=$((PASS + 1))
    else
        echo "FAIL: exec_signature_valid - $(cat "$TMPDIR/exec_codesign.log")"
        FAIL=$((FAIL + 1))
    fi
fi

# The output depends only on the source, not on the output name
TOTAL=$((TOTAL + 1))
exec_build "$TMPDIR/exec_test.al" "$TMPDIR/exec_b"
if cmp -s "$TMPDIR/exec_a" "$TMPDIR/exec_b"; then
    echo "PASS: exec_deterministic"
    PASS=$((PASS + 1))
else
    echo "FAIL: exec_deterministic - two builds of one source differ"
    FAIL=$((FAIL + 1))
fi

# Rebuilding over a program that has already run still gives a runnable file
TOTAL=$((TOTAL + 1))
echo 'fn main() (r: i32) { println(43) mut r = 0 }' > "$TMPDIR/exec_test2.al"
exec_build "$TMPDIR/exec_test2.al" "$TMPDIR/exec_a"
output=$("$TMPDIR/exec_a" 2>&1)
if [ "$output" = "43" ]; then
    echo "PASS: exec_rebuild_in_place"
    PASS=$((PASS + 1))
else
    echo "FAIL: exec_rebuild_in_place - got '$output'"
    FAIL=$((FAIL + 1))
fi

# The names and the types of a program are checked before anything is
# written (parser.al, "Names and types").  type_error NAME STATEMENTS
# MESSAGE: the statements, on line 3 of a program, are an error.
echo ""
echo "--- Types: what does not fit ---"
type_error() {
    compile_fails "type_$1" "enum E { A, B(i64) } enum F { C, D } fn nothing() { }
fn takes(x: i64) (r: i64) { mut r = x } coro gen(n: i64) (r: stream<i64>) { yield n } fn main() (r: i64) {
$2
mut r = 0 }" "line 3: $3"
}
type_error number_too_large_for_u8 'let x: u8 = 256' \
    'this number does not fit in the type u8'
type_error number_too_large_for_i8 'let x: i8 = 128' \
    'this number does not fit in the type i8'
type_error negative_u64 'let x: u64 = 0 - 1' \
    'a u64 is never negative'
type_error float_to_int 'let x: i64 = 1.5' \
    'expected i64, and this is'
type_error float_var_to_int 'let f = 1.5 let x: i64 = f' \
    'expected i64, and this is f64'
type_error int_to_bool 'let b: bool = 1' \
    'expected bool, and this is'
type_error string_to_int 'let x: i64 = "a"' \
    'expected i64, and this is string'
type_error int_to_string 'let s: string = 5' \
    'expected string, and this is'
type_error float_to_string 'let s: string = 1.5' \
    'expected string, and this is'
type_error condition_int 'if 1 { }' \
    'expected bool, and this is'
type_error condition_while 'let n = 3 while n { }' \
    'expected bool, and this is i64'
type_error and_int 'let n = 3 if n > 1 && n { }' \
    'expected bool, and this is i64'
type_error not_string 'println(!"a")' \
    'expected'
type_error let_twice 'let a = 1 let a = 2' \
    'there is a variable of this name in this block already'
type_error let_around 'let a = 1 if a > 0 { let a = 2 }' \
    'there is a variable of this name around this block already'
type_error after_block 'if 1 > 0 { let a = 2 } println(a)' \
    'this variable was declared in a block that has ended'
type_error no_value 'let a = nothing()' \
    'this call gives no value'
type_error undefined 'println(zz)' \
    'undefined variable or function'
type_error float_shift 'let f = 1.5 println(f << 1)' \
    'floats have + - \* / and comparisons only'
type_error bool_plus 'println(true + 1)' \
    'expected i64, and this is bool'
type_error bool_equals_int 'println((1 < 2) == 1)' \
    'expected bool, and this is'
type_error u64_mixed 'let u: u64 = 5 let n = 0 - 3 println(u / n)' \
    'expected u64, and this is i64'
type_error u64_below_zero 'let u: u64 = 5 println(u > 0 - 1)' \
    'expected u64'
type_error string_order 'println("a" < "b")' \
    'two strings have == and != only'
type_error string_equals_int 'println("a" == 5)' \
    'expected string, and this is'
type_error enum_equals 'let e: E = A println(e == A)' \
    'the value of an enum is taken apart by match, not compared'
type_error negative_bool 'println(-true)' \
    'expected i64, and this is bool'
type_error string_element 'let s = "abc" println(s[0])' \
    'a string has no elements'
type_error string_field 'let s = "abc" println(s.n)' \
    'a value of type string has no fields'
type_error argument_type 'println(takes("a"))' \
    'expected i64, and this is string: takes'
type_error argument_count 'println(takes(1, 2))' \
    'wrong number of arguments: takes'
type_error coro_argument 'let c = __coro_create(gen, 1.5)' \
    'expected i64, and this is'
type_error coro_argument_count 'let c = __coro_create(gen, 1, 2)' \
    'wrong number of arguments for the function'
type_error call_fn_count 'println(__call_fn(takes))' \
    'wrong number of arguments for the function'
type_error bool_of_number 'println(bool(1))' \
    'a bool of a number is a comparison'
type_error convert_two 'println(i64(1, 2))' \
    'TYPE(x) takes one value'
type_error convert_string 'println(f64("a"))' \
    'expected f64, and this is string'
type_error println_enum 'let e: E = A println(e)' \
    'println writes numbers and strings, and this is E'
type_error println_function 'println(takes)' \
    'println writes numbers and strings, and this is fn(i64) (i64)'
type_error chan_value 'let c: chan<i64> = __chan_create(1) let e = __chan_send(c, "a")' \
    'expected i64, and this is string'
type_error match_other_enum 'let e: E = A match e { C => println(1), _ => println(2) }' \
    'expected E, and this is F'
type_error match_string 'let n = 1.5 match n { "a" => println(1), _ => println(2) }' \
    'expected f64, and this is string'
type_error payload_type 'let e: E = B("a")' \
    'expected i64, and this is string: B'
type_error str_len_number 'println(__str_len(1.5))' \
    'expected string, and this is'
compile_fails type_result "fn f() (r: i64) { mut r = \"a\" }
fn main() (r: i64) { mut r = f() }" "line 1: expected i64, and this is string"
compile_fails type_last_value "fn f() (r: string) { 1.5 }
fn main() (r: i64) { println(f()) mut r = 0 }" "line 1: expected string, and this is"
compile_fails type_return_value "fn f() (r: i64) { return \"a\" }
fn main() (r: i64) { mut r = f() }" "line 1: expected i64, and this is string"
compile_fails type_return_without_result "fn f() { return 1 }
fn main() (r: i64) { f() mut r = 0 }" "line 1: this function declares no result"
compile_fails type_unknown "fn main() (r: i64) { let x: i31 = 0 mut r = 0 }" \
    "line 1: there is no type of this name: i31"
compile_fails type_struct_field "struct P { x: i64 }
fn main() (r: i64) { let p: P = P { x: 1, y: 2 } mut r = 0 }" "line 2: the struct P has no such field: y"
compile_fails type_struct_value "struct P { x: i64 }
fn main() (r: i64) { let p: P = P { x: \"a\" } mut r = 0 }" "line 2: expected i64, and this is string: x"
compile_fails type_struct_read "struct P { x: i64 }
fn main() (r: i64) { let p: P = P { x: 1 } println(p.z) mut r = 0 }" "line 2: the struct P has no such field: z"
compile_fails type_struct_unknown "fn main() (r: i64) { let p = Q { x: 1 } mut r = 0 }" \
    "line 1: there is no struct of this name: Q"
compile_fails type_yield "coro g() (r: stream<i64>) { yield \"a\" }
fn main() (r: i64) { mut r = 0 }" "line 1: expected i64, and this is string"
compile_fails type_yield_port "coro g() (a: stream<i64>, b: stream<string>) { yield b <- 2.5 }
fn main() (r: i64) { mut r = 0 }" "line 1: expected string, and this is"

# A struct is a value like a number: it is copied as a whole, it is a
# parameter, a result, a field and an element, and it has an address when
# it lies in memory (parser.al, "Values of several words" and "Places").
echo ""
echo "--- Structs ---"
PT='struct Point { x: i64, y: i64 }
struct Rect { tl: Point, br: Point, name: string }
fn show(p: Point) { print(p.x) print(",") println(p.y) }
fn add(a: Point, b: Point) (r: Point) { Point { x: a.x + b.x, y: a.y + b.y } }
'
# a copy is a value of its own; its fields may be given in any order, and
# one that is not given is 0
compile_and_run "struct_copy" "$PT"'fn main() (r: i64) {
    let a = Point { y: 2, x: 1 }
    let b = a
    mut b.x = 10
    show(a)
    show(b)
    mut b = Point { x: b.y, y: b.x }
    show(b)
    let c: Point
    show(c)
    let d = Rect { br: a, name: "d" }
    show(d.tl)
    show(d.br)
    println(d.name)
    mut d.tl = d.br
    mut d.tl.x += 5
    show(d.tl)
    mut r = 0
}' "1,2 10,2 2,10 0,0 0,0 1,2 d 6,2"
compile_and_run "struct_parameters_and_results" "$PT"'fn mk(a: i64, b: i64) (r: Rect) {
    mut r.tl = Point { x: a, y: b }
    mut r.br.x = a * 10
    mut r.br.y = b * 10
    mut r.name = "rect"
}
fn area(r: Rect) (a: i64) { (r.br.x - r.tl.x) * (r.br.y - r.tl.y) }
fn turn(p: Point) (q: Point, n: i64) { mut q = Point { x: p.y, y: p.x } mut n = p.x + p.y }
fn early(n: i64) (r: Point) { if n > 5 { return Point { x: n, y: 1 } } mut r.y = 7 }
fn main() (r: i64) {
    show(add(add(Point { x: 1, y: 2 }, Point { x: 10, y: 20 }), Point { x: 100, y: 200 }))
    println(add(Point { x: 1 }, Point { x: 2 }).x)
    let q = mk(2, 3)
    show(q.br)
    println(area(q))
    println(area(mk(1, 1)))
    println(mk(4, 5).br.y)
    let (t, n) = turn(q.tl)
    show(t)
    println(n)
    show(early(9))
    show(early(1))
    mk(1, 2)
    mut r = 0
}' "111,222 3 20,30 486 81 50 3,2 5 9,1 0,7"
# 24 words: more than the registers of the arguments take
compile_and_run "struct_parameters_on_the_stack" 'struct Eight { a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64 }
fn sum(x: Eight) (r: i64) { x.a + x.b * 2 + x.c * 3 + x.d * 4 + x.e * 5 + x.f * 6 + x.g * 7 + x.h * 8 }
fn three(x: Eight, y: Eight, z: Eight) (r: i64) { sum(x) + sum(y) * 1000 + sum(z) * 1000000 }
fn step(x: Eight) (r: Eight) { mut r = x mut r.a = x.h mut r.h = x.a }
fn main() (r: i64) {
    let e = Eight { a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, g: 7, h: 8 }
    println(sum(e))
    println(three(e, step(e), step(step(e))))
    mut r = 0
}' "204 204155204"
compile_and_run "struct_conversions_of_fields" 'struct V { f: f64, s: f32, w: i32, b: bool, u: u8 }
fn main() (r: i64) {
    let n = 3
    let big = 1 << 40 | 300
    let v = V { f: n, s: 1.1, w: i32(big), b: n > 2, u: u8(big) }
    println(v.f)
    println(v.s)
    println(v.w)
    println(v.u)
    if v.b { println("yes") }
    mut v.f = n + 1
    println(v.f / 8)
    mut r = 0
}' "3.0 1.1 300 44 yes 0.5"
compile_and_run "struct_globals" "$PT"'let g_p: Point = Point { x: 3, y: -4 }
let g_r = Rect { tl: Point { y: 7, x: 6 }, br: Point { x: 1 } }
let g_q: Point
fn main() (r: i64) {
    show(g_p)
    show(g_r.tl)
    show(g_r.br)
    println(g_r.name == 0)
    mut g_p = add(g_p, g_r.tl)
    mut g_p.y += 5
    mut g_r.br = g_p
    show(g_r.br)
    show(g_q)
    mut r = 0
}' "3,-4 6,7 1,0 true 9,8 0,0"
# make(T), the fields behind an address, *p and &place
compile_and_run "struct_addresses" 'struct Point { x: i64, y: i64 }
struct Node { val: i64, next: *Node, at: Point }
fn push(head: *Node, v: i64) (r: *Node) { mut r = make(Node) mut r.val = v mut r.next = head }
fn bump(p: *Point) { mut p.x += 1 }
fn main() (r: i64) {
    let list: *Node = 0
    for i in 1..5 { mut list = push(list, i * i) }
    let n = list
    let sum = 0
    while n != 0 { mut sum = sum * 100 + n.val mut n = n.next }
    println(sum)
    mut list.next.at.y = 77
    println(list.next.at.y + list.next.next.val)
    let p = &list.next.at
    bump(p)
    bump(p)
    mut *p = Point { x: p.y, y: p.x }
    println(list.next.at.x)
    println((*p).y)
    let y = &p.y
    mut *y += 100
    println(*y + p.y)
    let copy = *p
    mut p.x = 0
    println(copy.x)
    println(__size_of(Node))
    mut r = 0
}' "16090401 81 77 2 204 77 32"
compile_and_run "addresses_of_numbers" 'struct S { f: f32, w: i32, b: u8 }
fn main() (r: i64) {
    let big = 1 << 40 | 258
    let a = make(i32)
    mut *a = big
    println(*a)
    let bytes = make([u8], 4)
    let b = &bytes[1]
    mut *b = big
    mut b[1] = 7
    println(bytes[0] * 100 + bytes[1] * 10 + bytes[2])
    let f = make(f32)
    mut *f = 0.1
    println(*f)
    println(__size_of(u16) + __size_of(S) * 100 + __size_of([i64]) * 10000)
    mut r = 0
}' "258 27 0.1 162402"
# a line that begins with * or & is a statement of its own
compile_and_run "address_at_the_start_of_a_line" 'struct P { x: i64 }
fn get(p: *P) (r: P) {
    let n = 2
    *p
}
fn main() (r: i64) {
    let p = make(P)
    mut p.x = 5
    println(get(p).x)
    println((2
        * 3))
    mut r = 0
}' "5 6"
compile_and_run "slices_of_structs" "$PT"'fn sum(xs: [Point]) (r: i64) { for p in xs { mut r += p.x * p.y } }
fn main() (r: i64) {
    let ps = make([Point], 4)
    for i in 0..4 { mut ps[i] = Point { x: i, y: i + 1 } }
    mut ps[2].y = 50
    println(sum(ps))
    println(sum(ps[1..3]))
    let e = &ps[3]
    mut e.x = 1000
    show(ps[3])
    println(ps[ps[1].x].y)
    let rs = make([Rect], 2)
    mut rs[1].br.y = 9
    mut rs[1].tl = ps[2]
    mut rs[0] = rs[1]
    println(rs[0].tl.y + rs[0].br.y)
    println(rs[0].name == 0)
    mut r = 0
}' "114 102 1000,4 2 59 true"
compile_and_run "slices_of_slices_and_strings" 'fn main() (r: i64) {
    let names = make([string], 2)
    mut names[0] = "zero"
    mut names[1] = "one"
    for s in names { println(s) }
    let grid = make([[i64]], 3)
    for i in 0..3 { mut grid[i] = make([i64], i + 1) }
    mut grid[2][1] = 8
    println(grid[2][1] + grid[1].len)
    for row in grid { print(row.len) }
    let cut = grid[1..3]
    println(cut[1][1..3][0])
    mut r = 0
}' "zero one 10 123 8"
compile_fails "slice_of_structs_bounds" "$PT"'fn main() (r: i64) { let ps = make([Point], 2) mut ps[1].z = 1 mut r = 0 }' \
    "line 5: the struct Point has no such field: z"
compile_and_run "struct_closures" "$PT"'fn each(f: fn(i64) (i64), n: i64) (r: i64) { mut r = f(n) }
fn main() (r: i64) {
    let a = Point { x: 1, y: 2 }
    let d = Rect { br: a, name: "box" }
    let f = |k: i64| d.br.y * k + a.x
    mut a.x = 1000
    println(f(3))
    println(each(f, 4))
    let h = |p: Point| (o: Point) { mut o = add(p, d.br) }
    show(h(Point { x: 5, y: 5 }))
    let g = |p: Point| add(p, p)
    show(g(d.br))
    println(g(a).x)
    mut r = 0
}' "7 9 6,7 2,4 2000"
compile_and_run "struct_in_enum_match_and_if" "$PT"'enum Shape { Dot(Point), Box(Rect), Line([i64]), Nothing }
fn size(s: Shape) (r: i64) {
    match s {
        Dot(p) => p.x + p.y
        Box(b) => b.br.x - b.tl.x
        Line(xs) => xs.len
        Nothing => -1
    }
}
fn main() (r: i64) {
    let a = Point { x: 1, y: 2 }
    println(size(Dot(a)))
    println(size(Box(Rect { tl: a, br: Point { x: 30 } })))
    println(size(Line(make([i64], 5))))
    println(size(Nothing))
    let c = if a.x == 1 { Point { x: 8, y: 9 } } else { a }
    show(c)
    let m = match a.y { 1 => a, 2 => Point { x: a.y, y: 0 }, _ => Point { x: 0 } }
    show(m)
    mut r = 0
}' "3 29 5 -1 8,9 2,0"
compile_and_run "struct_route" "$PT"'fn left(p: Point) (r: i64) { p.x }
fn right(p: Point) (r: i64) { p.y * 100 }
route side { p if p.x < 0 => left, q if q.y > 5 => right, _ => left }
fn main() (r: i64) {
    println(side(Point { x: -3, y: 9 }))
    println(side(Point { x: 3, y: 9 }))
    println(side(Point { x: 3, y: 2 }))
    mut r = 0
}' "-3 900 3"
# e? takes a Result apart: the value that Ok holds, or the function
# returns e at once when it is Err.  The Result is the enum whose variants
# are Ok and Err; its type parameters are erased, so a value is one word.
compile_and_run "try_result" 'fn digit(s: string) (r: Result) {
    if __str_len(s) != 1 { return Err("not one character") }
    let c = __byte_load(s, 0)
    if c < 48 || c > 57 { return Err(__str_cat("not a digit: ", s)) }
    Ok(c - 48)
}
fn sum3(a: i64, b: i64, c: i64) (r: i64) { a * 100 + b * 10 + c }
fn number(a: string, b: string) (r: Result) {
    let x: i64 = digit(a)?
    Ok(sum3(x, digit(b)?, digit(a)? + digit(b)?))
}
fn twice(s: string) (r: Result) {
    let first = digit(s)
    Ok(first? * 2)
}
fn show(r: Result) {
    match r {
        Ok(v) => println(v),
        Err(e) => { let text: string = e
                    println(text) }
    }
}
fn main() (r: i64) {
    show(number("3", "4"))
    show(number("3", "x"))
    show(number("", "4"))
    show(twice("8"))
    mut r = 0
}' "347 not a digit: x not one character 16"

# A value of several words (a struct, a slice) in Ok, its fields and
# elements right after the ?, and a ? in a closure whose result is the
# Result.
compile_and_run "try_struct_and_closure" "$PT"'fn at(x: i64, y: i64) (r: Result<Point, string>) {
    if x < 0 { return Err("x < 0") }
    Ok(Point { x: x, y: y })
}
fn moved(x: i64) (r: Result<Point, string>) {
    let p = at(x, 7)?
    let q: Point = at(x + 1, 8)?
    Ok(Point { x: p.x + q.x, y: at(x, 9)?.y + p.y })
}
fn out(r: Result<Point, string>) {
    match r {
        Ok(p) => show(p),
        Err(e) => println(e),
    }
}
fn main() (r: i64) {
    out(moved(1))
    out(moved(-1))
    let f = |x: i64| (o: Result<Point, string>) { let p = at(x, x)? mut o = Ok(Point { x: p.y * 2 }) }
    out(f(21))
    out(f(-3))
    mut r = 0
}' "3,16 x<0 42,0 x<0"
compile_and_run "try_slice" 'fn squares(n: i64) (r: Result<[i64], i64>) {
    if n > 100 { return Err(n) }
    let s = make([i64], n)
    for i in 0..n { mut s[i] = i * i }
    Ok(s)
}
fn total(n: i64) (r: Result<[i64], i64>) {
    let t = make([i64], 1)
    for v in squares(n)? { mut t[0] += v }
    mut t[0] += squares(n)?[n - 1] * 100 + squares(n)?.len * 1000
    Ok(t)
}
fn main() (r: i64) {
    match total(4) { Ok(s) => println(s[0]), Err(e) => println(e) }
    match total(200) { Ok(s) => println(s[0]), Err(e) => println(0 - e) }
    mut r = 0
}' "4914 -200"

# An Ok without a value: e? is a statement.  A ? in a region gives the
# memory of the region back before it returns.
compile_and_run "try_as_statement" 'fn check(n: i64) (r: Result<bool, string>) {
    if n % 2 == 1 { return Err(__str_cat("odd: ", __str_fmt_int(n))) }
    Ok(true)
}
fn all_even(a: i64, b: i64) (r: Result<bool, string>) {
    check(a)?
    region {
        let s = __str_cat("even ", __str_fmt_int(a))
        check(b)?
        println(s)
    }
    Ok(true)
}
fn show(r: Result<bool, string>) { match r { Ok(_) => println("ok"), Err(e) => println(e) } }
fn main() (r: i64) {
    show(all_even(2, 4))
    show(all_even(3, 4))
    show(all_even(2, 5))
    mut r = 0
}' "even2 ok odd:3 odd:5"

# ? in conditions, loops, branches that give a value, and around ?.
compile_and_run "try_in_statements" 'fn half(n: i64) (r: Result<i64, i64>) {
    if n % 2 != 0 { return Err(n) }
    Ok(n / 2)
}
fn walk(n: i64) (r: Result<i64, i64>) {
    let c: i64 = if n > 10 { half(n)? } else { 0 }
    let m = match half(n)? { 1 => "one", 2 => "two", _ => "more" }
    println(m)
    let s = 0
    for i in 0..half(n)? { mut s += half(i * 2)? }
    while s > half(n)? { mut s -= 1 }
    if half(half(n)?)? > 2 { mut s += 1000 }
    Ok(c + s)
}
fn show(r: Result<i64, i64>) { match r { Ok(v) => println(v), Err(e) => println(0 - e) } }
fn main() (r: i64) {
    show(walk(12))
    show(walk(4))
    show(walk(6))
    show(walk(5))
    mut r = 0
}' "more 1012 two 1 more -3 -5"
compile_fails "try_needs_a_result" 'enum Shape { Circle(i64), Square }
fn f(s: Shape) (r: Shape) { let x = s? mut r = s }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: ? takes a Result or an Option (the enums Result<T, E> and Option<T> of the prelude); this is: Shape"
compile_fails "prelude_result_declared" 'enum Result { Ok(i64), Err(string), Pending }
fn f(n: i64) (r: Result) { Ok(n) }
fn g(n: i64) (r: Result) { let x = f(n)? mut r = f(x) }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: every program has enum Result<T, E> { Ok(T), Err(E) } (the prelude), so it declares no enum of this name: leave this one out, and write the types where it is used, as in: Result<i64, string>"
compile_fails "try_in_function_of_other_result" 'fn f(n: i64) (r: Result<i64, string>) { Ok(n) }
fn g(n: i64) (r: i64) { let x = f(n)? mut r = x }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: ? returns the Err as the result of the function, so its result is Result<i64,string>, not i64"
compile_fails "try_in_function_without_result" 'fn f(n: i64) (r: Result<i64, string>) { Ok(n) }
fn g(n: i64) { let x = f(n)? println(x) }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: ? returns the Err as the result of the function, which declares none; give it the result (r: Result<i64,string>)"
compile_fails "try_in_function_of_several_results" 'fn f(n: i64) (r: Result<i64, string>) { Ok(n) }
fn g(n: i64) (a: Result<i64, string>, b: i64) { let x = f(n)? mut b = x }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: ? returns the Err as the one result of the function, and this function gives several"
compile_fails "try_in_main" 'fn f(n: i64) (r: Result<i64, string>) { Ok(n) }
fn main() (r: i64) { let x = f(1)? mut r = x }' \
    "line 2: ? cannot return from main"
compile_fails "try_in_coroutine" 'fn f(n: i64) (r: Result<i64, string>) { Ok(n) }
coro c(n: i64) (out: stream<i64>) { yield f(n)? }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: ? returns from a function, and a coroutine yields its values"
compile_fails "try_in_kernel" 'fn f(n: i64) (r: Result<i64, i64>) { Ok(n) }
kernel fn k(n: i64) (r: Result<i64, i64>) { let x = f(n)? mut r = f(x) }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: a kernel fn has no ?"
compile_fails "try_option_in_function_of_result" 'fn f(n: i64) (r: Option<i64>) { Some(n) }
fn g(n: i64) (r: Result<i64, string>) { println(f(n)?) mut r = Ok(0) }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: ? returns None as the result of the function, so its result is an Option, not Result<i64,string>; ok_or(o, e)? gives the Err e in place of None"
compile_fails "try_value_of_a_region" 'fn g(n: i64) (r: Result<bool, string>) {
    region {
        let e: Result<bool, string> = Err(__str_cat("a", "b"))
        e?
    }
    mut r = Ok(true)
}
fn main() (r: i64) { mut r = 0 }' \
    "line 4: this value may be memory of the region around it, which goes back at the end of the region, so ? cannot return it from the function"
compile_fails "try_of_a_value_without_type" 'fn f(n: i64) (r: i64) { mut r = n }
fn g(h: i64) (r: i64) { let x = __call_fn(h, 1)? mut r = x }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: ? takes a value whose type is a Result or an Option; give it the type first (let v: Result<i64, string> = ...)"

# A Result that nothing looks at is an error, since its Err would be lost;
# let _ = drops one on purpose, and one at the end of a function is its
# result.
compile_fails "result_dropped" 'fn parse(c: i64) (r: Result<i64, string>) { if c < 0 { return Err("neg") } Ok(c) }
fn main() (r: i64) {
    parse(-1)
    mut r = 0
}' "line 3: nothing looks at the Result of this call, so an Err would be lost: take it apart with ? or match, or drop it with let _ ="
compile_fails "result_dropped_in_loop" 'fn check(c: i64) (r: Result) { if c < 0 { return Err(c) } Ok(c) }
fn main() (r: i64) {
    for i in 0..3 {
        check(i)
    }
    mut r = 0
}' "line 4: nothing looks at the Result of this call"
compile_and_run "result_dropped_on_purpose" 'fn parse(c: i64) (r: Result<i64, string>) { if c < 0 { return Err("neg") } Ok(c) }
fn twice(c: i64) (r: Result<i64, string>) {
    parse(c * 2)
}
fn main() (r: i64) {
    let _ = parse(-1)
    match twice(4) {
        Ok(v) => println(v),
        Err(e) => println(e)
    }
    mut r = 0
}' "8"

# The prelude: every program has Option<T> and Result<T, E>, and
# unwrap_or, ok_or, map_err, is_some, is_none, is_ok and is_err, without
# an import.
compile_and_run "prelude_option_result" 'fn find(s: [i64], x: i64) (r: Option<i64>) {
    for i in 0..s.len {
        if s[i] == x { return Some(i) }
    }
    None
}
fn digit(c: i64) (r: Result<i64, string>) {
    if c < 48 || c > 57 { return Err("not a digit") }
    Ok(c - 48)
}
fn main() (r: i64) {
    let xs = [5, 7, 9]
    println(unwrap_or(find(xs, 7), -1))
    println(unwrap_or(find(xs, 8), -1))
    println(is_some(find(xs, 9)))
    println(is_none(find(xs, 9)))
    match ok_or(find(xs, 4), "missing") {
        Ok(v) => println(v),
        Err(e) => println(e),
    }
    match map_err(digit(120), |e: string| str_len(e)) {
        Ok(v) => println(v),
        Err(n) => println(n + 100),
    }
    println(is_ok(digit(51)))
    println(is_err(digit(51)))
    let o: Option<string> = None
    println(unwrap_or(o, "nothing"))
    mut r = 0
}' "1 -1 true false missing 111 true false nothing"

# ? on an Option: what Some holds, or the function returns None, also
# as another copy of Option; ok_or(o, e)? in a function of a Result.
compile_and_run "try_option" 'struct Pair { a: i64, b: f64 }
fn find(s: [i64], x: i64) (r: Option<i64>) {
    for i in 0..s.len {
        if s[i] == x { return Some(i) }
    }
    None
}
fn pair_at(s: [i64], x: i64, y: i64) (r: Option<Pair>) {
    let i = find(s, x)?
    let j: i64 = find(s, y)?
    Some(Pair { a: i * 10 + j, b: 0.5 })
}
fn name_at(s: [i64], x: i64) (r: Option<string>) {
    find(s, x)?
    Some("found")
}
fn need(s: [i64], x: i64) (r: Result<i64, string>) {
    let i = ok_or(find(s, x), "not there")?
    Ok(i)
}
fn main() (r: i64) {
    let xs = [5, 7, 9]
    match pair_at(xs, 7, 9) {
        Some(p) => println(p.a),
        None => println("none"),
    }
    match pair_at(xs, 7, 4) {
        Some(p) => println(p.a),
        None => println("none"),
    }
    println(unwrap_or(name_at(xs, 9), "no"))
    println(unwrap_or(name_at(xs, 1), "no"))
    match need(xs, 2) {
        Ok(v) => println(v),
        Err(e) => println(e),
    }
    mut r = 0
}' "12 none found no not there"

# ? in a generic function, on a Result of its type parameter
compile_and_run "try_in_generic_function" 'fn first<T>(s: [T]) (r: Result<T, string>) {
    if s.len == 0 { return Err("empty") }
    Ok(s[0])
}
fn twice<T: Numeric>(s: [T]) (r: Result<T, string>) {
    let v: T = first(s)?
    Ok(v + v)
}
fn head<T>(s: [T]) (r: Option<T>) {
    if s.len == 0 { return None }
    Some(s[0])
}
fn second<T>(s: [T]) (r: Option<T>) {
    head(s)?
    if s.len < 2 { return None }
    Some(s[1])
}
fn main() (r: i64) {
    match twice([1, 2]) {
        Ok(v) => println(v),
        Err(m) => println(m),
    }
    let none: [f64] = make([f64], 0)
    match twice(none) {
        Ok(v) => println(v),
        Err(m) => println(m),
    }
    println(unwrap_or(second(["a", "b"]), "-"))
    println(unwrap_or(second(["a"]), "-"))
    mut r = 0
}' "2 empty b -"

# A function of the program with the name of one of the prelude comes
# first; a function value in a variable is called before a function of
# its name.
compile_and_run "prelude_function_of_the_program" 'fn unwrap_or(a: i64, b: i64) (r: i64) { a * 10 + b }
fn f(x: i64) (r: i64) { x + 100 }
fn apply(f: fn(i64) (i64), x: i64) (r: i64) { f(x) }
fn bad() (r: Result<i64, string>) { Err("e") }
fn main() (r: i64) {
    println(unwrap_or(4, 2))
    println(apply(|v: i64| v * 2, 5))
    println(f(1))
    match map_err(bad(), |s: string| str_len(s) + 40) {
        Ok(v) => println(v),
        Err(n) => println(n),
    }
    mut r = 0
}' "42 10 101 41"
compile_fails "prelude_option_declared" 'enum Option { Some(i64), None }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: every program has enum Option<T> { Some(T), None } (the prelude), so it declares no enum of this name: leave this one out, and write the types where it is used, as in: Option<i64>"
compile_fails "prelude_variant_declared" 'enum Status { Ok, Failed }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: every program has enum Result<T, E> { Ok(T), Err(E) } (the prelude), whose variants are names of their own: give this variant another name: Ok"
compile_fails "prelude_struct_declared" 'struct Result { ok: i64 }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: every program has enum Result<T, E> { Ok(T), Err(E) } (the prelude), so a struct needs another name: Result"
compile_fails "try_option_in_function_without_result" 'fn f(n: i64) (r: Option<i64>) { Some(n) }
fn g(n: i64) { let x = f(n)? println(x) }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: ? returns None as the result of the function, which declares none; give it the result (r: Option<i64>)"
compile_fails "try_result_in_function_of_option" 'fn f(n: i64) (r: Result<i64, string>) { Ok(n) }
fn g(n: i64) (r: Option<i64>) { let x = f(n)? mut r = Some(x) }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: ? returns the Err as the result of the function, so its result is Result<i64,string>, not Option<i64>"

# a program that has a function make of its own calls that one
compile_and_run "own_function_make" 'fn make(n: i64) (r: i64) { mut r = n + 1 }
fn main() (r: i64) { let n = 4 println(make(n)) println(make([i64], n).len) mut r = 0 }' "54"

# A result of more than 8 words goes through the heap, also one that a
# closure gives and one that nobody uses.
compile_and_run "struct_result_of_many_words" "$PT"'struct Big { a: Point, b: Point, c: Point, d: Point, e: i64, name: string }
fn big(n: i64) (r: Big) { mut r.a.x = n mut r.e = n * 2 mut r.d = Point { x: n, y: n + 1 } mut r.name = "big" }
fn same(b: Big) (r: Big) { if b.e > 100 { return b } big(b.e) }
fn main() (r: i64) {
    let b = big(5)
    println(b.e)
    show(b.d)
    println(b.name)
    println(big(7).d.y)
    big(8)
    println(same(b).e)
    println(same(big(51)).e)
    let g = |n: i64| big(n + 1)
    show(g(1).d)
    show(__call_fn(g, 2).d)
    let k = big
    show(k(9).d)
    let first = i64(make(Point))
    for i in 0..1000 { let c = big(i) big(i) }
    println(i64(make(Point)) - first)
    mut r = 0
}' "10 5,6 big 8 20 102 2,3 3,4 9,10 16"
# Structs and slices go through channels and out of coroutines as copies on
# the heap, which the receiver gives back.
compile_and_run "struct_channels" "$PT"'coro produce(out: chan<Point>, from: Point, n: i64) {
    for i in 0..n { __chan_send_b(out, Point { x: from.x + i, y: from.y }) }
    __chan_close(out)
}
coro consume(from: chan<Point>, out: chan<[i64]>) {
    let s = Point { x: 0 }
    for p in from { mut s = add(s, p) }
    let xs = make([i64], 2)
    mut xs[0] = s.x
    mut xs[1] = s.y
    __chan_send_b(out, xs)
    __chan_close(out)
}
coro last(from: chan<[i64]>) { for xs in from { println(xs.len) println(xs[0] + xs[1]) } }
fn main() (r: i64) {
    let c: chan<Point> = __chan_create(2)
    println(__chan_send(c, Point { x: 1, y: 2 }))
    println(__chan_send(c, Point { x: 3, y: 4 }))
    println(__chan_send(c, Point { x: 5, y: 6 }))
    let p = __chan_recv(c)
    show(p)
    println(__chan_recv(c).x)
    show(__chan_recv(c))
    __chan_send(c, p)
    __chan_recv(c)
    __chan_close(c)
    println(__chan_send(c, p))
    let q = __sched_create()
    let c1: chan<Point> = __chan_create(3)
    let c2: chan<[i64]> = __chan_create(3)
    __sched_spawn(q, __coro_create(produce, c1, Point { x: 10, y: 1 }, 1000))
    __sched_spawn(q, __coro_create(consume, c1, c2))
    __sched_spawn(q, __coro_create(last, c2))
    __sched_set_workers(q, 3)
    __sched_run(q)
    mut r = 0
}' "1 1 0 1,2 3 0,0 -1 2 510500"
compile_and_run "struct_yield" "$PT"'coro points(n: i64, by: Point) (r: stream<Point>) {
    for i in 0..n { yield Point { x: i * by.x, y: i * by.y } }
}
coro split(n: i64) (a: stream<Point>, b: stream<i64>) {
    yield a <- Point { x: n, y: 0 }
    yield b <- n
}
fn main() (r: i64) {
    let co = __coro_create(points, 3, Point { x: 2, y: 5 })
    let go = true
    while go {
        let q: *Point = __coro_resume(co)
        if __coro_done(co) != 0 { mut go = false } else { show(*q) free(q) }
    }
    let s = __coro_create(split, 8)
    let a: *Point = __coro_resume(s)
    show(*a)
    println(__coro_port(s))
    println(__coro_resume(s))
    mut r = 0
}' "0,0 2,5 4,10 8,0 0 8"
# make and free: a piece is used again and is 0 again; nothing happens for
# the address 0; pieces of 16 bytes to more than 32768, from many threads
compile_and_run "heap_make_and_free" 'struct P { x: i64, y: i64 }
fn main() (r: i64) {
    let a = make(P)
    mut a.y = 9
    let was = i64(a)
    free(a)
    let b = make(P)
    println(i64(b) == was)
    println(b.y)
    let z: *P = 0
    free(z)
    let bad = 0
    let size = 1
    while size < 200000 {
        let p: i64 = __heap_alloc(size)
        if p % 16 != 0 { mut bad += 1 }
        let words = (size + 7) / 8
        for i in 0..words { if p[i] != 0 { mut bad += 1 } mut p[i] = -1 }
        if size % 3 != 0 { __heap_free(p, size) }
        mut size += size / 5 + 1
    }
    println(bad)
    mut r = 0
}' "true 0 0"
compile_and_run "heap_from_many_threads" 'struct Node { next: *Node, v: i64, w: i64 }
fn work(start: i64, end: i64, out: i64) (r: i64) {
    let keep: *Node = 0
    let sum = 0
    for i in start..end {
        let n = make(Node)
        if n.v != 0 || n.w != 0 { __atomic_add(out + 8, 1) }
        mut *n = Node { next: keep, v: i, w: -i }
        mut keep = n
        if i % 4 == 3 {
            while keep != 0 {
                let k = keep
                mut keep = k.next
                mut sum += k.v
                if k.v + k.w != 0 { __atomic_add(out + 8, 1) }
                free(k)
            }
        }
    }
    while keep != 0 { mut sum += keep.v mut keep = keep.next }
    __atomic_add(out, sum)
    mut r = 0
}
fn main() (r: i64) {
    let out = __malloc(16)
    __par_for(400000, work, out)
    println(__atomic_load(out))
    println(__atomic_load(out + 8))
    mut r = 0
}' "79999800000 0"
# __malloc and __release: up to 32768 bytes a piece of the heap at a
# multiple of 16, all 0, used again after __release with the same size;
# larger ones and __os_alloc are pages; a joined string, the text of a
# number and a slice of make([T], n) are pieces that __release and free
# take back
compile_and_run "heap_malloc_and_release" 'struct P { x: i64, y: i64 }
fn try(size: i64) (bad: i64) {
    let p = __malloc(size)
    if p % 16 != 0 || size > 32768 && p % 4096 != 0 { mut bad += 1 }
    for i in 0..size { if __byte_load(p, i) != 0 { mut bad += 1 } __byte_store(p, i, 255) }
    if __release(p, size) != 0 { mut bad += 1 }
    let q = __malloc(size)
    if size <= 32768 && q != p { mut bad += 1 }
    for i in 0..size { if __byte_load(q, i) != 0 { mut bad += 1 } }
    __release(q, size)
}
fn main() (r: i64) {
    let bad = try(1) + try(8) + try(16) + try(17) + try(100) + try(4096)
    mut bad += try(5000) + try(32768) + try(32769) + try(100000)
    println(bad)
    let page = __os_alloc(100)
    println(page % 4096)
    println(__os_release(page, 100))
    println(__release(1, 4096) < 0)
    let s = __str_cat("ab", "cd")
    let a = i64(s)
    __release(s, __str_len(s) + 1)
    let t = __str_cat("wx", "yz")
    println(i64(t) == a)
    println(t)
    let n = __str_fmt_int(-42)
    println(i64(n) % 16)
    __release(n, __str_len(n) + 1)
    let xs = make([i64], 4)
    let was = i64(xs.ptr)
    mut xs[3] = 7
    free(xs)
    let ys = make([i64], 4)
    println(i64(ys.ptr) == was)
    println(ys[3])
    let none = make([P], 0)
    println(none.len)
    free(none)
    free(ys)
    mut r = 0
}' "0 0 0 true true wxyz 0 true 0 0"
# the lists of the workers of a scheduler: pieces of every size up to 4096
# bytes and more, from coroutines on four workers, are 0 and are not
# handed out twice
compile_and_run "heap_lists_of_workers" 'coro work(k: i64, out: i64) {
    let keep = make([i64], 64)
    let size = make([i64], 64)
    let bad = 0
    for i in 0..20000 {
        let j = (i * 7 + k) % 64
        if keep[j] != 0 {
            for w in 0..size[j] / 8 { if __mem_load(keep[j] + w * 8) != k * 100000 + j { mut bad += 1 } }
            __release(keep[j], size[j])
        }
        let n = (i * 37 + k * 11) % 4200 + 8
        let p = __malloc(n)
        for w in 0..n / 8 {
            if __mem_load(p + w * 8) != 0 { mut bad += 1 }
            __mem_store(p + w * 8, k * 100000 + j)
        }
        mut keep[j] = p
        mut size[j] = n
    }
    for j in 0..64 { if keep[j] != 0 { __release(keep[j], size[j]) } }
    __atomic_add(out, bad)
}
fn main() (r: i64) {
    let out = __malloc(8)
    let q = __sched_create()
    __sched_set_workers(q, 4)
    for k in 1..9 { __sched_spawn(q, __coro_create(work, k, out)) }
    __sched_run(q)
    println(__atomic_load(out))
    let bad = 0
    for size in 1..300 {
        let p = __malloc(size * 13)
        for i in 0..size * 13 { if __byte_load(p, i) != 0 { mut bad += 1 } }
    }
    println(bad)
    mut r = 0
}' "0 0"

# region { }: make, make([T], n) and the builtins of strings in the block
# take an arena, which goes back at its end, at return, break and
# continue; numbers leave it
compile_and_run "region_works" 'struct Node { val: i64, name: string, next: *Node }
fn list_sum(n: i64) (r: i64) {
    mut r = 0
    region {
        let head = make(Node)
        for i in 1..n {
            let nd = make(Node)
            mut nd.val = i
            mut nd.name = __str_fmt_int(i)
            mut nd.next = head.next
            mut head.next = nd
        }
        let p = head.next
        while p != 0 {
            mut r = r + p.val + __str_len(p.name)
            mut p = p.next
        }
    }
}
fn first_long(n: i64, len: i64) (r: i64) {
    mut r = -1
    for i in 0..n {
        region {
            let s = __str_cat("x", __str_fmt_int(i * 7))
            if __str_len(s) < len { continue }
            mut r = i
            return r
        }
    }
}
fn count_until(stop: i64) (r: i64) {
    mut r = 0
    let i = 0
    while i < 1000000 {
        region {
            region {
                if __str_eq(__str_fmt_int(i), __str_fmt_int(stop)) == 1 { break }
            }
            mut r += 1
        }
        mut i += 1
    }
}
coro digits(n: i64) (r: i64) {
    for i in 0..n {
        region { yield __str_len(__str_fmt_int(i * 11)) }
    }
}
fn main() (r: i64) {
    println(list_sum(1000))
    println(first_long(1000, 5))
    println(count_until(777))
    let c = __coro_create(digits, 20)
    let total = 0
    while __coro_done(c) == 0 {
        let v = __coro_resume(c)
        if __coro_done(c) == 0 { mut total += v }
    }
    println(total)
    region {
        let pre = __str_cat("n", "=")
        let f = |x: i64| __str_len(pre) + x
        println(f(40))
        let words = make([string], 3)
        mut words[0] = __str_fmt_int(1)
        mut words[1] = __str_cat(words[0], "2")
        mut words[2] = __str_cat(words[1], "3")
        println(words[2])
        println(__str_fmt_f64(2.5))
    }
    mut r = 0
}' "502389 143 777 49 42 123 2.5"
# the arena of a region in a loop is the same memory each time; its pieces
# are 0, and a large region (chunks of more and more bytes, a piece of its
# own above 16 KiB) keeps what is written in it
compile_and_run "region_memory" 'fn main() (r: i64) {
    let first = 0
    let moved = 0
    for i in 0..100000 {
        region {
            let xs = make([i64], 4)
            if i == 0 { mut first = i64(xs.ptr) }
            if i64(xs.ptr) != first { mut moved += 1 }
            let s = __str_cat("item ", __str_fmt_int(i))
            mut xs[0] = __str_len(s)
        }
    }
    println(moved)
    let bad = 0
    region {
        let at = make([i64], 400)
        let len = make([i64], 400)
        for k in 0..400 {
            let n = (k * 37) % 3000 + 1
            if k == 200 { mut n = 40000 }
            let p = make([u8], n)
            for j in 0..n { if p[j] != 0 { mut bad += 1 } }
            for j in 0..n { mut p[j] = u8(k % 256) }
            mut at[k] = i64(p.ptr)
            mut len[k] = n
        }
        for k in 0..400 {
            for j in 0..len[k] { if __byte_load(at[k], j) != k % 256 { mut bad += 1 } }
        }
    }
    println(bad)
    mut r = 0
}' "0 0"
# region_error NAME BODY MESSAGE: the body of main, from line 3, keeps
# memory of a region beyond its end
region_error() {
    compile_fails "region_$1" "struct Node { name: string, next: *Node }
fn main() (r: i64) {
$2
mut r = 0 }" "$3"
}
region_error outer_variable 'let keep = ""
region { let s = __str_fmt_int(42) mut keep = s }' 'line 4: this value may be memory of the region around it, which goes back at the end of the region, so it cannot go into a variable from outside the region'
region_error outer_memory 'let head = make(Node)
region { let n = make(Node) mut n.name = __str_fmt_int(1) mut head.next = n }' 'line 4: this value may be memory of the region around it, which goes back at the end of the region, so it can go only into memory that a make of the region gave'
region_error outer_slice 'let names = make([string], 4)
region { mut names[0] = __str_cat("a", "b") }' 'line 4: .*so it can go only into memory that a make of the region gave'
region_error changed_address 'region { let n = make(Node) mut n = make(Node) mut n.name = __str_fmt_int(1) }' 'line 3: .*so it can go only into memory that a make of the region gave'
region_error channel 'let c: chan<string> = __chan_create(4)
region { let s = __str_fmt_int(7) __chan_send(c, s) }' 'line 4: .*so it cannot go to another coroutine or thread'
region_error thread 'region { let s = __str_fmt_int(5) let t = __thread_spawn(|x: string| println(x), s) }' 'line 3: .*so it cannot go to another coroutine or thread'
region_error free 'region { let xs = make([i64], 4) free(xs) }' 'line 3: free cannot give back what may be memory of a region: it goes back at the end of the region'
region_error closure 'let f = || "x"
region { let t = __str_fmt_int(5) mut f = || t }' 'line 4: .*so it cannot go into a variable from outside the region'
region_error through_call 'let keep = ""
region { let s = __str_fmt_int(5) mut keep = __str_cat(s, "") }' 'line 4: .*so it cannot go into a variable from outside the region'
compile_fails "region_result" 'fn name(i: i64) (r: string) {
    region { mut r = __str_cat("n", __str_fmt_int(i)) }
}
fn main() (r: i64) { println(name(3)) mut r = 0 }' 'line 2: this value may be memory of the region around it, which goes back at the end of the region, so it cannot be the result of the function'
compile_fails "region_return" 'fn name(i: i64) (r: string) {
    region { let s = __str_fmt_int(i)
        return s }
    mut r = ""
}
fn main() (r: i64) { println(name(3)) mut r = 0 }' 'line 3: this value may be memory of the region around it, which goes back at the end of the region, so it cannot leave the function'
compile_fails "region_yield" 'coro gen() (r: string) {
    region { yield __str_fmt_int(1) }
}
fn main() (r: i64) { mut r = 0 }' 'line 2: this value may be memory of the region around it, which goes back at the end of the region, so it cannot leave the coroutine'
compile_fails "region_kernel" 'kernel fn k(x: f32x8) (r: f32x8) {
    region { mut r = x }
}
fn main() (r: i64) { mut r = 0 }' 'line 2: a kernel fn has no region'
compile_fails "region_without_block" 'fn main() (r: i64) {
    region
    mut r = 0
}' 'line 2'
# region is a name everywhere but in front of a block; numbers and the
# results that hold no address leave a region
compile_and_run "region_as_a_name" 'fn pair(s: string) (a: i64, b: string) { mut a = __str_len(s) mut b = "fixed" }
fn main() (r: i64) {
    let region = 5
    println(region + 1)
    let n = 0
    region {
        let s = __str_fmt_int(12345)
        let k = ""
        mut (n, k) = pair(s)
    }
    println(n)
    mut r = 0
}' "6 5"

# struct_error NAME STATEMENTS MESSAGE: the statements, on line 6 of a
# program, are an error
struct_error() {
    compile_fails "struct_$1" "struct Point { x: i64, y: i64 }
struct Other { x: i64, y: i64 }
struct W { w: i32, p: Point }
fn f(p: Point) (r: i64) { p.x } fn g() (r: Point) { }
fn main() (r: i64) { let p = Point { x: 1, y: 2 } let w = make(W)
$2
mut r = 0 }" "line 6: $3"
}
struct_error print 'println(p)' 'println writes numbers and strings, and this is Point'
struct_error plus 'println(p.x + p)' 'expected i64, and this is Point'
struct_error compare 'let q = p if p == q { }' \
    'values of this type are not compared as a whole; compare their fields or elements: Point'
struct_error let_type 'let q: Other = p' 'expected Other, and this is Point: q'
struct_error argument 'f(Other { x: 1 })' 'expected Point, and this is Other: f'
struct_error argument_number 'f(5)' 'expected Point, and this is a whole number: f'
struct_error element 'let q = make([Point], 2) mut q[0] = 5' 'expected Point, and this is a whole number'
struct_error field_twice 'let q = Point { x: 1, x: 2 }' 'this field has a value already: x'
struct_error condition 'if p { }' 'expected bool, and this is Point'
struct_error float_field 'let q = Point { x: 1.5 }' 'expected i64, and this is a float: x'
struct_error field_of_field 'println(w.p.z)' 'the struct Point has no such field: z'
struct_error field_of_number 'mut p.x.y = 5' 'a value of type i64 has no fields'
struct_error address_of_variable 'let a = &p' '& takes a place in memory'
struct_error address_of_narrow_field 'let a = &w.w' 'a field of this type takes a word of 8 bytes in its struct'
struct_error deref_number 'println(*p.x)' '\* gives the value at an address of the type \*T, and this is: i64'
struct_error make_count 'let q = make(Point, 3)' 'make(T) makes one T and gives its address'
struct_error other_address 'let q: *Other = make(Point)' 'expected \*Other, and this is \*Point: q'
struct_error raw_store '__mem_store(p, 5)' 'a value of this struct cannot stand here; use its fields'
struct_error set_of_call 'mut g().x = 5' 'expected = or an operator such as += after the place that mut changes'
struct_error free_number 'free(p.x)' 'free takes the address that make(T) gave (\*T) or the slice that make(\[T\], n) gave, and this is: i64'
struct_error free_two 'free(w, 8)' 'free takes one address, which make(T) gave, or one slice, which make(\[T\], n) gave'
struct_error free_string 'free("ab")' 'free takes the address that make(T) gave (\*T) or the slice that make(\[T\], n) gave, and this is: string'
struct_error channel_type 'let c: chan<Point> = __chan_create(1) __chan_send(c, Other { x: 1 })' 'expected Point, and this is Other: __chan_send'
struct_error channel_number 'let c: chan<i64> = __chan_create(1) __chan_send(c, p)' 'expected i64, and this is Point: __chan_send'
struct_error part_of_number 'println(p.x[0..1].len)' 'expected a slice, and this is: i64'
compile_fails "struct_result_of_a_coroutine" 'struct P { x: i64, y: i64 }
coro c() (r: P) { mut r.x = 1 }
fn main() (r: i64) { mut r = 0 }' "line 2: a coroutine cannot give a slice or a struct as its result; it can yield one (stream<T>): c"
compile_fails "struct_yield_type" 'struct P { x: i64, y: i64 }
coro c() (r: stream<P>) { yield 5 }
fn main() (r: i64) { mut r = 0 }' "line 2: expected P, and this is a whole number"
compile_fails "struct_holds_itself" 'struct L { v: i64, next: L }
fn main() (r: i64) { mut r = 0 }' "line 1: a struct cannot hold itself"
compile_fails "struct_holds_itself_through_another" 'struct A { b: B }
struct B { v: i64, a: A }
fn main() (r: i64) { mut r = 0 }' "a struct cannot hold itself"
compile_fails "struct_vector_field" 'struct V { v: f32x8 }
fn main() (r: i64) { mut r = 0 }' "line 1: a vector is a local of a kernel fn only, not a field: v"
compile_fails "struct_in_extern" 'struct P { x: i64 }
extern fn draw(p: P) (r: i64)
fn main() (r: i64) { mut r = 0 }' "line 2: an extern fn takes and gives words and slices of numbers"
compile_fails "struct_in_export" 'struct P { x: i64 }
export fn draw(p: P) (r: i64) { p.x }
fn main() (r: i64) { mut r = 0 }' "line 2: an export fn takes and gives words and slices of numbers"
compile_fails "struct_route_result" 'struct P { x: i64 }
fn same(p: P) (r: P) { p }
route one { _ => same }
fn main() (r: i64) { mut r = 0 }' "line 2: the handler of a route gives one word"
compile_fails "struct_route_types" 'struct P { x: i64 }
fn a(p: P) (r: i64) { p.x }
fn b(n: i64) (r: i64) { n }
route one { p if p.x > 1 => a, _ => b }
fn main() (r: i64) { mut r = 0 }' "line 3: the handlers of a route take values of one type; an arm before takes P: b"

# Division by zero ends the program with the file and the line, like an
# index outside a slice: / and %, with and without a sign, in functions
# and in kernels, also when slices are not checked.
echo ""
echo "--- Division by zero ---"
div_zero() {
    local name="$1" opts="$3"
    TOTAL=$((TOTAL + 1))
    printf '%s\n' "$2" > "$TMPDIR/$name.al"
    local rc=0
    $COMPILER "$TMPDIR/$name.al" "$TMPDIR/$name.dfasm" $opts > "$TMPDIR/$name.log" 2>&1 \
        && "$DFVM_AS" "$TMPDIR/$name.dfasm" "$TMPDIR/$name" --exec >> "$TMPDIR/$name.log" 2>&1 \
        && { within 10 "$TMPDIR/$name" > "$TMPDIR/$name.out" 2> "$TMPDIR/$name.err" || rc=$?; }
    if [ "$rc" = 101 ] && [ "$(cat "$TMPDIR/$name.out")" = "before" ] \
        && [ "$(cat "$TMPDIR/$name.err")" = "$TMPDIR/$name.al:3: division by zero" ]; then
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name - status $rc, printed '$(cat "$TMPDIR/$name.out" "$TMPDIR/$name.err" "$TMPDIR/$name.log" 2>/dev/null)'"
        FAIL=$((FAIL + 1))
    fi
}
for op in / %; do
    for ty in i64 u64; do
        n="div_zero_$ty"; [ "$op" = % ] && n="rem_zero_$ty"
        div_zero "$n" "let G: $ty = 0
fn main() (r: i64) { let a: $ty = 7 println(\"before\")
println(a $op G)
println(\"after\") }"
    done
done
div_zero div_zero_local "fn f(d: i64) (r: i64) { println(\"before\")
mut r = 1
mut r = 5 / d }
fn main() (r: i64) { println(f(0)) }"
div_zero div_zero_no_bounds_check "fn f(d: i64) (r: i64) { println(\"before\")
mut r = 1
mut r = 5 / (d - 1) }
fn main() (r: i64) { println(f(1)) }" --no-bounds-check
div_zero div_zero_kernel "kernel fn f(a: i64, d: i64) (r: i64) {
mut r = 1
mut r = a % d }
fn main() (r: i64) { println(\"before\") println(f(9, 0)) }"
compile_and_run "div_by_number" "fn f(d: i64) (r: i64) { mut r = 100 / d + 100 % d }
kernel fn k(a: i64, d: i64) (r: i64) { mut r = a / d * 1000 + a % d }
kernel fn kd(a: i64, d: i64) (r: i64) { mut r = a / d }
kernel fn ku(a: u64, d: u64) (r: u64) { if a > d { mut r = a / d } else { mut r = a % d } }
kernel fn cmp(a: f64, b: f64) (r: i64) {
    if a < b { mut r = r + 1 }
    if a <= b { mut r = r + 2 }
    if a > b { mut r = r + 4 }
    if a >= b { mut r = r + 8 }
    if a == b { mut r = r + 16 }
    if a != b { mut r = r + 32 }
}
fn main() (r: i64) {
    println(f(7)) println(f(-7)) println(k(-100, 7)) println(kd(1 << 63, -1))
    println(ku(18446744073709551615, 10)) println(ku(5, 18446744073709551615))
    let z: f64 = 0
    println(cmp(1, 2)) println(cmp(2, 1)) println(cmp(2, 2)) println(cmp(z, -z))
    println(cmp(z / z, 1)) println(cmp(1, z / z)) println(cmp(z / z, z / z)) println(cmp(1 / z, 1 / z))
    mut r = 0
}" "16
-12
-14002
-9223372036854775808
1844674407370955161
5
35
44
26
26
32
32
32
26" exact

# A graph that may wait for ever is a warning at compile time, with who
# would wait for what, as the graph says when it runs into it
echo ""
echo "--- Graphs that wait for ever ---"
WAITS='coro feed(left: chan<i64>, right: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(left, i) != 1 { break }
        if __chan_send_b(right, i) != 1 { break }
    }
}
coro pair(left: chan<i64>, right: chan<i64>, out: chan<i64>) {
    let s: i64 = 0
    for v in left { mut s = s + v }
    for w in right { mut s = s + w }
    let e: i64 = __chan_send_b(out, s)
}'
compile_warns "graph_waits_pair" "$WAITS
graph main {
    left = chan<i64>(8)
    right = chan<i64>(8)
    feed(100) |> (left, right)
    (left, right) |> pair |> sink(\"stdout\")
}" "warning: line 13: the graph main may come to wait for ever: every node waits, and nothing will come" yes
TOTAL=$((TOTAL + 1))
if grep -q "^  feed waits for room in the edge right$" "$TMPDIR/graph_waits_pair.log" \
    && grep -q "^  pair waits for a value of the edge left$" "$TMPDIR/graph_waits_pair.log"; then
    echo "PASS: graph_waits_who"
    PASS=$((PASS + 1))
else
    echo "FAIL: graph_waits_who - $(cat "$TMPDIR/graph_waits_pair.log")"
    FAIL=$((FAIL + 1))
fi
compile_warns "graph_waits_concat" "$WAITS
graph main {
    left = chan<i64>(8)
    right = chan<i64>(8)
    feed(100) |> (left, right)
    (left, right) |> concat |> sink(\"stdout\")
}" "the graph main may come to wait for ever" yes
# a loop of edges that fills up, and one whose value only goes round
LOOP='coro start(out: chan<i64>) {
    let e: i64 = __chan_send_b(out, 1)
}
coro turn(from: chan<i64>, back: chan<i64>) {
    for v in from {
        let e: i64 = __chan_send_b(back, v)
        TWICE
    }
}
graph main {
    a = chan<i64>(2)
    b = chan<i64>(2)
    c = chan<i64>(2)
    start |> a
    (a, c) |> merge |> b
    b |> turn |> c
}'
compile_warns "graph_waits_loop" "${LOOP/TWICE/let f: i64 = __chan_send_b(back, v)}" "the graph main may come to wait for ever" yes
compile_warns "graph_waits_not_loop" "${LOOP/TWICE/}" "wait for ever" no
# a loop that starts with a value: on the edge (first: [...]) or from
# delay; without one both nodes wait from the start
PING='coro ping(from: chan<i64>, to: chan<i64>, n: i64) {
    for i in 0..n {
        let v: i64 = __chan_recv_b(from)
        if __chan_send_b(to, v + 1) != 1 { break }
    }
}
graph main {
    a = chan<i64>(1FIRST)
    b = chan<i64>(1)
    a |> ping(5) |> b
    b |> ping(5) |> DELAY
}'
PING_NONE="${PING/FIRST/}"
PING_FIRST="${PING/FIRST/, first: [0]}"
compile_warns "graph_waits_ping" "${PING_NONE/DELAY/a}" "the graph main may come to wait for ever" yes
compile_warns "graph_waits_first" "${PING_FIRST/DELAY/a}" "wait for ever" no
compile_warns "graph_waits_delay" "${PING_NONE/DELAY/delay(0) |> a}" "wait for ever" no
# a global that nodes share: on one thread it is theirs, and nodes on
# named hosts get a warning (a daemon runs each host in a process of its
# own, a page on one thread)
SHARED='let total: i64 = 0
coro count(n: i64) (r: stream<i64>) { for i in 0..n { yield i } }
fn bump(v: i64) (r: i64) {
    mut total = total + v
    mut r = v
}
fn look(v: i64) (r: i64) { mut r = v + total }'
compile_warns "graph_shared_one_thread" "$SHARED
graph main {
    let w: i64 = graph_threads(1)
    count(5) |> bump |> look |> sink(\"stdout\")
}" "use this global" no
compile_warns "graph_shared_hosts" "$SHARED
graph main { count(5) |> @page/bump |> @page/look |> sink(\"stdout\") }" \
    "warning: line 8: nodes of the graph main on named hosts share globals that one of them changes" yes
compile_and_run "graph_first_values" 'coro count(n: i64) (r: stream<i64>) { for i in 0..n { yield i } }
coro add(a: stream<i64>, acc: stream<i64>) (sum: stream<i64>, back: stream<i64>) {
    for v in a {
        let s: i64 = v + chan_recv(acc)
        yield sum <- s
        yield back <- s
    }
}
graph main {
    a = chan<i64>(8)
    back = chan<i64>(1, first: [100])
    sums = chan<i64>(8)
    count(4) |> a
    (a: a, acc: back) |> add |> (sum: sums, back: back)
    sums |> sink("stdout")
}' "100
101
103
106" exact
# what cannot wait for ever: a tree of parts and copies (no loop among
# its nodes and edges), and a graph that gets values from outside
# (graph_keep)
compile_warns "graph_waits_not_tree" 'coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}
coro square(from: chan<i64>, to: chan<i64>) {
    for v in from { let e: i64 = __chan_send_b(to, v * v) }
}
graph main {
    a = chan<i64>(4)
    b = chan<i64>(4)
    numbers(100) |> square[3] |> broadcast |> (a, b)
    a |> map(|x| x + 1) |> filter(|x| x > 3) |> sink("stdout")
    b |> reduce(|x, s| x + s, 0) |> sink("stdout")
}' "wait for ever" no
compile_warns "graph_waits_keep" "$WAITS
graph main {
    let k: i64 = graph_keep()
    left = chan<i64>(8)
    right = chan<i64>(8)
    feed(100) |> (left, right)
    (left, right) |> pair |> sink(\"stdout\")
}" "wait for ever" no



# is secret; public(E) says what may be known
echo ""
echo "--- Secrets and time ---"
compile_and_run "secret_ladder" '// a ladder that swaps with a mask: the same time for every key
fn swap(f: [i64], g: [i64], bit: i64) (r: i64) {
    let mask: i64 = 0 - bit
    for i in 0..f.len {
        let x: i64 = (f[i] ^ g[i]) & mask
        mut f[i] = f[i] ^ x
        mut g[i] = g[i] ^ x
    }
    mut r = 0
}

fn ladder(k: [u8], f: [i64], g: [i64]) (r: i64) secret k {
    for i in 0..64 {
        let bit: i64 = (k[i / 8] >> (i & 7)) & 1
        mut r = swap(f, g, bit)
        mut f[0] = f[0] + g[0] * 3
    }
    // whether the result is 0 may be known
    mut r = 0
    if public(f[0] == 0) {
        mut r = 1
    }
}

fn main() (r: i64) {
    let k: [u8] = make([u8], 8)
    let f: [i64] = make([i64], 4)
    let g: [i64] = make([i64], 4)
    mut k[0] = 5
    mut f[0] = 1
    mut g[0] = 2
    println(ladder(k, f, g))
    mut r = 0
}' "0"
compile_fails "secret_chain" 'fn bigger(x: i64) (r: i64) {
    mut r = 0
    if x > 3 {
        mut r = 1
    }
}

fn check(k: i64) (r: i64) secret k {
    mut r = bigger(k + 1)
}

fn main() (r: i64) {
    mut r = check(2)
}' "error: line 3: an if on a secret, in bigger"
TOTAL=$((TOTAL + 1))
if grep -q "^  bigger has a secret in x from check (line 9)$" "$TMPDIR/secret_chain.log" \
    && grep -q "^  check says secret k$" "$TMPDIR/secret_chain.log"; then
    echo "PASS: secret_chain_calls"
    PASS=$((PASS + 1))
else
    echo "FAIL: secret_chain_calls - $(cat "$TMPDIR/secret_chain.log")"
    FAIL=$((FAIL + 1))
fi
# memory: the word that holds the secret, not the one beside it
compile_fails "secret_memory" '// a block with a secret word and a public one: only the secret one leaks
fn f(k: i64) (r: i64) secret k {
    let m: i64 = __alloca(16)
    __mem_store(m, k)
    __mem_store(m + 8, 5)
    mut r = 0
    if __mem_load(m + 8) == 5 {
        mut r = 1
    }
    if __mem_load(m) == 5 {
        mut r = 2
    }
}

fn main() (r: i64) {
    mut r = f(3)
}' "error: line 10: an if on a secret, in f"
TOTAL=$((TOTAL + 1))
if [ "$(grep -c "^error" "$TMPDIR/secret_memory.log")" = 1 ]; then
    echo "PASS: secret_memory_beside"
    PASS=$((PASS + 1))
else
    echo "FAIL: secret_memory_beside - $(cat "$TMPDIR/secret_memory.log")"
    FAIL=$((FAIL + 1))
fi
# a global that a secret parameter is given, and a field
compile_fails "secret_global" 'let g_key: string = 0

// every byte is compared
fn same(p: string, key: string, n: i64) (r: i64) secret key {
    let d: i64 = 0
    for i in 0..n {
        mut d = d | (__byte_load(p, i) ^ __byte_load(key, i))
    }
    mut r = 0
    if public(d == 0) {
        mut r = 1
    }
}

// and here the first byte decides
fn starts(p: string) (r: i64) {
    mut r = 0
    if __byte_load(g_key, 0) == __byte_load(p, 0) {
        mut r = 1
    }
}

fn main() (r: i64) {
    mut g_key = "a key"
    mut r = same("a kez", g_key, 5) + starts("b")
}' "error: line 18: an if on a secret, in starts"
compile_fails "secret_field" 'struct Conn { id: i64, key: i64 }

fn open(c: *Conn, k: i64) (r: i64) secret k {
    mut c.key = k * 7
    mut r = 0
}

fn show(c: *Conn) (r: i64) {
    mut r = 0
    if c.id == 1 {
        mut r = 1
    }
    if c.key == 1 {
        mut r = 2
    }
}

fn main() (r: i64) {
    let c: *Conn = make(Conn)
    mut r = open(c, 3) + show(c)
}' "error: line 13: an if on a secret, in show"
TOTAL=$((TOTAL + 1))
if [ "$(grep -c "^error" "$TMPDIR/secret_field.log")" = 1 ] \
    && grep -q "^  the secret comes from a field of a struct, a global, or what a call gave back$" "$TMPDIR/secret_field.log"; then
    echo "PASS: secret_field_only"
    PASS=$((PASS + 1))
else
    echo "FAIL: secret_field_only - $(cat "$TMPDIR/secret_field.log")"
    FAIL=$((FAIL + 1))
fi
# what a field points to: the word that holds the secret, not the one
# beside it
compile_fails "secret_field_memory" 'struct State { mem: [i64] }

// a key in word 0 of what the state points to, a count in word 1
fn keep(s: *State, k: i64) (r: i64) secret k {
    mut s.mem[0] = k * 3
    mut s.mem[1] = s.mem[1] + 1
    mut r = 0
}

fn count(s: *State) (r: i64) {
    mut r = 0
    if s.mem[1] > 2 {
        mut r = 1
    }
    if s.mem[0] == 5 {
        mut r = 2
    }
}

fn main() (r: i64) {
    let s: *State = make(State)
    mut s.mem = make([i64], 2)
    mut r = keep(s, 4) + count(s)
}' "error: line 15: an if on a secret, in count"
TOTAL=$((TOTAL + 1))
if [ "$(grep -c "^error" "$TMPDIR/secret_field_memory.log")" = 1 ]; then
    echo "PASS: secret_field_memory_beside"
    PASS=$((PASS + 1))
else
    echo "FAIL: secret_field_memory_beside - $(cat "$TMPDIR/secret_field_memory.log")"
    FAIL=$((FAIL + 1))
fi
# what else the time depends on: an index, /, &&, a channel; a kernel
# computes both sides of &&
SECRET_MORE='fn pick(t: [i64], k: i64) (r: i64) secret k {
    mut r = t[k & 3]
}
fn halve(k: i64) (r: i64) secret k {
    mut r = k / 3
}
fn both(k: i64, j: i64) (r: i64) secret k {
    let a: bool = j > 0 && k > 0
    let b: bool = k > 0 && j > 0
    mut r = 0
}
fn send(k: i64, c: chan<i64>) (r: i64) secret k {
    mut r = __chan_send_b(c, k)
}
kernel fn kern(a: [i64], k: i64) (r: i64) secret k {
    let b: bool = k > 2 && a[0] > 1
    mut r = a[0]
    if b {
        mut r = 1
    }
}
fn main() (r: i64) {
    let t: [i64] = make([i64], 4)
    let c: chan<i64> = __chan_create(4)
    mut r = pick(t, 1) + halve(4) + both(1, 2) + send(1, c) + kern(t, 3)
}'
compile_fails "secret_index" "$SECRET_MORE" "error: line 2: an index that is a secret (the cache tells which element is read), in pick"
compile_fails "secret_divide" "$SECRET_MORE" "error: line 5: / on a secret (division takes longer for some numbers), in halve"
compile_fails "secret_and" "$SECRET_MORE" "error: line 9: && on a secret (the right side runs for some values only), in both"
compile_fails "secret_channel" "$SECRET_MORE" "error: line 13: a secret goes into a channel, which the checker does not follow, in send"
TOTAL=$((TOTAL + 1))
if grep -q "line 8:\|line 16:" "$TMPDIR/secret_and.log" || ! grep -q "line 18: an if on a secret, in kern" "$TMPDIR/secret_and.log"; then
    echo "FAIL: secret_and_public - $(cat "$TMPDIR/secret_and.log")"
    FAIL=$((FAIL + 1))
else
    echo "PASS: secret_and_public"
    PASS=$((PASS + 1))
fi
compile_fails "secret_no_name" 'fn f(k: i64) (r: i64) secret {
    mut r = k
}' "error: line 1: secret needs the name of a parameter, not: {"
compile_fails "secret_not_a_parameter" 'fn f(k: i64) (r: i64) secret j {
    mut r = k
}
fn main() (r: i64) {
    mut r = f(1)
}' "error: line 1: secret names a parameter of the function, and this is none: j"
compile_fails "secret_in_while" 'fn main() (r: i64) {
    while r < 3 secret r {
        mut r = r + 1
    }
}' "error: line 2: requires, ensures, secret and needs stand after the results of a function, before its {"
compile_fails "public_one_value" 'fn main() (r: i64) {
    mut r = public(1, 2)
}' "error: line 2: public takes one value: public(E)"
# lib/ed25519.al under the checker: a key marked secret signs, through the
# slices and the _at forms (request 15 of Links)
compile_and_run "secret_ed25519" 'import "lib/ed25519.al"

fn sign(key: [u8], m: [u8], sig: [u8], pk: [u8]) (r: i64) secret key {
    mut r = ed25519_public(pk, key)
    mut r = ed25519_sign(sig, key, m)
    let sig2: [u8] = make([u8], 64)
    mut r = ed25519_sign2(sig2, key, m[0..1], m[1..m.len])
    let pk2: [u8] = make([u8], 32)
    mut r = ed25519_public_at(pk2.ptr, key.ptr)
    mut r = ed25519_sign_at(sig2.ptr, key.ptr, m.ptr, 0, m.ptr, m.len)
}

fn main() (r: i64) {
    let key: [u8] = make([u8], 32)
    for i in 0..32 { mut key[i] = u8(i * 7) }
    let m: [u8] = make([u8], 5)
    let pk: [u8] = make([u8], 32)
    let sig: [u8] = make([u8], 64)
    let e: i64 = sign(key, m, sig, pk)
    println(ed25519_verify(pk, m, sig))
    mut r = 0
}' "1"

# lib/rsa.al signs with its private exponent marked secret: the checker
# of secrets takes the key from PEM to the signature (a test key of 1024
# bits, made for this test only).
compile_and_run "secret_rsa" 'import "lib/rsa.al"

fn sign(pem: [u8], digest: [u8], sig: [u8], key: *RsaKey) (r: i64) secret pem {
    mut r = public(rsa_key_pem(pem, key))
    if r == 0 { mut r = rsa_sign_pkcs1(key.n, key.e, key.d, 256, digest, sig) }
}

fn main() (r: i64) {
    let text: string = "-----BEGIN PRIVATE KEY-----\nMIICeQIBADANBgkqhkiG9w0BAQEFAASCAmMwggJfAgEAAoGBALZlq59W4j9Nv25q\n0UdWydAv9yT/5KIkw4nAaYVbsmuoeIzM+3x77VQ8yEokHk2CYPn9ZVkn8qH9+ItD\n7YHHfpOfPFsIn+Gwp4yhk/74Ql+/crybLScDnYyLtCqXadMWA6gHlXg+2GlhXtoS\nyIOigZOVPU3YGkYc6UOspAt6LAAtAgMBAAECgYEAk5MlTdF9Utyz80GnvAGjXbdB\nToVgVjRKpUyx072CWYrApqM/ItQeDJb1Ms+QWQQRNJLqCj3BGYIkM4GtS+C+LpIl\n4rW4oz45oHMjn7HPvO9VQzogeof8YpL4MLpmmJJKBpZBeGL5B6bBJKt8kpuLCmnm\nQo2BXl/72Q43kfR3RYECQQDnEGE5scOOIv0cjgR7WJWE1O8Fyl/wfoXoyxtce7hH\nR3Rfu8o7O0+svgRXCguqo1FuhCz9wWnqz81Alz9nE0eNAkEAyhTEy4Aqwq81BsD5\nU7+V6JbZIUkg631BH/MZIlv6fDkoi5efBDhQk2nI9ePk5lvrY5++7fVd+5TkjR4/\nzeWjIQJBAIKVwTzH+ArmP0HaCTJkd+vgI02Ud/AEsU1FLCtySE0QVvabvMkI1hh8\nMxu1s642KplY3cxzeJaZ5hfw4oYwYSkCQQDDrUCyXTUKt2V9WLcVJVsfkZJG7Oz3\nmp3JNjiMUMxIJYDhSrwr9evwEmsJztcDSNax7SmQehu7VP3KuBPIaCiBAkEAx6CA\nGwSQ1cgRUn6qp44c4p3CdjV/+f2j7EzXQ4MxiPP+lfbepc/hzQtMKEJrMdGWebQi\nt5Ti4PdZOEo0mIjb8w==\n-----END PRIVATE KEY-----\n"
    // a copy: the text itself stays public
    let pem: [u8] = make([u8], str_len(text))
    for i in 0..pem.len {
        mut pem[i] = u8(str_at(text, i))
    }
    let digest: [u8] = make([u8], 32)
    let msg: string = "the message"
    let e: i64 = sha256(view([u8], msg, str_len(msg)), digest)
    let key = make(RsaKey)
    let sig: [u8] = make([u8], 128)
    mut e = sign(pem, digest, sig, key)
    println(public(e))
    println(rsa_verify_pkcs1(key.n, key.e, 256, digest, sig))
    rsa_key_free(key)
    mut r = 0
}' "0
true"

# Contracts: requires, ensures with old(X), invariant and assert hold, or
# end the program with the file and the line; the words are names
# elsewhere.
echo ""
echo "--- Contracts ---"
compile_and_run "contracts_hold" 'fn reduce(x: i64) (r: i64)
    requires 0 <= x && x < 23419515
    ensures 0 <= r && r < 3329 && r == x % 3329
{
    let t: i64 = x - ((x * 5039) >> 24) * 3329
    assert(0 <= t && t < 2 * 3329)
    mut r = t - 3329
    mut r = r + ((r >> 63) & 3329)
}
fn bump(mut n: i64) (r: i64)
    ensures r == old(n) + 1 && n == r
{
    mut n = n + 1
    return n
}
fn sum_to(n: i64) (s: i64)
    requires n >= 0
    ensures s == n * (n - 1) / 2
{
    let i: i64 = 0
    while i < n
        invariant 0 <= i && i <= n
        invariant s == i * (i - 1) / 2
    {
        mut s = s + i
        mut i = i + 1
        if i == 3 { continue }
    }
}
fn twice(x: i64) (r: i64) ensures r == 2 * x { x * 2 }
fn ok(r: Result) (b: bool) {
    match r {
        Ok(_) => { mut b = true }
        Err(_) => { mut b = false }
    }
}
fn digit(c: i64) (r: Result) ensures ok(r) == (c >= 48 && c <= 57) {
    if c < 48 || c > 57 { return Err("no digit") }
    Ok(c - 48)
}
fn two(s: string) (r: Result) ensures ok(r) == false || __str_len(s) >= 2 {
    let a: i64 = digit(__byte_load(s, 0))?
    Ok(a * 10 + digit(__byte_load(s, 1))?)
}
fn pair(a: i64) (q: i64, m: i64) ensures q * 10 + m == a {
    mut q = a / 10
    mut m = a % 10
}
kernel fn ksum(xs: [i64], n: i64) (r: i64)
    requires n <= xs.len
    ensures r >= 0
{
    let i: i64 = 0
    while i < n invariant i <= n {
        assert(xs[i] >= 0)
        mut r = r + xs[i]
        mut i = i + 1
    }
}
coro count(n: i64) (r: stream<i64>) requires n >= 0 {
    for i in 0..n { yield i }
}
fn main() (r: i64) {
    let xs: [i64] = make([i64], 4)
    mut xs[0] = 1
    mut xs[1] = 2
    mut xs[2] = 3
    println(reduce(12345678))
    println(reduce(23419514))
    println(bump(41))
    println(sum_to(10))
    println(twice(21))
    println(ok(two("42")))
    println(ok(two("4x")))
    let (q, m) = pair(73)
    println(q + m)
    println(ksum(xs, 3))
    let c = __coro_create(count, 2)
    println(__coro_resume(c) + __coro_resume(c))
    mut r = 0
}' "1746 3328 42 45 42 true false 10 6 1"
compile_and_run "contracts_as_names" 'fn assert(b: bool) (r: i64) { if b { mut r = 1 } }
fn old(x: i64) (r: i64) { mut r = x - 1 }
fn main() (r: i64) {
    let requires: i64 = 1
    let ensures: i64 = 2
    let invariant: i64 = 3
    println(requires + ensures + invariant + old(5) + assert(true))
    mut r = 0
}' "11"
# contract_fail NAME SOURCE MESSAGE [OPTIONS]: the program stops with
# status 101 and writes FILE:MESSAGE; with --run-dfvm too, unless it has a
# kernel fn
contract_fail() {
    local name="$1" opts="${4:-}"
    TOTAL=$((TOTAL + 1))
    printf '%s\n' "$2" > "$TMPDIR/$name.al"
    local rc=0 rc2=101 err2=""
    $COMPILER "$TMPDIR/$name.al" "$TMPDIR/$name.dfasm" $opts > "$TMPDIR/$name.log" 2>&1 \
        && "$DFVM_AS" "$TMPDIR/$name.dfasm" "$TMPDIR/$name" --exec >> "$TMPDIR/$name.log" 2>&1 \
        && { within 10 "$TMPDIR/$name" > "$TMPDIR/$name.out" 2> "$TMPDIR/$name.err" || rc=$?; }
    if ! grep -q "kernel fn" "$TMPDIR/$name.al"; then
        $COMPILER --dfvm "$TMPDIR/$name.al" "$TMPDIR/$name.dfvm" $opts >> "$TMPDIR/$name.log" 2>&1 \
            && { within 10 $COMPILER --run-dfvm "$TMPDIR/$name.dfvm" > /dev/null 2> "$TMPDIR/$name.err2" || rc2=$?; }
        err2=$(cat "$TMPDIR/$name.err2" 2>/dev/null)
    else
        err2="$TMPDIR/$name.al:$3"
    fi
    if [ "$rc" = 101 ] && [ "$rc2" = 101 ] && [ "$(cat "$TMPDIR/$name.err")" = "$TMPDIR/$name.al:$3" ] \
        && [ "$err2" = "$TMPDIR/$name.al:$3" ]; then
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name - status $rc and $rc2, printed '$(cat "$TMPDIR/$name.err" "$TMPDIR/$name.log" 2>/dev/null)' and '$err2'"
        FAIL=$((FAIL + 1))
    fi
}
contract_fail contract_requires 'fn f(x: i64) (r: i64)
    requires x > 0
{ mut r = x }
fn main() (r: i64) { println(f(1)) println(f(0)) mut r = 0 }' '2: requires does not hold'
contract_fail contract_ensures 'fn f(x: i64) (r: i64)
    ensures r > x
{ mut r = x * 2 }
fn main() (r: i64) { println(f(1)) println(f(-1)) mut r = 0 }' '2: ensures does not hold'
contract_fail contract_ensures_return 'fn f(x: i64) (r: i64) ensures r != 0 {
    if x > 5 { return x - 6 }
    mut r = 1
}
fn main() (r: i64) { println(f(7)) println(f(6)) mut r = 0 }' '1: ensures does not hold'
contract_fail contract_ensures_old 'fn f(mut x: i64) (r: i64) ensures x == old(x) {
    mut x = x + 1
    mut r = 0
}
fn main() (r: i64) { println(f(7)) mut r = 0 }' '1: ensures does not hold'
contract_fail contract_ensures_try 'fn d(x: i64) (r: Result<i64, i64>) { if x < 0 { return Err(x) } Ok(x) }
fn f(x: i64) (r: Result<i64, i64>) ensures x != -2 {
    let v: i64 = d(x)?
    Ok(v)
}
fn main() (r: i64) { let a = f(1) let b = f(-1) let c = f(-2) mut r = 0 }' '2: ensures does not hold'
contract_fail contract_invariant_first 'fn main() (r: i64) {
    let i: i64 = 5
    while i < 3
        invariant i < 5
    { mut i = i + 1 }
    mut r = 0
}' '4: invariant does not hold'
contract_fail contract_invariant_turn 'fn main() (r: i64) {
    let i: i64 = 0
    while i < 9 invariant i < 4 {
        mut i = i + 1
    }
    mut r = 0
}' '3: invariant does not hold'
contract_fail contract_assert 'fn main() (r: i64) {
    let x: i64 = 3
    assert(x == 3)
    assert(x == 4)
    mut r = 0
}' '4: assert does not hold'
contract_fail contract_kernel_requires 'kernel fn k(xs: [i64]) (r: i64)
    requires xs.len == 4
{ mut r = xs[0] }
fn main() (r: i64) { println(k(make([i64], 4))) println(k(make([i64], 3))) mut r = 0 }' '2: requires does not hold'
contract_fail contract_kernel_invariant 'kernel fn k(n: i64) (r: i64) {
    let i: i64 = 0
    while i < n invariant i < 5 { mut i = i + 1 }
    mut r = i
}
fn main() (r: i64) { println(k(3)) println(k(9)) mut r = 0 }' '3: invariant does not hold'
contract_fail contract_kernel_ensures 'kernel fn k(a: i64) (r: i64) ensures r < 10 { mut r = a + 1 }
fn main() (r: i64) { println(k(3)) println(k(9)) mut r = 0 }' '1: ensures does not hold'
# --no-contract-check leaves the checks out: the program goes on
TOTAL=$((TOTAL + 1))
printf '%s\n' 'fn f(x: i64) (r: i64) requires x > 0 ensures r > 1 { mut r = x }
kernel fn k(x: i64) (r: i64) requires x > 0 { mut r = x }
fn main() (r: i64) {
    assert(false)
    let i: i64 = 0
    while i < 3 invariant i < 2 { mut i = i + 1 }
    println(f(0) + k(-1) + i)
    mut r = 0
}' > "$TMPDIR/contract_off.al"
if $COMPILER "$TMPDIR/contract_off.al" "$TMPDIR/contract_off.dfasm" --no-contract-check > "$TMPDIR/contract_off.log" 2>&1 \
    && "$DFVM_AS" "$TMPDIR/contract_off.dfasm" "$TMPDIR/contract_off" --exec >> "$TMPDIR/contract_off.log" 2>&1 \
    && [ "$("$TMPDIR/contract_off")" = "2" ]; then
    echo "PASS: contract_off"
    PASS=$((PASS + 1))
else
    echo "FAIL: contract_off - $(cat "$TMPDIR/contract_off.log")"
    FAIL=$((FAIL + 1))
fi
# contract_error NAME SOURCE MESSAGE: a program of the source and a main
# does not compile
contract_error() {
    compile_fails "contract_$1" "$2
fn main() (r: i64) { mut r = 0 }" "$3"
}
contract_error not_bool 'fn f(x: i64) (r: i64) requires x { mut r = x }' 'line 1: expected bool, and this is i64'
contract_error coro_ensures 'coro g(n: i64) (r: stream<i64>) ensures n > 0 { yield n }' 'line 1: a coroutine has no ensures: it gives its values with yield'
contract_error invariant_of_fn 'fn f(x: i64) (r: i64) invariant x > 0 { mut r = x }' 'line 1: invariant stands after the condition of a while, before its {'
contract_error requires_of_while 'fn f(x: i64) (r: i64) { while x > 0 requires x > 1 { mut r = 1 } }' 'line 1: requires, ensures, secret and needs stand after the results of a function, before its {'
# decreases: a whole number at least 0 that gets smaller each turn of a
# while, checked when the program runs (and proved by alang-verify)
compile_and_run "decreases_holds" 'fn gcd(a: i64, b: i64) (r: i64) {
    let x: i64 = a
    let y: i64 = b
    while y != 0
        decreases y
    {
        let t: i64 = x % y
        mut x = y
        mut y = t
    }
    mut r = x
}
fn main() (r: i64) {
    println(gcd(84, 36))
    let i: i64 = 0
    // a second while, and continue
    while i < 10 decreases 10 - i {
        mut i = i + 1
        if i == 4 { continue }
    }
    println(i)
    mut r = 0
}' "1210"
contract_fail decreases_grows 'fn main() (r: i64) {
    let i: i64 = 0
    let n: i64 = 5
    while i < n
        decreases n - i
    {
        if i == 3 {
            mut n = n + 2
        }
        mut i = i + 1
    }
    mut r = 0
}' '5: decreases does not hold'
contract_fail decreases_below_0 'fn main() (r: i64) {
    let i: i64 = 0
    while i < 5 decreases 2 - i {
        mut i = i + 1
    }
    mut r = 0
}' '3: decreases does not hold'
contract_error decreases_bool 'fn main() (r: i64) { let b: bool = true while b decreases b { mut b = false } mut r = 0 }' 'line 1: decreases needs a whole number, and this is: bool'
contract_error decreases_two 'fn f(n: i64) (r: i64) decreases n decreases n + 1 { mut r = n }' 'line 1: one decreases is enough: its number gets smaller'

contract_error old_in_requires 'fn f(x: i64) (r: i64) requires old(x) > 0 { mut r = x }' 'line 1: old(X) stands in an ensures only'
contract_error old_of_result 'fn f(x: i64) (r: i64) ensures r > old(r) { mut r = x }' 'line 1: old(X) is a value of the start of the function: X sees its parameters and the globals, not this name: r'
contract_error old_empty 'fn f(x: i64) (r: i64) ensures old() > 0 { mut r = x }' 'line 1: old(X) needs the value X whose old value it is'
contract_error assert_two 'fn f(x: i64) (r: i64) { assert(x > 0, x < 9) mut r = x }' 'line 1: assert takes one value, a bool: assert(E)'
contract_error assert_value 'fn f(x: i64) (r: i64) { let b = assert(x > 0) mut r = x }' 'line 1: assert(E) is a statement of its own, and gives no value'
contract_error no_bool 'fn f(x: i64) (r: i64) requires { mut r = x }' 'line 1: a contract needs a bool after its word'
contract_error requires_result 'fn f(x: i64) (r: i64) requires r > 0 { mut r = x }' 'line 1: a requires sees the parameters of its function and the globals, not this name: r'
contract_error ensures_local 'fn f(x: i64) (r: i64) ensures t > 0 { let t: i64 = 1 mut r = x }' 'line 1: an ensures sees the parameters and the results of its function, old(X) and the globals, not this name: t'

# test fn NAME() { ... }: a test, left out of a build.  parser --test
# prog.al runs the tests of prog.al, each in a process of its own, with
# dfvm-as --run; with an output file it writes their DFVM assembly.
# test_run NAME SOURCE OUTPUT STATUS: what parser --test prints, on both
# streams, with FILE for the path of the source, and its status.
echo ""
echo "--- Tests: test fn and parser --test ---"
test_run() {
    local name="$1" want="$3" status="$4"
    TOTAL=$((TOTAL + 1))
    local al_file="$TMPDIR/${name}.al"
    printf '%s\n' "$2" > "$al_file"
    local rc=0 out
    out=$(DFVM_AS="$DFVM_AS" within 20 "$COMPILER" --test "$al_file" 2>&1) || rc=$?
    out="${out//$al_file/FILE}"
    if [ "$rc" = "$status" ] && [ "$out" = "$want" ]; then
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name - status $rc, printed '$out'"
        FAIL=$((FAIL + 1))
    fi
}
test_run "test_fn_run" 'fn add(a: i64, b: i64) (r: i64) { a + b }
fn main() { println(add(1, 2)) }
test fn add() {
    assert(add(1, 2) == 3)
    assert(add(-1, 1) == 0)
}
test fn wrong() {
    assert(add(2, 2) == 5)
}
test fn prints() {
    println("from a test")
}' 'test add ... ok
FILE:8: assert does not hold
test wrong ... FAILED (status 101)
from a test
test prints ... ok
3 tests: 2 passed, 1 failed' 1
test_run "test_fn_all_pass" 'fn half(n: i64) (r: Option<i64>) {
    if n % 2 != 0 { return None }
    Some(n / 2)
}
test fn even() { assert(unwrap_or(half(8), 0) == 4) }
test fn odd() { assert(is_none(half(7))) }' 'test even ... ok
test odd ... ok
2 tests: 2 passed, 0 failed' 0
test_run "test_fn_none" 'fn main() (r: i64) { mut r = 0 }' '0 tests: 0 passed, 0 failed' 0
# graph_eval(NODE, VALUES): a graph, a coroutine or a function on values
test_run "test_fn_graph_eval" 'struct P { x: i64, y: i64 }
coro square(from: stream<i64>, k: i64) (to: stream<i64>) {
    for v in from { yield v * v + k }
}
fn twice(v: i64) (r: i64) { mut r = v * 2 }
fn pt(v: i64) (r: P) { mut r = P { x: v, y: v * 10 } }
graph stage(from: stream<i64>, k: i64) (to: stream<i64>) {
    from |> twice |> filter(|v| v > 2) |> square(k) |> to
}
graph pts(from: stream<i64>) (to: stream<P>) { from |> pt |> to }
test fn stages() {
    let r: [i64] = graph_eval(stage(3), [1, 2, 3])
    assert(r.len == 2 && r[0] == 19 && r[1] == 39)
    free(r)
    let s: [i64] = graph_eval(twice, [5])
    assert(s[0] == 10)
    let p: [P] = graph_eval(pts, [1, 2])
    assert(p.len == 2 && p[1].y == 20)
    assert(graph_eval(square(1), make([i64], 0)).len == 0)
}
test fn wrong() { assert(graph_eval(stage(3), [1, 2, 3]).len == 3) }' 'test stages ... ok
FILE:21: assert does not hold
test wrong ... FAILED (status 101)
2 tests: 1 passed, 1 failed' 1
# a crash in a test ends that test only; the crash report names the
# place and the calls
TOTAL=$((TOTAL + 1))
printf '%s\n' 'fn get(p: *i64) (r: i64) { *p }
test fn crashes() {
    let p: *i64 = 0
    println(get(p))
}
test fn after() { assert(true) }' > "$TMPDIR/test_fn_crash.al"
rc=0
DFVM_AS="$DFVM_AS" within 20 "$COMPILER" --test "$TMPDIR/test_fn_crash.al" > "$TMPDIR/test_fn_crash.out" 2>&1 || rc=$?
if [ "$rc" = 1 ] && grep -q "test_fn_crash.al:1: segmentation fault in get" "$TMPDIR/test_fn_crash.out" \
    && grep -q "^test crashes ... FAILED (signal" "$TMPDIR/test_fn_crash.out" \
    && grep -q "^test after ... ok" "$TMPDIR/test_fn_crash.out" \
    && [ "$(tail -1 "$TMPDIR/test_fn_crash.out")" = "2 tests: 1 passed, 1 failed" ]; then
    echo "PASS: test_fn_crash"
    PASS=$((PASS + 1))
else
    echo "FAIL: test_fn_crash - status $rc, printed '$(cat "$TMPDIR/test_fn_crash.out")'"
    FAIL=$((FAIL + 1))
fi
# the tests of an imported file are not run, and a build has none: its
# test fns are read, and their types are not checked
printf '%s\n' 'fn twice(x: i64) (r: i64) { x * 2 }
test fn twice() { assert(twice(2) == 5) }' > "$TMPDIR/test_fn_lib.al"
test_run "test_fn_import" 'import "test_fn_lib.al"
test fn uses() { assert(twice(3) == 6) }' 'test uses ... ok
1 test: 1 passed, 0 failed' 0
compile_and_run "test_fn_left_out" 'fn main() (r: i64) { println(7) mut r = 0 }
test fn wrong_types() { let s: string = 5 }' "7"
# with an output file: the DFVM assembly of the tests
TOTAL=$((TOTAL + 1))
printf '%s\n' 'test fn one() { assert(1 + 1 == 2) }
test fn two() { assert(2 + 2 == 5) }' > "$TMPDIR/test_fn_file.al"
rc=0
"$COMPILER" --test "$TMPDIR/test_fn_file.al" "$TMPDIR/test_fn_file.dfasm" > "$TMPDIR/test_fn_file.log" 2>&1 \
    && "$DFVM_AS" "$TMPDIR/test_fn_file.dfasm" "$TMPDIR/test_fn_file" --exec $TARGET_FLAGS >> "$TMPDIR/test_fn_file.log" 2>&1 \
    && { within 10 "$TMPDIR/test_fn_file" > "$TMPDIR/test_fn_file.out" 2>&1 || rc=$?; }
if [ "$rc" = 1 ] && [ "$(tail -1 "$TMPDIR/test_fn_file.out")" = "2 tests: 1 passed, 1 failed" ]; then
    echo "PASS: test_fn_output_file"
    PASS=$((PASS + 1))
else
    echo "FAIL: test_fn_output_file - status $rc, printed '$(cat "$TMPDIR/test_fn_file.log" "$TMPDIR/test_fn_file.out" 2>/dev/null)'"
    FAIL=$((FAIL + 1))
fi
compile_fails "test_fn_with_parameters" 'test fn bad(x: i64) { assert(x == 1) }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: a test fn takes nothing and gives nothing: test fn NAME() { ... }, which checks with assert: bad"
compile_fails "test_fn_with_type_parameters" 'test fn bad<T>() { }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: a test fn has no type parameters: bad"
TOTAL=$((TOTAL + 1))
printf '%s\n' 'test fn a() { }
test fn a() { }' > "$TMPDIR/test_fn_twice.al"
rc=0
"$COMPILER" --test "$TMPDIR/test_fn_twice.al" > "$TMPDIR/test_fn_twice.log" 2>&1 || rc=$?
"$COMPILER" --test --no-contract-check "$TMPDIR/test_fn_twice.al" >> "$TMPDIR/test_fn_twice.log" 2>&1 || rc=$((rc + $?))
if [ "$rc" = 2 ] && grep -q "line 2: defined twice: test.a" "$TMPDIR/test_fn_twice.log" \
    && grep -q "test runs the asserts of the tests, which --no-contract-check leaves out" "$TMPDIR/test_fn_twice.log"; then
    echo "PASS: test_fn_errors_of_test"
    PASS=$((PASS + 1))
else
    echo "FAIL: test_fn_errors_of_test - status $rc, printed '$(cat "$TMPDIR/test_fn_twice.log")'"
    FAIL=$((FAIL + 1))
fi

# main takes the arguments of the program as a slice of strings, or none;
# os_args() gives the same slice anywhere.  args_run NAME SOURCE OUTPUT
# STATUS: the program, run as NAME one two, writes OUTPUT (its lines joined
# by spaces) and ends with STATUS.
echo ""
echo "--- The arguments of the program: main(args: [string]) and os_args() ---"
args_run() {
    TOTAL=$((TOTAL + 1))
    printf '%s\n' "$2" > "$TMPDIR/args_$1.al"
    local out rc=0
    if exec_build "$TMPDIR/args_$1.al" "$TMPDIR/args_$1"; then
        out=$(cd "$TMPDIR" && "./args_$1" one two < /dev/null 2>&1) || rc=$?
        out=$(printf '%s' "$out" | tr '\n' ' ')
        if [ "$out" = "$3" ] && [ "$rc" = "$4" ]; then
            echo "PASS: args_$1"
            PASS=$((PASS + 1))
        else
            echo "FAIL: args_$1 - expected '$3' and status $4, got '$out' and status $rc"
            FAIL=$((FAIL + 1))
        fi
    else
        echo "FAIL: args_$1 - $(cat "$TMPDIR/args_$1.log")"
        FAIL=$((FAIL + 1))
    fi
}
args_run slice 'fn main(args: [string]) (r: i64) {
    for a in args { println(a) }
    mut r = args.len
}' "./args_slice one two" 3
args_run part 'fn main(args: [string]) (r: i32) {
    let rest = args[1..]
    println(rest[rest.len - 1])
    mut args = rest
    mut r = i32(args.len)
}' "two" 2
args_run none 'fn main() { println("no result") }' "no result" 0
args_run os_args 'fn last() (r: string) {
    let a: [string] = os_args()
    mut r = a[a.len - 1]
}
fn main() (r: i64) {
    println(last())
    println(os_args().len)
    println(os_args()[1])
    os_args()
    let f = || os_args().len
    mut r = f() + 10
}' "two 3 one" 13
args_run both 'fn main(args: [string]) (r: i64) {
    mut args = args[2..]
    println(args[0])
    mut r = os_args().len - args.len
}' "two" 2
args_run contract 'fn main(args: [string]) (r: i64) requires args.len == 3 { mut r = 7 }' "" 7
TOTAL=$((TOTAL + 1))
rc=0
"$DFVM_AS" "$TMPDIR/args_slice.dfasm" --run x y z > "$TMPDIR/args_run.out" 2>&1 || rc=$?
if [ "$rc" = "4" ] && [ "$(tr '\n' ' ' < "$TMPDIR/args_run.out")" = "$TMPDIR/args_slice.dfasm x y z " ]; then
    echo "PASS: args_from_memory"
    PASS=$((PASS + 1))
else
    echo "FAIL: args_from_memory - status $rc: $(cat "$TMPDIR/args_run.out")"
    FAIL=$((FAIL + 1))
fi
compile_fails main_two_slices 'fn main(a: [string], b: [string]) { }' 'line 1: main takes the arguments of the program as one slice of strings, fn main(args: \[string\]), or nothing, fn main(); os_args() gives the same slice anywhere'
compile_fails main_slice_of_numbers 'fn main(
    args: [i64]) { }' 'line 2: main takes the arguments of the program as one slice of strings'
compile_fails main_string 'fn main(arg: string) { }' 'line 1: main takes the arguments of the program as one slice of strings'
compile_fails main_count_and_vector 'fn main(argc: i64, argv: i64) (r: i64) { mut r = argc }' 'line 1: main takes the arguments of the program as a slice of strings, not as their count and the address of their vector: fn main(args: \[string\]), with args.len and args\[i\]'
compile_fails main_count 'fn main(argc: i32) (r: i32) { mut r = argc }' 'line 1: main takes the arguments of the program as a slice of strings, not as their count'
compile_fails main_float_result 'fn main() (r: f64) { mut r = 1.5 }' 'line 1: the result of main is the exit status, a whole number, and this is: f64'
compile_fails main_string_result 'fn main(args: [string]) (r: string) { mut r = args[0] }' 'line 1: the result of main is the exit status, a whole number, and this is: string'
compile_fails os_args_argument 'fn main() (r: i64) { mut r = os_args(1).len }' 'line 1: os_args() takes nothing and gives the arguments of the program, a \[string\]'
compile_fails os_args_one_word 'fn main() (r: i64) { mut r = os_args() }' 'line 1: a slice is two words; use s.ptr or s.len here'
# A line that begins with -, ( or [ is a statement of its own (it went on
# with the line above: `let a = 5` and a line `-1` made a 4, and a line
# `(3)` under `let b = f` called f).  An operator at the end of a line, a
# + at the start of one, and lines inside ( ) and [ ] go on.
compile_and_run "line_starts_and_continues" 'fn f(n: i64) (r: i64) {
    match n {
        0 => mut r = 10
        -1 => mut r = 20
        _ => mut r = 30
    }
}
fn g(x: i64) (r: i64) { mut r = x * 2 }
fn main() (r: i64) {
    let a = 5 -
        1
    let b = (a
        - 2)
    let c = a
        + 1
    let xs = [1, 2,
        -3]
    let d = g(
        4)
    println(a) println(b) println(c) println(xs[2]) println(d)
    println(f(0)) println(f(-1)) println(f(3))
    mut r = 0
}' "4 2 5 -3 8 10 20 30"
compile_fails "line_begins_with_minus" 'fn main() (r: i64) {
    let a = 5
    -1
    println(a)
    mut r = 0
}' "line 3: a line that begins with - is a statement of its own, and nothing uses its value; to go on with the line above, end that line with the -"
compile_fails "line_begins_with_paren" 'fn f(x: i64) (r: i64) { mut r = x }
fn main() (r: i64) {
    let b = f
    (3)
    println(b)
    mut r = 0
}' "line 4: a line that begins with ( is a statement of its own, and nothing uses its value; a call has its ( on the line of its name"
compile_fails "line_begins_with_bracket" 'fn main() (r: i64) {
    let xs = [5, 6, 7]
    let a = xs
    [1]
    println(a.len)
    mut r = 0
}' "line 4: a line that begins with \[ is a statement of its own, and nothing uses its value; an index has its \[ on the line of the value"
compile_fails "line_begins_with_minus_in_loop" 'fn main() (r: i64) {
    let t: i64 = 0
    for i in 0..3 {
        mut t = t + i
        -1
    }
    mut r = t
}' "line 5: a line that begins with - is a statement of its own"

# A match has an arm for every value: one for each variant, true and
# false, or _ (one that ran no arm for a value it had forgotten was silent)
compile_fails "match_fallthrough" \
    'enum C { A, B, C }
fn main() (r: i32) { let x = C match x { A => mut r = 1, B => mut r = 2 } }' \
    "line 2: a match needs an arm for every variant, or _ for the rest; this one has none for: C"
compile_fails "match_numbers_without_rest" \
    'fn main() (r: i64) { let n = 7 match n { 1 => println(1), 2 => println(2) } mut r = 0 }' \
    "line 1: this match has no arm for some values: add the arm _ for them"
compile_fails "match_strings_without_rest" \
    'fn main() (r: i64) { let s: string = "b" match s { "a" => println(1), "b" => println(2) } mut r = 0 }' \
    "line 1: this match has no arm for some values"
compile_fails "match_bool_without_false" \
    'fn main() (r: i64) { let n = 7 match n > 3 { true => println(1) } mut r = 0 }' \
    "line 1: this match has no arm for some values"
compile_and_run "match_every_value" 'enum C { A, B(i64), C }
fn name(c: C) (r: i64) {
    match c {
        A => mut r = 1
        B(v) => mut r = v
        C => mut r = 3
    }
}
fn main() (r: i64) {
    let n = 7
    match n > 3 {
        true => println(1),
        false => println(0)
    }
    match n {
        1 => println(10),
        _ => {}
    }
    let v = match n < 3 { true => 5, false => 6 }
    println(v)
    println(name(A) + name(B(20)) + name(C))
    mut r = 0
}' "1 6 24"

# A value of an enum is its words: the number of its variant, then the
# value that the variant holds (it was the address of new memory, which was
# never given back).  Variants that hold structs, slices and floats, in
# slices, fields, channels and closures, ? and a value of all 0.
compile_and_run "enum_values" 'struct Point { x: i64, y: i64 }
enum Shape { Dot(Point), Line([i64]), Circle(f64), Nothing }
enum Color { Red, Green, Blue }
struct Holder { s: Shape, n: i64 }
fn area(s: Shape) (r: f64) {
    match s {
        Dot(p) => mut r = f64(p.x * p.y),
        Line(xs) => mut r = f64(xs.len),
        Circle(rad) => mut r = rad * rad * 3.0,
        Nothing => mut r = 0.0
    }
}
fn make_shape(k: i64) (r: Shape) {
    if k == 0 { return Dot(Point { x: 3, y: 4 }) }
    if k == 1 { return Line([1, 2, 3, 4, 5]) }
    if k == 2 { return Circle(1.5) }
    Nothing
}
fn half(n: i64) (r: Result) {
    if n % 2 != 0 { return Err("odd") }
    Ok(n / 2)
}
fn quarter(n: i64) (r: Result) {
    let h: i64 = half(n)?
    Ok(half(h)?)
}
fn show(r: Result) {
    match r {
        Ok(v) => println(v),
        Err(e) => {
            let s: string = e
            println(s)
        }
    }
}
fn main() (r: i64) {
    for k in 0..4 {
        println(area(make_shape(k)))
    }
    let shapes: [Shape] = make([Shape], 3)
    mut shapes[1] = Circle(2.0)
    mut shapes[2] = make_shape(0)
    for s in shapes {
        println(area(s))
    }
    let h = Holder { s: Line([7, 8]), n: 5 }
    println(area(h.s))
    let c: Color = Green
    match c {
        Red => println("red"),
        Green => println("green"),
        Blue => println("blue")
    }
    show(quarter(12))
    show(quarter(6))
    show(quarter(5))
    let ch: chan<Shape> = __chan_create(4)
    let ok = __chan_send(ch, Circle(1.0))
    let got: Shape = __chan_recv(ch)
    println(area(got))
    let f = |k: i64| make_shape(k)
    println(area(f(1)))
    let e: Shape
    println(area(e))
    mut r = 0
}' "12.0 5.0 6.75 0.0 0.0 12.0 12.0 2.0 green 3 odd odd 3.0 5.0 0.0"
# ten million Results take no memory
compile_and_run "enum_values_take_no_memory" 'fn parse(c: i64) (r: Result<i64, string>) {
    if c < 0 { return Err("neg") }
    Ok(c)
}
fn main() (r: i64) {
    let t: i64 = 0
    for i in 0..10000000 {
        match parse(i) {
            Ok(v) => mut t = t + v,
            Err(e) => mut t = t - 1
        }
    }
    println(t)
    println(__mem_peak() < 20000000)
    mut r = 0
}' "49999995000000 true"
compile_and_run "enum_through_an_address" 'enum List { Cons(*Cell), Nil }
struct Cell { v: i64, rest: List }
fn sum(l: List) (r: i64) {
    match l {
        Cons(c) => mut r = c.v + sum(c.rest),
        Nil => mut r = 0
    }
}
fn main() (r: i64) {
    let a = make(Cell)
    mut a.v = 5
    mut a.rest = Nil
    let b = make(Cell)
    mut b.v = 7
    mut b.rest = Cons(a)
    println(sum(Cons(b)))
    let e = make(List)
    mut *e = Cons(a)
    println(sum(*e))
    mut r = 0
}' "12 5"
compile_fails "enum_holds_itself" 'enum List { Cons(List), Nil }
fn main() (r: i64) { let l = Nil mut r = 0 }' \
    "line 1: an enum cannot hold itself (a variant may hold its address, \*NAME): List"
compile_fails "enum_from_a_number" 'fn main() (r: i64) {
    let n: i64 = 5
    match n {
        Ok(v) => println(v),
        Err(e) => println(0)
    }
    mut r = 0
}' "line 4: expected i64, and this is Result: Ok"
compile_fails "try_of_a_word_without_type" 'fn g(h: i64) (r: Result<i64, string>) { let x: i64 = __call_fn(h, 1)? Ok(x) }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: ? takes a value whose type is a Result or an Option; give it the type first"

# Function types: fn(T, U) (R) is the type of a function value; a call
# through a parameter, a variable or a result of it is checked and
# converted (a float argument, a float result, a struct); a function of
# another type, and a call through a number, are errors.
compile_and_run "function_types" 'struct Point { x: i64, y: i64 }
fn apply(f: fn(i64) (i64), x: i64) (r: i64) { mut r = f(x) }
fn applyf(f: fn(f64) (f64), x: f64) (r: f64) { mut r = f(x) }
fn twice(x: i64) (r: i64) { mut r = x * 2 }
fn each(xs: [i64], f: fn(i64)) { for x in xs { f(x) } }
fn make_adder(k: i64) (r: fn(i64) (i64)) { mut r = |x: i64| x + k }
fn sum_pts(f: fn(Point) (i64), p: Point) (r: i64) { mut r = f(p) }
fn main() (r: i64) {
    println(apply(twice, 21))
    println(apply(|v: i64| v + 1, 41))
    println(applyf(|v: f64| v / 2.0, 3.0))
    each([1, 2, 3], |v: i64| println(v * 10))
    let add5 = make_adder(5)
    println(add5(37))
    let g: fn(i64) (i64) = twice
    println(g(4))
    println(sum_pts(|p: Point| p.x + p.y, Point { x: 3, y: 4 }))
    let h: fn(f64) (f64) = |v: f64| v * 3.0
    println(applyf(h, 1.5))
    mut r = 0
}' "42 42 1.5 10 20 30 42 8 7 4.5"
compile_fails "function_type_other" 'fn twice(x: i64) (r: i64) { mut r = x * 2 }
fn applyf(f: fn(f64) (f64), x: f64) (r: f64) { mut r = f(x) }
fn main() (r: i64) { println(applyf(twice, 2.0)) mut r = 0 }' \
    "line 3: expected fn(f64) (f64), and this is fn(i64) (i64): applyf"
compile_fails "function_type_without_result" 'fn twice(x: i64) (r: i64) { mut r = x * 2 }
fn main() (r: i64) { let g: fn(i64) = twice mut r = 0 }' \
    "line 2: expected fn(i64), and this is fn(i64) (i64): g"
compile_fails "function_type_arguments" 'fn apply(f: fn(i64, i64) (i64)) (r: i64) { mut r = f(1) }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: wrong number of arguments: f"
compile_fails "call_of_a_number" 'fn apply(f: i64, x: i64) (r: i64) { mut r = f(x) }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: this is a variable of the type i64, not a function; a function value has a function type, such as fn(i64) (i64): f"
compile_fails "function_type_two_results" 'fn apply(f: fn(i64) (i64, i64)) (r: i64) { mut r = 0 }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: a function value gives one result"

# A global string may start with a string literal, set before main runs
# (it was an error); __str_len(0) is 0 (it read at the address 0).
compile_and_run "global_string_literal" 'let g_name: string = "alang"
let g_greet = "hello"
fn show() { println(g_greet) }
fn main() (r: i64) {
    show()
    println(g_name)
    println(__str_len(g_name))
    let none: string = 0
    println(__str_len(none))
    mut g_name = "other"
    println(g_name)
    mut r = 0
}' "hello alang 5 0 other"
compile_fails "global_string_of_other_type" 'let g: i64 = "x"
fn main() (r: i64) { mut r = 0 }' "expected i64, and this is string"

# An import looks next to the importing file, then in the folder the
# compiler runs in, then in $ALANG_HOME; a file is read once, also when two
# paths name it.  The compiler runs in another folder than the project.
TOTAL=$((TOTAL + 1))
mkdir -p "$TMPDIR/imp/src/util" "$TMPDIR/imp/elsewhere"
printf '%s\n' 'import "util/twice.al"' 'import "src/util/twice.al"' 'import "lib/buf.al"' \
    'fn main() (r: i64) {' '    println(twice(21))' '    let b = make(Buf)' '    println(buf_init(b, 8))' '    mut r = 0' '}' > "$TMPDIR/imp/src/main.al"
printf '%s\n' 'import "../helper.al"' 'fn twice(x: i64) (r: i64) { mut r = helper(x) * 2 }' > "$TMPDIR/imp/src/util/twice.al"
printf '%s\n' 'fn helper(x: i64) (r: i64) { mut r = x }' > "$TMPDIR/imp/src/helper.al"
if (cd "$TMPDIR/imp" && ALANG_HOME="$ROOT" $COMPILER src/main.al main.dfasm) > "$TMPDIR/imp.log" 2>&1 \
    && "$DFVM_AS" "$TMPDIR/imp/main.dfasm" "$TMPDIR/imp/main" --exec >> "$TMPDIR/imp.log" 2>&1 \
    && [ "$("$TMPDIR/imp/main" | tr '\n' ' ')" = "42 1 " ]; then
    echo "PASS: imports_next_to_the_file"
    PASS=$((PASS + 1))
else
    echo "FAIL: imports_next_to_the_file - $(cat "$TMPDIR/imp.log")"
    FAIL=$((FAIL + 1))
fi

# The builtins of strings, channels, coroutines, schedulers, waits,
# parallel loops and atomic memory have names without __ for programs; a
# function of the program of such a name comes first; a direct call of a
# builtin gets a warning, once.
compile_and_run "public_names_of_builtins" 'struct Point { x: i64, y: i64 }
coro producer(c: chan<Point>, n: i64) {
    for i in 0..n { let ok = chan_send(c, Point { x: i, y: i * i }) }
    chan_close(c)
}
coro consumer(c: chan<Point>, total: *i64) {
    for p in c { mut *total = *total + p.y }
}
fn main() (r: i64) {
    let c: chan<Point> = chan_new(4)
    let total = make(i64)
    let q = sched_new()
    sched_spawn(q, coro_new(producer, c, 10))
    sched_spawn(q, coro_new(consumer, c, total))
    sched_run(q)
    println(*total)
    let s = str_cat("n=", str_of_int(str_len("abc")))
    println(s)
    println(str_cmp("a", "b"))
    println(str_at(s, 0))
    println(sqrt(16.0))
    let d: chan<i64> = chan_new(2)
    println(chan_try_send(d, 5))
    println(chan_try_recv(d))
    println(atomic_add(total, 1))
    mut r = 0
}' "285 n=3 -1 110 4.0 1 5 285"
compile_and_run "public_name_of_the_program_first" 'fn str_len(s: string) (r: i64) { mut r = 99 }
fn main() (r: i64) { println(str_len("abc")) mut r = 0 }' "99"
compile_warns "builtin_called_directly" 'fn main() (r: i64) { let n = __str_len("abc") mut r = 0 }' \
    "a program does not call builtins itself, but the libraries and the names without __" yes
compile_warns "builtin_not_called" 'fn main() (r: i64) { let n = str_len("abc") mut r = 0 }' \
    "a program does not call builtins itself" no
# io_wait_read(fd) and io_wait_write(fd) are __io_wait(fd, 1) and (fd, 4)
TOTAL=$((TOTAL + 1))
printf '%s\n' 'coro w(fd: i64) { io_wait_read(fd) io_wait_write(fd) }' 'fn main() (r: i64) { mut r = 0 }' > "$TMPDIR/io_wait_names.al"
if $COMPILER "$TMPDIR/io_wait_names.al" "$TMPDIR/io_wait_names.dfasm" > "$TMPDIR/io_wait_names.log" 2>&1 \
    && [ "$(grep -A2 "push_local fd" "$TMPDIR/io_wait_names.dfasm" | grep -c "push_i64 [14]$")" = 2 ]; then
    echo "PASS: io_wait_names"
    PASS=$((PASS + 1))
else
    echo "FAIL: io_wait_names - $(cat "$TMPDIR/io_wait_names.log")"
    FAIL=$((FAIL + 1))
fi
# io_wait_read_for(fd, ms) is __io_wait_until(fd, 1, __clock_ns() +
# ms * 1000000), io_wait_write_until(fd, t) __io_wait_until(fd, 4, t)
TOTAL=$((TOTAL + 1))
printf '%s\n' 'coro w(fd: i64) { let a: i64 = io_wait_read_for(fd, 5) let b: i64 = io_wait_write_until(fd, 7) }' 'fn main() (r: i64) { mut r = 0 }' > "$TMPDIR/io_wait_until_names.al"
if $COMPILER "$TMPDIR/io_wait_until_names.al" "$TMPDIR/io_wait_until_names.dfasm" > "$TMPDIR/io_wait_until_names.log" 2>&1 \
    && [ "$(sed 's/^[[:space:]]*//' "$TMPDIR/io_wait_until_names.dfasm" | grep -v '^\.line' | tr '\n' ' ' | grep -c "push_i64 1 call_builtin clock_ns 0 push_i64 5 push_i64 1000000 i64.mul i64.add call_builtin io_wait_until 3 .*push_i64 4 push_i64 7 call_builtin io_wait_until 3")" = 1 ] \
    && [ ! -s "$TMPDIR/io_wait_until_names.log" ]; then
    echo "PASS: io_wait_until_names"
    PASS=$((PASS + 1))
else
    echo "FAIL: io_wait_until_names - $(cat "$TMPDIR/io_wait_until_names.log")"
    FAIL=$((FAIL + 1))
fi

echo ""
echo "--- Generics: one copy of a generic function for each list of types ---"
# max(3, 7) calls max<i64>, max(2.5, 1.0) max<f64>; a whole number of the
# source takes the type of the other argument (max(a, 1) with an f64 a);
# swap gives two results; zero() takes T from the let; a generic function
# is a function value where the type of the value gives T; count calls
# itself, the same copy.
compile_and_run "generic_functions" 'fn max<T: Comparable>(a: T, b: T) (r: T) {
    if a > b { mut r = a } else { mut r = b }
}
fn first<T>(s: [T]) (r: T) {
    mut r = s[0]
}
fn swap<A, B>(a: A, b: B) (x: B, y: A) {
    mut x = b
    mut y = a
}
fn zero<T: Numeric>() (r: T) {
    mut r = T(0)
}
fn apply<T>(f: fn(T) (T), x: T) (r: T) {
    mut r = f(x)
}
fn twice(x: f64) (r: f64) { mut r = x * 2.0 }
fn count<T>(n: i64, x: T) (r: i64) {
    if n == 0 { mut r = 0 } else { mut r = 1 + count(n - 1, x) }
}
fn main() (r: i64) {
    println(max(3, 7))
    println(max(2.5, 1.0))
    println(max(1.5, 2))
    let a: f64 = 0.25
    println(max(a, 1))
    let s: [f64] = [1.5, 2.5]
    println(first(s))
    println(first(["a", "b"]))
    let (x, y) = swap(1, "two")
    println(x)
    println(y)
    let z: f64 = zero()
    println(z)
    println(apply(twice, 4.0))
    let g: fn(f64, f64) (f64) = max
    println(g(9.0, 3.0))
    println(count(5, "x"))
    let i32v: i32 = 5
    println(max(i32v, i32(9)))
    mut r = 0
}' "7 2.5 2.0 1.0 1.5 a two 1 0.0 8.0 9.0 5 9"
# T in make([T], n), for x in s, T(x), *T, chan<T>, a closure that the
# copy gives, a struct for T, two type parameters.
compile_and_run "generic_functions_slices_closures" 'struct Point { x: i64, y: i64 }
fn fill<T>(n: i64, v: T) (r: [T]) {
    mut r = make([T], n)
    for i in 0..n { mut r[i] = v }
}
fn sum<T: Numeric>(s: [T]) (r: T) {
    mut r = T(0)
    for x in s { mut r = T(r + x) }
}
fn map<T, U>(s: [T], f: fn(T) (U)) (r: [U]) {
    mut r = make([U], s.len)
    for i in 0..s.len { mut r[i] = f(s[i]) }
}
fn half(x: i64) (r: f64) { mut r = f64(x) / 2.0 }
fn px(p: Point) (r: i64) { mut r = p.x }
fn get<T>(p: *T) (r: T) { mut r = *p }
fn pick<T>(c: bool, a: T, b: T) (r: T) {
    if c { mut r = a } else { mut r = b }
}
fn adder<T: Numeric>(k: T) (r: fn(T) (T)) {
    mut r = |x: T| x + k
}
fn send_all<T>(c: chan<T>, v: T, n: i64) {
    for i in 0..n { chan_send(c, v) }
}
fn main() (r: i64) {
    let a = fill(3, 1.5)
    println(sum(a))
    let b: [i32] = fill(4, i32(7))
    println(sum(b))
    let h = map([1, 2, 3], half)
    println(sum(h))
    let ps = fill(2, Point { x: 3, y: 4 })
    println(sum(map(ps, px)))
    let p = make(Point)
    mut p.x = 11
    let q = get(p)
    println(q.x)
    let s = pick(false, "yes", "no")
    println(s)
    let pp = pick(true, Point { x: 1, y: 2 }, Point { x: 5, y: 6 })
    println(pp.y)
    let f = adder(10)
    println(f(5))
    let c: chan<f64> = chan_new(4)
    send_all(c, 2.5, 2)
    println(chan_recv(c) + chan_recv(c))
    mut r = 0
}' "4.5 28 3.0 6 11 no 2 15 5.0"
# coro_new of a generic coroutine makes the copy for the arguments.
compile_and_run "generic_coroutine" 'coro produce<T>(c: chan<T>, v: T, n: i64) {
    for i in 0..n { chan_send(c, v) }
    chan_close(c)
}
fn main() (r: i64) {
    let c: chan<string> = chan_new(8)
    let p = coro_new(produce, c, "hi", 3)
    coro_resume(p)
    println(chan_recv(c))
    println(chan_len(c))
    mut r = 0
}' "hi 2"
# A copy is read after the names of the types are looked up: the structs
# and enums it names, also those declared below it, are the program's.
compile_and_run "generic_named_types" 'fn getx<T>(p: Point, d: T) (r: i64) { p.x }
fn mk<T>(v: T) (r: Point) { Point { x: 1, y: 2 } }
fn pick<T>(c: Color, a: T, b: T) (r: T) {
    match c {
        Red => a,
        Green => b,
    }
}
fn main() (r: i64) {
    let p = Point { x: 3, y: 4 }
    println(getx(p, 1.5))
    let q: Point = mk(7)
    println(q.y)
    println(pick(Green, 1.5, 2.5))
    println(pick(Red, "a", "b"))
    mut r = 0
}
struct Point { x: i64, y: i64 }
enum Color { Red, Green }' "3 2 2.5 a"
# The copies are functions of their own in the DFVM assembly, and the
# template has none.
TOTAL=$((TOTAL + 1))
printf '%s\n' 'fn max<T: Comparable>(a: T, b: T) (r: T) { if a > b { mut r = a } else { mut r = b } }' \
    'fn main() (r: i64) { println(max(1, 2)) println(max(1.5, 0.5)) println(max(1, 2)) mut r = 0 }' > "$TMPDIR/generic_copy_names.al"
if $COMPILER "$TMPDIR/generic_copy_names.al" "$TMPDIR/generic_copy_names.dfasm" > "$TMPDIR/generic_copy_names.log" 2>&1 \
    && [ "$(grep -c '^\.func @max<i64>$' "$TMPDIR/generic_copy_names.dfasm")" = 1 ] \
    && [ "$(grep -c '^\.func @max<f64>$' "$TMPDIR/generic_copy_names.dfasm")" = 1 ] \
    && [ "$(grep -c '^\.func @max$' "$TMPDIR/generic_copy_names.dfasm")" = 0 ]; then
    echo "PASS: generic_copy_names"
    PASS=$((PASS + 1))
else
    echo "FAIL: generic_copy_names - $(cat "$TMPDIR/generic_copy_names.log")"
    FAIL=$((FAIL + 1))
fi
compile_fails "generic_two_types" 'fn max<T: Comparable>(a: T, b: T) (r: T) { if a > b { mut r = a } else { mut r = b } }
fn main() (r: i64) { let a = 1  let b = "x"  let m = max(a, b)  mut r = 0 }' \
    "the type parameter T is i64 by one argument and string by another: max"
compile_fails "generic_type_not_shown" 'fn zero<T: Numeric>() (r: T) { mut r = T(0) }
fn main() (r: i64) { println(zero())  mut r = 0 }' \
    "the arguments do not show the type T of this generic function"
compile_fails "generic_error_in_copy" 'fn low<T>(a: T) (r: i64) { let w: i64 = a  mut r = w & 255 }
fn main() (r: i64) { println(low(300))  println(low(2.5))  mut r = 0 }' \
    "note: line 2: in low<f64>, the copy of the generic function for these types"
compile_fails "generic_error_in_template_once" 'fn bad<T>(a: T) (r: T) { mut r = qq }
fn main() (r: i64) { println(bad(1))  mut r = 0 }' \
    "line 1: undefined variable or function: qq"
compile_fails "generic_value_without_types" 'fn id<T>(a: T) (r: T) { mut r = a }
fn main() (r: i64) { let f = id  mut r = 0 }' \
    "a generic function is called, or taken as a value where a function type gives its types"
compile_fails "generic_kernel_fn" 'kernel fn k<T>(a: T) { }
fn main() (r: i64) { mut r = 0 }' "a kernel fn has no type parameters"
compile_fails "generic_export_fn" 'export fn k<T>(a: T) (r: i64) { mut r = 0 }
fn main() (r: i64) { mut r = 0 }' "an export fn has no type parameters"

echo "--- Generics: copies of generic structs and enums ---"

# Pair<i64, f64> and Option<i64> are structs and enums of their own; a
# value takes its types from its parts or from the place it goes to.
compile_and_run "generic_struct_enum" 'struct Pair<A, B> { a: A, b: B }

fn first<A, B>(p: Pair<A, B>) (r: A) { p.a }
fn swap<A, B>(p: Pair<A, B>) (r: Pair<B, A>) { Pair { a: p.b, b: p.a } }
fn unwrap_or<T>(o: Option<T>, d: T) (r: T) {
    match o {
        Some(v) => v,
        None => d,
    }
}
fn find(s: [i64], x: i64) (r: Option<i64>) {
    for i in 0..s.len {
        if s[i] == x { return Some(i) }
    }
    None
}

fn main() (r: i64) {
    let p = Pair { a: 1, b: 2.5 }
    println(p.a)
    println(p.b)
    let q: Pair<string, f64> = Pair { a: "x", b: 3.0 }
    println(q.a)
    println(first(p))
    println(first(q))
    let w = swap(p)
    println(w.a)
    println(w.b)
    let s = [5, 7, 9]
    println(unwrap_or(find(s, 9), -1))
    println(unwrap_or(find(s, 4), -1))
    let o: Option<f64> = None
    println(unwrap_or(o, 1.5))
    println(unwrap_or(Some("yes"), "no"))
    let n: Option<Option<i64>> = Some(Some(3))
    match n {
        Some(m) => println(unwrap_or(m, 0)),
        None => println("none"),
    }
    mut r = 0
}' "1 2.5 x 1 x 2.5 1 2 -1 1.5 yes 3"
# Fields of two words and of structs, Option of a struct, a list of
# *Node<T>, ? from a Result<i64, string> in a function that gives a
# Result<f64, string>, a channel of Option<i64>.
compile_and_run "generic_types_wide" 'struct Pair<A, B> { a: A, b: B }
struct Box<T> { v: T }
struct Node<T> { v: T, next: *Node<T> }

fn first_of<T>(s: [T]) (r: Option<T>) {
    if s.len == 0 { return None }
    Some(s[0])
}
fn push<T>(head: *Node<T>, v: T) (r: *Node<T>) {
    let n: *Node<T> = make(Node<T>)
    mut n.v = v
    mut n.next = head
    mut r = n
}
fn count<T>(head: *Node<T>) (r: i64) {
    let p = head
    while p != 0 {
        mut r = r + 1
        mut p = p.next
    }
}
fn parse(s: string) (r: Result<i64, string>) {
    if str_len(s) == 0 { return Err("empty") }
    Ok(str_len(s))
}
fn half(s: string) (r: Result<f64, string>) {
    let n = parse(s)?
    Ok(f64(n) / 2.0)
}
fn show(r: Result<f64, string>) {
    match r {
        Ok(v) => println(v),
        Err(e) => println(str_cat("error: ", e)),
    }
}

fn main() (r: i64) {
    let b = Box { v: [1, 2, 3] }
    println(b.v.len)
    println(b.v[2])
    let bp = Box { v: Pair { a: 4, b: "four" } }
    println(bp.v.b)
    let o = Some(Pair { a: 1.5, b: 7 })
    match o {
        Some(p) => println(p.b),
        None => println("none"),
    }
    match first_of([2.5, 3.5]) {
        Some(x) => println(x),
        None => println("none"),
    }
    let e: [string] = make([string], 0)
    match first_of(e) {
        Some(x) => println(x),
        None => println("empty"),
    }
    let h: *Node<string> = 0
    mut h = push(h, "a")
    mut h = push(h, "b")
    println(count(h))
    println(h.next.v)
    show(half("abcde"))
    show(half(""))
    let c: chan<Option<i64>> = chan_new(4)
    chan_send(c, Some(5))
    chan_send(c, None)
    match chan_recv(c) {
        Some(x) => println(x),
        None => println("none"),
    }
    match chan_recv(c) {
        Some(x) => println(x),
        None => println("none"),
    }
    mut r = 0
}' "3 3 four 7 2.5 empty 2 a 2.5 error: empty 5 none"
# The name without types is the template, whose type parameters are one
# word each; a copy goes where it is wanted, and back, word for word.
compile_and_run "generic_types_template" 'struct Pair<A, B> { a: A, b: B }

// the template, as before: one word of no known type
fn old_parse(s: string) (r: Result) {
    if str_len(s) == 0 { return Err("empty") }
    Ok(str_len(s))
}
fn report(r: Result) {
    match r {
        Ok(v) => println(v),
        Err(e) => {
            let text: string = e
            println(text)
        }
    }
}
fn typed(s: string) (r: Result<i64, string>) {
    let n: i64 = old_parse(s)?
    Ok(n * 10)
}
fn sum(p: Pair) (r: i64) {
    let a: i64 = p.a
    let b: i64 = p.b
    mut r = a + b
}

fn main() (r: i64) {
    report(old_parse("abc"))
    report(typed("abcd"))
    report(typed(""))
    let x = Ok(5)
    report(x)
    println(sum(Pair { a: 3, b: 4 }))
    let p: Pair<i64, i64> = Pair { a: 10, b: 20 }
    println(sum(p))
    let q: Pair = Pair { a: 1, b: 2 }
    println(sum(q))
    mut r = 0
}' "3 40 empty 5 7 30 3"
# Copies in generic functions, slices of copies, __size_of, a function
# value, a generic coroutine and a global.
compile_and_run "generic_types_places" 'struct Pair<A, B> { a: A, b: B }

fn wrap<T>(x: T) (r: Option<T>) { Some(x) }
fn get<T>(o: Option<T>, d: T) (r: T) {
    match o {
        Some(v) => v,
        None => d,
    }
}
fn is_some<T>(o: Option<T>) (r: bool) {
    match o {
        Some(v) => true,
        None => false,
    }
}
coro gen<T>(out: chan<Option<T>>, v: T, n: i64) {
    for i in 0..n { chan_send(out, Some(v)) }
    chan_send(out, None)
}
let g_cfg: Pair<i64, f64> = Pair { a: 3, b: 0.5 }

fn main() (r: i64) {
    println(get(wrap(4), 0))
    println(get(wrap("s"), ""))
    let ps: [Pair<i64, f64>] = make([Pair<i64, f64>], 3)
    for i in 0..3 {
        mut ps[i] = Pair { a: i, b: f64(i) * 0.5 }
    }
    println(ps[2].b)
    println(__size_of(Pair<i64, [f64]>))
    let f: fn(Option<i64>, i64) (i64) = get
    println(f(Some(9), 0))
    println(is_some(wrap(1.5)))
    let n: Option<i64> = None
    println(is_some(n))
    let c: chan<Option<string>> = chan_new(8)
    let p = coro_new(gen, c, "x", 2)
    coro_resume(p)
    let k = 0
    while is_some(chan_recv(c)) { mut k = k + 1 }
    println(k)
    println(g_cfg.b)
    mut g_cfg = Pair { a: 7, b: 1.5 }
    println(g_cfg.b)
    println(g_cfg.a)
    mut r = 0
}' "4 s 1.0 24 9 true false 2 0.5 1.5 7"
compile_fails "generic_type_count" 'struct Pair<A, B> { a: A, b: B }
fn main() (r: i64) { let p: Pair<i64> = Pair { a: 1, b: 2 }  mut r = 0 }' \
    "this generic struct takes 2 types in <...>, and here it has 1: Pair"
compile_fails "generic_type_not_generic" 'struct Point { x: i64 }
fn main() (r: i64) { let p: Point<i64> = Point { x: 1 }  mut r = 0 }' \
    "this struct or enum has no type parameters, so its name takes no <...>: Point"
compile_fails "generic_type_unknown" 'fn main() (r: i64) { let p: Foo<i64> = 0  mut r = 0 }' \
    "there is no type of this name: Foo"
compile_fails "generic_type_copies_differ" 'struct Pair<A, B> { a: A, b: B }
fn main() (r: i64) { let p: Pair<i64, f64> = Pair { a: 1, b: 2.0 }  let q: Pair<i64, i64> = p  mut r = 0 }' \
    "expected Pair<i64,i64>, and this is Pair<i64,f64>: q"
compile_fails "generic_variant_value" 'fn main() (r: i64) { let o: Option<i64> = Some("x")  mut r = 0 }' \
    "expected i64, and this is string: Some"
compile_fails "generic_field_type" 'struct Box<T> { v: T }
fn main() (r: i64) { let c = Box { v: "s" }  let y: f64 = c.v  mut r = 0 }' \
    "expected f64, and this is string: y"
compile_fails "generic_match_copy" 'fn main() (r: i64) { let o: Option<i64> = Some(1)  match o { Some(v) => println(v) }  mut r = 0 }' \
    "a match needs an arm for every variant, or _ for the rest; this one has none for: None"
compile_fails "generic_type_no_field" 'struct Pair<A, B> { a: A, b: B }
fn f<T>(p: Pair<T, T>) (r: T) { p.c }
fn main() (r: i64) { mut r = 0 }' "the struct Pair<T,T> has no such field: c"
compile_fails "generic_type_without_end" 'struct W<T> { inner: W<Pair<T, T>> }
struct Pair<A, B> { a: A, b: B }
fn main() (r: i64) { let w: *W<i64> = 0  mut r = 0 }' \
    "with a name of more than 1000 bytes: does it hold itself with a larger type each time?"
compile_fails "generic_type_holds_itself" 'struct L<T> { v: T, next: L<T> }
fn main() (r: i64) { let w: *L<i64> = make(L<i64>)  mut r = 0 }' \
    "a struct cannot hold itself (a field of type \*NAME holds its address): L<i64>"

# A copy of a generic struct that only a copy of a generic function names
# (Stack<string> here) has the offsets of its fields where main reads
# them, before any make of it was written (they were all 0).
compile_and_run "generic_struct_first_in_copy" 'struct Stack<T> { items: [T], n: i64 }
fn conv<T, U>(s: T, u: U) (r: *Stack<T>) {
    mut r = make(Stack<T>)
    mut r.n = 4
}
fn main() (r: i64) {
    let t = conv("x", 1)
    println(t.n)
    println(t.items.len)
    mut r = 0
}' "4 0"

echo "--- Generics: constraints of type parameters ---"
compile_and_run "generic_constraints" 'struct Box<T: Display> { v: T }
fn max<T: Comparable>(a: T, b: T) (r: T) { if a > b { mut r = a } else { mut r = b } }
fn sum<T: Numeric>(s: [T]) (r: T) {
    mut r = T(0)
    for x in s { mut r = r + x }
}
fn count_of<T: Hashable>(s: [T], x: T) (r: i64) {
    for y in s {
        if y == x { mut r = r + 1 }
    }
}
fn show<T: Display>(x: T) {
    print("[")
    print(x)
    println("]")
}
fn low_bits<T: Numeric + Hashable>(x: T) (r: T) { x & T(255) }
fn show_box<T: Display>(b: Box<T>) { show(b.v) }
fn biggest<T: Comparable + Display>(s: [T]) {
    let m = s[0]
    for x in s { mut m = max(m, x) }
    show(m)
}
fn twice<U: Numeric>(a: U) (r: U) { max(a, a + a) }
fn main() (r: i64) {
    println(max(3, 7))
    println(max(1.5, 0.5))
    println(sum([1, 2, 3]))
    println(sum([0.5, 0.25]))
    println(count_of(["a", "b", "a"], "a"))
    println(count_of([true, false], true))
    show(5)
    show("s")
    show(2.5)
    show(true)
    println(low_bits(0x1234))
    show_box(Box { v: "boxed" })
    biggest([3, 9, 4])
    println(twice(2.25))
    mut r = 0
}' "7 1.5 6 0.75 2 1 [5] [s] [2.5] [true] 52 [boxed] [9] 4.5"
compile_fails "generic_constraint_order" 'fn less<T>(a: T, b: T) (r: bool) { a < b }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: the type parameter T may be a type without an order (< <= > >=); its constraints say what it has, as in <T: Comparable>"
compile_fails "generic_constraint_print" 'fn show<T>(a: T) { println(a) }
fn main() (r: i64) { mut r = 0 }' \
    "the type parameter T may be a type without print and println; its constraints say what it has, as in <T: Display>"
compile_fails "generic_constraint_rest" 'fn odd<T: Numeric>(a: T) (r: bool) { a % T(2) == T(1) }
fn main() (r: i64) { mut r = 0 }' \
    "the type parameter T may be a type without % (a float has none); its constraints say what it has, as in <T: Numeric + Hashable>"
compile_fails "generic_constraint_minus" 'fn neg<T: Hashable>(a: T) (r: T) { -a }
fn main() (r: i64) { mut r = 0 }' \
    "the type parameter T may be a type without -; its constraints say what it has, as in <T: Numeric>"
compile_fails "generic_constraint_struct_eq" 'struct Pair<A, B> { a: A, b: B }
fn same<T: Hashable>(p: Pair<T, T>) (r: bool) { p == p }
fn main() (r: i64) { mut r = 0 }' "a value of the type Pair<T,T> has no == and !="
compile_fails "generic_constraint_call" 'struct Point { x: i64 }
fn max<T: Comparable>(a: T, b: T) (r: T) { if a > b { mut r = a } else { mut r = b } }
fn main() (r: i64) { let p = max(Point { x: 1 }, Point { x: 2 })  mut r = 0 }' \
    "line 3: the type parameter T is Comparable, and Point is not: max"
compile_fails "generic_constraint_string" 'fn max<T: Comparable>(a: T, b: T) (r: T) { if a > b { mut r = a } else { mut r = b } }
fn main() (r: i64) { println(max("a", "b"))  mut r = 0 }' \
    "the type parameter T is Comparable, and string is not: max"
compile_fails "generic_constraint_float" 'fn has<T: Hashable>(s: [T], x: T) (r: bool) { for y in s { if y == x { mut r = true } } }
fn main() (r: i64) { println(has([1.5], 1.5))  mut r = 0 }' \
    "the type parameter T is Hashable, and f64 is not: has"
compile_fails "generic_constraint_value" 'fn sum<T: Numeric>(s: [T]) (r: T) { mut r = T(0)  for x in s { mut r = r + x } }
fn main() (r: i64) { let f: fn([string]) (string) = sum  mut r = 0 }' \
    "the type parameter T is Numeric, and string is not: sum"
compile_fails "generic_constraint_both" 'fn key<T: Comparable + Hashable>(a: T) (r: i64) { 0 }
fn main() (r: i64) { println(key(true))  mut r = 0 }' \
    "the type parameter T is Comparable, and bool is not: key"
compile_fails "generic_constraint_comparable" 'fn add<T: Comparable>(a: T, b: T) (r: T) { a + b }
fn main() (r: i64) { mut r = 0 }' \
    "the type parameter T may be a type without +; its constraints say what it has, as in <T: Numeric>"
compile_fails "generic_constraint_not" 'fn flip<T: Comparable + Hashable>(a: T) (r: T) { !a }
fn main() (r: i64) { mut r = 0 }' \
    "the type parameter T may be a type without !; its constraints say what it has, as in <T: Numeric + Hashable>"
compile_fails "generic_constraint_implies" 'fn sum2<U: Numeric>(a: U, b: U) (r: U) { a + b }
fn twice<T: Comparable>(a: T) (r: T) { sum2(a, a) }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: the type parameter U is Numeric, and T here is a type parameter whose constraints do not say so: sum2"
compile_fails "generic_constraint_unknown" 'fn f<T: Ord>(a: T) { }
fn main() (r: i64) { mut r = 0 }' "a constraint is Numeric, Comparable, Hashable or Display: Ord"
compile_fails "generic_constraint_type" 'struct Box<T: Display> { v: T }
struct Point { x: i64 }
fn main() (r: i64) { let b: Box<Point> = Box { v: Point { x: 1 } }  mut r = 0 }' \
    "line 3: the type parameter T is Display, and Point is not: Box"
compile_fails "generic_constraint_variant" 'enum Opt<T: Hashable> { Has(T), Empty }
fn main() (r: i64) { let o = Has(1.5)  mut r = 0 }' \
    "the type parameter T is Hashable, and f64 is not: Opt"
compile_fails "generic_constraint_in_generic" 'fn max<T: Comparable>(a: T, b: T) (r: T) { if a > b { mut r = a } else { mut r = b } }
fn pick<T>(a: T, b: T) (r: T) { max(a, b) }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: the type parameter T is Comparable, and T here is a type parameter whose constraints do not say so: max"
compile_fails "generic_constraint_in_type" 'struct Box<T: Display> { v: T }
struct Wrap<U> { b: Box<U> }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: the type parameter T is Display, and U here is a type parameter whose constraints do not say so: Box"
compile_fails "generic_constraint_in_value" 'enum Opt<T: Hashable> { Has(T), Empty }
fn wrap<T>(x: T) (r: i64) { let o = Has(x)  0 }
fn main() (r: i64) { mut r = 0 }' \
    "the type parameter T is Hashable, and T here is a type parameter whose constraints do not say so: Opt"
compile_and_run "generic_secret_copies" 'fn choose<T: Numeric + Hashable>(k: T, a: T, b: T) (r: T)
    secret k
{
    let m = T(0) - (k & T(1))
    mut r = (a & m) | (b & !m)
}
fn main() (r: i64) {
    println(public(choose(1, 20, 30)))
    println(public(choose(0, 20, 30)))
    mut r = 0
}' "20 30"
compile_fails "generic_secret_in_copy" 'fn pick<T: Numeric>(k: T, a: T, b: T) (r: T)
    secret k
{
    if k > T(0) { mut r = a } else { mut r = b }
}
fn main() (r: i64) {
    println(public(pick(1, 2, 3)))
    mut r = 0
}' "line 4: an if on a secret, in pick<i64>"

# A call of a generic function in a template gives its result with the
# types of the arguments and of the place: [K] for one(x) of a K, [V] for
# room(n) where a [V] goes (it was [T], of the callee, before).
compile_and_run "generic_call_in_template" 'fn one<T>(x: T) (r: [T]) { let s = make([T], 1) mut s[0] = x mut r = s }
fn room<T>(n: i64) (r: [T]) { make([T], n) }
fn wrap<K>(x: K) (r: [K]) { one(x) }
fn zeros<V: Numeric>(n: i64) (r: [V]) { let s: [V] = room(n) mut r = s }
fn opt<T>(x: T) (r: Option<T>) { Some(x) }
fn both<A, B>(a: A, b: B) (r: bool) { is_some(opt(a)) && is_some(opt(b)) }
fn main() (r: i64) {
    println(wrap("a")[0])
    let z: [f64] = zeros(3)
    println(z.len)
    println(both(1, "x"))
    mut r = 0
}' "a 3 true"

echo "--- hash(x) and region_arena() ---"
# hash(x) of a whole number, a bool or a string, and of a type parameter
# that is Hashable: equal values, equal hashes (lib/map.al)
compile_and_run "hash_values" 'fn h<K: Hashable>(k: K) (r: u64) { hash(k) }
fn main() (r: i64) {
    println(hash(0))
    println(hash(1))
    println(hash("abc"))
    println(h("abc") == hash(str_cat("ab", "c")))
    println(h(true) == hash(1))
    let b: u8 = 200
    println(hash(b) == h(200))
    println(hash("abc") != hash("abd"))
    mut r = 0
}' "0 11400714820970677676 5083123609469754586 true true true true"
compile_fails "hash_float" 'fn main() (r: i64) { println(hash(1.5)) mut r = 0 }' \
    "line 1: hash(x) is of a whole number, a bool or a string (Hashable), and this is: a float"
compile_fails "hash_struct" 'struct P { x: i64 }
fn main() (r: i64) { println(hash(P { x: 1 })) mut r = 0 }' \
    "line 2: hash(x) is of a whole number, a bool or a string (Hashable), and this is: P"
compile_fails "hash_two_values" 'fn main() (r: i64) { println(hash(1, 2)) mut r = 0 }' \
    "line 1: hash(x) takes one value"
compile_fails "hash_not_hashable" 'fn h<T: Display>(x: T) (r: u64) { hash(x) }
fn main() (r: i64) { println(h(1)) mut r = 0 }' \
    "line 1: the type parameter T may be a type without a hash (hash(x)); its constraints say what it has, as in <T: Hashable>"
# region_arena(): the arena of the region block around it, which a
# library takes memory from (lib/vec.al)
compile_and_run "region_arena_works" 'fn take(a: *u8, n: i64) (r: i64) { __arena_take(i64(a), n) }
fn main() (r: i64) {
    let n = 0
    region {
        let a = region_arena()
        let p = take(a, 64)
        __mem_store(p, 42)
        mut n = __mem_load(p)
        region { mut n = n + i64(region_arena() != a) }
    }
    println(n)
    mut r = 0
}' "43"
compile_fails "region_arena_outside" 'fn main() (r: i64) { let a = region_arena() mut r = 0 }' \
    "line 1: region_arena() stands in a region { } block, whose arena it gives"
compile_fails "region_arena_closure" 'fn main() (r: i64) {
    region { let f = || region_arena() }
    mut r = 0
}' "line 2: region_arena() stands in a region { } block, whose arena it gives (a closure in the block has none)"
compile_fails "region_arena_argument" 'fn main() (r: i64) { region { let a = region_arena(1) } mut r = 0 }' \
    "line 1: region_arena() takes nothing"
region_error arena_leaves 'let keep: *u8 = 0
region { let a = region_arena() mut keep = a }' 'line 4: .*so it cannot go into a variable from outside the region'

echo "--- Methods: impl blocks, x.f() and T::f() ---"
# impl T { ... } holds the functions T.f of a struct or an enum: x.f(a)
# calls the one whose first parameter is self, with x, &x (self: *T, x a
# place in memory) or *x (self a value, x an address); T::f(a) calls any.
# impl<T> Stack<T>: generic, with a method of its own type parameter U;
# Self; a function value Point::len2.
compile_and_run "methods" 'struct Point { x: i64, y: i64 }

impl Point {
    fn origin() (r: Point) { Point { x: 0, y: 0 } }
    fn len2(self) (r: i64) { self.x * self.x + self.y * self.y }
    fn move_by(self: *Point, dx: i64, dy: i64) {
        mut self.x = self.x + dx
        mut self.y = self.y + dy
    }
    fn plus(self, o: Self) (r: Self) { Point { x: self.x + o.x, y: self.y + o.y } }
}

struct Stack<T> { items: [T], n: i64 }

impl<T> Stack<T> {
    fn new() (r: *Stack<T>) { make(Stack<T>) }
    fn push(self: *Stack<T>, x: T) {
        if self.n == self.items.len {
            let ys = make([T], self.n * 2 + 4)
            for i in 0..self.n { mut ys[i] = self.items[i] }
            mut self.items = ys
        }
        mut self.items[self.n] = x
        mut self.n = self.n + 1
    }
    fn top(self: *Self) (r: Option<T>) {
        if self.n == 0 { return None }
        mut r = Some(self.items[self.n - 1])
    }
    fn size(self: Stack<T>) (r: i64) { self.n }
    fn map<U>(self: *Stack<T>, f: fn(T) (U)) (r: *Stack<U>) {
        mut r = Stack::new()
        for i in 0..self.n { r.push(f(self.items[i])) }
    }
}

enum Shape { Circle(i64), Square(i64) }

impl Shape {
    fn area(self) (r: i64) {
        match self {
            Circle(d) => 3 * d * d,
            Square(s) => s * s,
        }
    }
}

fn main() {
    let p = Point { x: 3, y: 4 }
    println(p.len2())
    let q = make(Point)
    q.move_by(1, 2)
    q.move_by(1, 2)
    println(q.len2())
    println(Point::origin().plus(p).x)
    let s: *Stack<string> = Stack::new()
    s.push("a")
    s.push("b")
    println(unwrap_or(s.top(), "none"))
    println(s.size())
    let t = s.map(|x: string| str_len(x) + 10)
    println(unwrap_or(t.top(), 0))
    println(Circle(2).area() + Square(3).area())
    let ps = make([Point], 2)
    ps[1].move_by(5, 5)
    println(ps[1].len2())
    let f = Point::len2
    println(f(p))
}' "25 20 3 b 2 11 21 50 25"
# a method of several results, contracts on methods, a field of a struct
# behind an address as self (&h.acc), a test fn that calls methods
compile_and_run "methods_results_contracts" 'struct Acc { total: i64, n: i64 }

impl Acc {
    fn add(self: *Acc, x: i64)
        requires x >= 0
    {
        mut self.total = self.total + x
        mut self.n = self.n + 1
    }
    fn both(self) (sum: i64, count: i64) {
        mut sum = self.total
        mut count = self.n
    }
    fn mean(self) (r: i64)
        requires self.n > 0
    {
        self.total / self.n
    }
}

struct Holder { acc: Acc, name: string }

fn main() {
    let h = make(Holder)
    h.acc.add(5)
    h.acc.add(7)
    let (s, c) = h.acc.both()
    println(s)
    println(c)
    println(h.acc.mean())
    let a = *h
    println(a.acc.mean())
}

test fn adds() {
    let a = make(Acc)
    a.add(2)
    assert(a.mean() == 2)
}' "12 2 6 6"
# the prelude has Option and Result methods: o.unwrap_or(d), x.is_ok(), ...
compile_and_run "methods_of_the_prelude" 'fn find(xs: [i64], x: i64) (r: Option<i64>) {
    for i in 0..xs.len { if xs[i] == x { return Some(i) } }
    None
}
fn half(n: i64) (r: Result<i64, string>) {
    if n % 2 == 1 { return Err("odd") }
    Ok(n / 2)
}
fn main() {
    println(find([5, 7, 9], 7).unwrap_or(-1))
    println(find([5, 7, 9], 8).unwrap_or(-1))
    println(find([5, 7, 9], 9).is_some())
    println(half(3).is_err())
    println(half(4).map_err(|e: string| str_len(e)).is_ok())
    println(is_ok(find([1], 2).ok_or("none")))
}' "1 -1 true true true false"
# impl is a name everywhere but in front of a type at the top of a file
compile_and_run "impl_as_a_name" 'struct P { impl: i64 }
fn impl_of(impl: i64) (r: i64) { impl * 2 }
fn main() (r: i64) {
    let impl = 21
    println(impl_of(impl))
    println(P { impl: 5 }.impl)
    mut r = 0
}' "42 5"
compile_fails "method_value_without_address" 'struct P { x: i64 }
impl P { fn inc(self: *P) { mut self.x = self.x + 1 } }
fn main() (r: i64) { let p = P { x: 1 } p.inc() mut r = 0 }' \
    "line 3: P.inc takes self as an address, and this P is a value with no address"
compile_fails "method_unknown" 'struct P { x: i64 }
fn main() (r: i64) { let p = P { x: 1 } println(p.nope()) mut r = 0 }' \
    "line 2: the type P has no function nope in an impl block (impl P { fn nope(self, ...) ... })"
compile_fails "method_without_self" 'struct P { x: i64 }
impl P { fn make() (r: P) { P { x: 1 } } }
fn main() (r: i64) { let p = P { x: 1 } let q = p.make() mut r = 0 }' \
    "line 3: P::make takes no self, so it is called as P::make(...)"
compile_fails "method_of_a_number" 'fn main() (r: i64) { let x = 3 println(x.f()) mut r = 0 }' \
    "line 1: x.f(...) calls a function of the impl block of the type of x, a struct or an enum, and this is: i64"
compile_fails "impl_function_unknown" 'struct P { x: i64 }
fn main() (r: i64) { let p = P::nope() mut r = 0 }' \
    "line 2: the type P has no function nope in an impl block (impl P { fn nope(...) ... })"
compile_fails "impl_unknown_type" 'impl Nope { fn f(self) { } }
fn main() (r: i64) { mut r = 0 }' "line 1: there is no type of this name: Nope"
compile_fails "impl_generic_without_parameters" 'struct S<T> { v: T }
impl S { fn f(self) { } }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: the impl block of a generic struct or enum has its type parameters, and the type names them in their order: impl<T> NAME<T> { ... }: S"
compile_fails "impl_generic_of_a_copy" 'struct S<T> { v: T }
impl<T> S<i64> { fn f(self) { } }
fn main() (r: i64) { mut r = 0 }' "line 2: the impl block of a generic struct or enum has its type parameters"
compile_fails "impl_parameters_of_a_plain_struct" 'struct P { x: i64 }
impl<T> P { fn f(self) { } }
fn main() (r: i64) { mut r = 0 }' "line 2: this struct or enum has no type parameters, so its impl block has none: P"
compile_fails "impl_of_a_number" 'impl i64 { fn f(self) { } }
fn main() (r: i64) { mut r = 0 }' \
    "line 1: an impl block holds the functions of a struct or an enum of the program, and this is: i64"
compile_fails "impl_function_twice" 'struct P { x: i64 }
impl P { fn f(self) { } }
impl P { fn f(self) { } }
fn main() (r: i64) { mut r = 0 }' "line 3: defined twice: P.f"
compile_fails "impl_holds_functions" 'struct P { x: i64 }
impl P { let x = 3 }
fn main() (r: i64) { mut r = 0 }' "line 2: an impl block holds functions: expected fn or }, not: let"
compile_fails "impl_type_parameter_twice" 'struct S<T> { v: T }
impl<T> S<T> { fn f<T>(self) { } }
fn main() (r: i64) { mut r = 0 }' "line 2: there is a type parameter of this name already (of the impl block or of this list): T"
compile_fails "method_arguments" 'struct P { x: i64 }
impl P { fn f(self, a: i64) (r: i64) { a } }
fn main() (r: i64) { let p = P { x: 1 } println(p.f(1 2)) mut r = 0 }' "line 3: expected , or ) in the arguments of: f"
# Self { ... } and Self::f in an impl block, also of a generic struct
compile_and_run "methods_self" 'struct X<T> { a: T }
impl<T> X<T> {
    fn new(v: T) (r: Self) { Self { a: v } }
    fn twice(v: T) (r: *Self) { mut r = make(X<T>) mut *r = Self::new(v) }
    fn get(self: *X<T>) (r: T) { self.a }
    fn get2(self: X<T>) (r: T) { self.a }
}
fn main() (r: i64) {
    let x: X<string> = X::new("z")
    println(x.get2())
    let p: *X<f64> = X::twice(2.5)
    println(p.get())
    mut r = 0
}' "z 2.5"
compile_fails "method_self_of_another_type" 'struct X { a: i64 }
impl X { fn f(self: i64) { } }
fn main() (r: i64) { mut r = 0 }' \
    "line 2: self is a value of the type of the impl block or its address: self, self: Self or self: \*Self, and this is: i64"
compile_fails "impl_path_without_name" 'struct P { x: i64 }
fn main() (r: i64) { let p = P::(1) mut r = 0 }' "line 2: expected the name of a function after ::"

# const NAME = VALUE and const NAME: TYPE = VALUE at the top of a file: a
# name for a value, which is that value wherever the name stands (parser.al,
# "Constants and globals").  A whole number, a character, true or false, a
# float, a string, an expression of whole numbers and of the constants
# above it; in the value of a global and of another constant; one that is
# declared further down, in the body of a function; as the pattern of a
# match; in an imported file; in a generic function, a kernel fn and a
# contract.  const is still a name everywhere else.
echo ""
echo "--- Constants ---"
mkdir -p /tmp/alang_test_mod
printf '%s\n' 'const LIB_BASE = 100' 'const LIB_NAME = "lib"' \
    'fn lib_next(x: i64) (r: i64) { mut r = x + LIB_BASE + APP_STEP }' > /tmp/alang_test_mod/consts.al
compile_and_run "const_values" \
    'const LIMIT = 10
const WIDE = LIMIT * 4 + 2
const NL = '"'"'\n'"'"'
const ON = true
const NAME = "alang"
const PI = 3.25
const NEG = 0 - 7
const ALL = 0xffffffffffffffff
let g_count: i64 = WIDE + 1
let g_rate: f64 = PI
fn main() (r: i64) {
    println(LIMIT) println(WIDE) println(NL)
    if ON { println("on") }
    if !ON { println("off") }
    println(NAME) println(PI + 1.0) println(NEG)
    println(g_count) println(g_rate)
    println(LATER)
    let m: u64 = ALL
    println(m >> 60)
    let xs = [LIMIT, WIDE, LATER]
    println(xs[1] + xs[2])
    let const = 3
    println(const + LIMIT)
    mut r = 0
}
const LATER = 99' "10 42 10 on alang 4.25 -7 43 3.25 99 15 141 13"
compile_and_run "const_types" \
    'const SMALL: u8 = 200
const PORT: u16 = 8080
const HALF: f32 = 0.5
const ONE: f64 = 1
const ALIAS = SMALL
const TOP: u64 = 1 << 63
const YES: bool = true
const WORD: string = "word"
let g_half: f32 = HALF
let g_small: i64 = SMALL + 1
fn main() (r: i64) {
    let b: u8 = SMALL
    let p: u16 = PORT
    let a: u8 = ALIAS
    let t: u64 = TOP
    println(b) println(p) println(HALF) println(ONE + 0.5) println(a)
    println(g_half) println(g_small) println(t >> 60)
    if YES { println(WORD) }
    mut r = 0
}' "200 8080 0.5 1.5 200 0.5 201 8 word"
compile_and_run "const_match" \
    'const SMALL = 1
const NAME = "big"
fn kind(k: i64) (r: string) {
    match k {
        SMALL => { mut r = "small" }
        LARGE => { mut r = "large" }
        _ => { mut r = "other" }
    }
}
fn word(s: string) (r: i64) {
    match s {
        NAME => { mut r = 1 }
        _ => { mut r = 0 }
    }
}
fn main() (r: i64) {
    println(kind(1)) println(kind(7)) println(kind(2))
    println(word("big")) println(word("small"))
    mut r = 0
}
const LARGE = 7' "small large other 1 0"
compile_and_run "const_import" \
    'import "/tmp/alang_test_mod/consts.al"
const APP_STEP = LIB_BASE / 50
fn main() (r: i64) { println(lib_next(1)) println(LIB_NAME) mut r = 0 }' \
    "103 lib"
compile_and_run "const_generic_kernel_contract" \
    'const N: i32 = 4
fn biggest<T: Comparable>(a: T, b: T) (r: T) { mut r = a  if b > a { mut r = b }  if BASE > 1000 { mut r = a } }
kernel fn ksum(xs: [i64], n: i64) (r: i64) {
    let i = 0
    while i < n { mut r = r + xs[i] * SCALE  mut i = i + 1 }
}
const SCALE = 3
const BASE = 100
fn clamp(x: i64) (r: i64)
    requires x >= 0
    ensures r <= BASE
{
    mut r = x
    if r > BASE { mut r = BASE }
}
fn main() (r: i64) {
    println(biggest(3, N)) println(biggest(2.5, 1.5))
    println(ksum([1, 2, 3], 3)) println(clamp(500))
    mut r = 0
}' "4 2.5 18 100"
const_error() {
    compile_fails "const_$1" "$2" "$3"
}
const_error changed 'const N = 5
fn main() (r: i64) { mut N = 6  mut r = 0 }' \
    "error: line 2: a constant cannot be changed (let declares a variable): N"
const_error variable 'const N = 5
fn main() (r: i64) { let N = 6  mut r = N }' \
    "error: line 2: there is a constant of this name, and a variable needs another one: N"
const_error parameter 'const N = 5
fn f(N: i64) (r: i64) { mut r = N }
fn main() (r: i64) { mut r = f(1) }' \
    "error: line 2: there is a constant of this name, and a variable needs another one: N"
const_error twice 'const N = 5
const N = 6
fn main() (r: i64) { mut r = 0 }' \
    "error: line 2: there is a constant of this name already: N"
const_error call 'fn f() (r: i64) { mut r = 1 }
const N = f()
fn main() (r: i64) { mut r = 0 }' \
    "error: line 2: the value of a constant is a number, true or false, a string, or an expression of whole numbers and of constants declared above it: N"
const_error of_global 'let g: i64 = 3
const N = g + 1
fn main() (r: i64) { mut r = 0 }' \
    "error: line 2: the value of a constant is a number"
const_error divides_by_zero 'const N = 5 / 0
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: the value of a constant divides by zero: N"
const_error float_expression 'const N = 1.5 * 2
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: a constant that is a float is one float literal"
const_error too_large 'const N: u8 = 256
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: this number does not fit in the type u8: N"
const_error f32_too_large 'const F: f32 = 1e300
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: the value is too large for an f32: F"
const_error bool_of_number 'const N: bool = 1
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: expected bool, and this is a whole number: N"
const_error string_of_number 'const N: string = 5
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: expected string, and this is a whole number: N"
const_error struct_type 'struct P { x: i64 }
const N: P = 5
fn main() (r: i64) { mut r = 0 }' \
    "error: line 2: a constant is a number, a bool or a string, and this type is none of them: P"
const_error no_value 'const N
fn main() (r: i64) { mut r = 0 }' \
    "expected = VALUE after the name of a constant"
const_error word_as_name 'const if = 5
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: a constant needs a name that is not a word of the language"
const_error true_as_name 'const true = 5
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: a constant needs a name that is not a word of the language (such as in or loop): true"
const_error no_name 'const _ = 5
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: a constant needs a name: _ is the name of nothing"
const_error function_name 'const f = 5
fn f() (r: i64) { mut r = 1 }
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: there is a function of this name, and a constant needs another one: f"
const_error global_name 'const g = 5
let g: i64 = 1
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: there is a global of this name, and a constant needs another one: g"
const_error variant_name 'const A = 5
enum E { A, B }
fn main() (r: i64) { mut r = 0 }' \
    "error: line 1: there is a value of an enum of this name, and a constant needs another one: A"
const_error in_function 'fn main() (r: i64) {
    const N = 5
    mut r = N }' \
    "error: line 2: a constant is declared at the top of a file, outside the functions"
const_error global_before 'let g: i64 = N
const N = 5
fn main() (r: i64) { mut r = g }' \
    "the initial value of a global must be a constant: g"
const_error use_too_large 'const BIG = 300
fn main() (r: i64) { let b: u8 = BIG  mut r = b }' \
    "error: line 2: this number does not fit in the type u8: b"
const_error use_negative 'const NEG = 0 - 5
fn main() (r: i64) { let b: u64 = NEG  mut r = 0 }' \
    "error: line 2: a u64 is never negative: b"
const_error use_type 'const PORT: u16 = 8080
fn main() (r: i64) { let b: u8 = PORT  mut r = b }' \
    "error: line 2: a value of the type u16 may not fit in u8"
const_error no_address 'const N = 5
fn main() (r: i64) { let p = &N  mut r = 0 }' \
    "error: line 2: & takes a place in memory"

echo "--- Formatting ---"
# format("...{x}...") gives a new string with the values of the names in
# its braces (a name, a field of one, or nothing for the next value after
# the text), each with an optional spec as in Rust; buf_format writes the
# same into a Buf of lib/buf.al; print and println of a format write it
# without a string.  The compiler checks the names and the types.
compile_and_run "format_names" 'struct Point { x: i64, y: f64 }
struct Line { from: Point, name: string }
fn main() (r: i64) {
    let n = 42
    let name = "Ada"
    let p = make(Point)
    mut p.x = 7
    mut p.y = 2.5
    let l = Line { from: Point { x: 1, y: 0.5 }, name: "l1" }
    let s = format("n = {n}, name = {name}, p = ({p.x}, {p.y}), {l.name} from {l.from.x}")
    println(s)
    println(format("{} and {}: {{braces}} {n}", n + 1, "two"))
    println(format("no values"))
    print(format("{n}"))
    print(format(" "))
    println(format("{}", 0.1 + 0.2))
    println(format("{}{}", true, false))
    mut r = 0
}' 'n = 42, name = Ada, p = (7, 2.5), l1 from 1
43 and two: {braces} 42
no values
42 0.30000000000000004
truefalse' exact
# A parameter of a closure without a type is a word: format writes it as
# println does, a whole number (it once wrote nothing).
compile_and_run "format_closure_parameter" 'fn apply(f: i64, x: i64) {
    let r = __call_fn(f, x)
}
fn main() (r: i64) {
    apply(|kind| println(format("kind {kind}")), 7)
    apply(|kind| {
        let k = kind
        println(format("k {k:03}"))
    }, 8)
    mut r = 0
}' 'kind 7
k 008' exact
compile_and_run "format_whole_numbers" 'fn main() (r: i64) {
    let n = 42
    let m = -42
    let small: i8 = -1
    let half: i32 = -2
    let byte: u8 = 200
    let big: u64 = 18446744073709551615
    let low = -9223372036854775807 - 1
    println(format("[{n:5}][{n:<5}][{n:^5}][{n:>5}][{n:05}][{m:05}][{n:+}][{m:+}]"))
    println(format("[{n:*^7}][{n:-<6}][{m:x>6}][{n:é>4}]"))
    println(format("[{n:x}][{n:X}][{n:o}][{n:b}][{n:#x}][{n:#X}][{n:#o}][{n:#b}][{n:#010x}][{n:+#x}]"))
    println(format("[{small:x}][{half:X}][{byte:x}][{m:x}][{big}][{big:x}][{low}][{byte:08b}]"))
    mut r = 0
}' '[   42][42   ][ 42  ][   42][00042][-0042][+42][-42]
[**42***][42----][xxx-42][éé42]
[2a][2A][52][101010][0x2a][0x2A][0o52][0b101010][0x0000002a][+0x2a]
[ff][FFFFFFFE][c8][ffffffffffffffd6][18446744073709551615][ffffffffffffffff][-9223372036854775808][11001000]' exact
compile_and_run "format_floats" 'fn main() (r: i64) {
    let x = 3.14159265
    let third = f32(1) / 3
    let inf = 1.0 / 0.0
    let nan = 0.0 / 0.0
    let nz = -0.0
    println(format("[{x}][{x:.3}][{x:10.2}][{x:<10.4}][{x:+.1}][{x:09.3}][{x:.0}]"))
    println(format("[{third}][{third:.10}][{inf}][{inf:08.2}][{nan:6}][{nz:.2}][{nz}]"))
    let tricky = [0.125, 0.375, 2.675, 1.005, 0.15, 0.25, 0.35, 2.5, 3.5, -0.5, 9.995]
    let digits = [2, 2, 2, 2, 1, 1, 1, 0, 0, 0, 2]
    for i in 0..tricky.len {
        let v = tricky[i]
        if digits[i] == 0 { print(format("{v:.0} ")) }
        if digits[i] == 1 { print(format("{v:.1} ")) }
        if digits[i] == 2 { print(format("{v:.2} ")) }
    }
    println(format(""))
    let tiny = 5e-324
    let huge = 1.7976931348623157e308
    let tenth = 0.1
    let e22 = 1e22
    println(format("{tiny:.3} {tenth:.20} {e22:.1}"))
    println(format("{huge:.0}"))
    mut r = 0
}' '[3.14159265][3.142][      3.14][3.1416    ][+3.1][00003.142][3]
[0.33333334][0.3333333433][inf][     inf][   NaN][-0.00][-0.0]
0.12 0.38 2.67 1.00 0.1 0.2 0.3 2 4 -0 9.99 
0.000 0.10000000000000000555 10000000000000000000000.0
179769313486231570814527423731704356798070567525844996598917476803157260780028538760589558632766878171540458953514382464234321326889464182768467546703537516986049910576551282076245490090389328944075868508455133942304583236903222948165808559332123348274797826204144723168738177180919299881250404026184124858368' exact
compile_and_run "format_strings" 'fn main() (r: i64) {
    let s = "héllo"
    let q = "a\"b\\c\n\x01é"
    let yes = true
    println(format("[{s:8}][{s:>8}][{s:^9}][{s:.2}][{s:>4.2}][{s:é^9}]"))
    println(format("[{q:?}][{s:?}][{yes:?}][{s:>9?}]"))
    mut r = 0
}' '[héllo   ][   héllo][  héllo  ][hé][  hé][ééhélloéé]
["a\"b\\c\n\x01é"]["héllo"][true][  "héllo"]' exact
compile_and_run "format_buf" 'import "lib/buf.al"
import "lib/str.al"
fn main() (r: i64) {
    let b = make(Buf)
    let n = 12
    let ok = buf_format(b, "n = {n:04}, hex {n:#x}; ")
    let ok2 = buf_format(b, "{}{}", "x", 2.5)
    for i in 0..100 {
        let e = buf_format(b, "{i:>3}")
    }
    println(ok + ok2)
    println(buf_len(b))
    println(str_part(str_from(buf_view(b)), 0, 32))
    buf_free(b)
    mut r = 0
}' '2
323
n = 0012, hex 0xc; x2.5  0  1  2' exact
compile_and_run "format_region_generic_closure" 'import "lib/str.al"
fn show<T: Display>(label: string, x: T) (s: string) {
    mut s = format("{label}={x:>4}")
}
fn twice(n: i64) (s: string) {
    mut s = format("{n}{n}")
}
fn main() (r: i64) {
    let total = 0
    let who = "w"
    for i in 0..1000 {
        region {
            let s = format("item {i}")
            let t = format("{s}!")
            mut total = total + str_len(t)
        }
    }
    println(total)
    println(show("int", 42))
    println(show("str", "ab"))
    println(show("f", 1.5))
    println(format("nested {}", twice(7)))
    let f = |k: i64| format("{who}{total}{k}")
    let g = || { println(format("block {who:>3}")) }
    println(f(1))
    g()
    let kept = format("kept {total}")
    println(kept)
    str_free(kept)
    mut r = 0
}' '8890
int=  42
str=  ab
f= 1.5
nested 77
w88901
block   w
kept 8890' exact
compile_and_run "format_own_function_first" 'fn format(x: i64) (r: i64) { mut r = x * 2 }
fn main() (r: i64) { println(format(21)) mut r = 0 }' "42"
# a program that does not format has none of the functions of format, and
# println(format(...)) writes the text with no string
TOTAL=$((TOTAL + 1))
printf 'fn main() (r: i64) { println("plain") mut r = 0 }\n' > "$TMPDIR/format_none.al"
printf 'fn main() (r: i64) { let n = 1 println(format("{n}")) mut r = 0 }\n' > "$TMPDIR/format_some.al"
if $COMPILER "$TMPDIR/format_none.al" "$TMPDIR/format_none.dfasm" > /dev/null 2>&1 \
    && $COMPILER "$TMPDIR/format_some.al" "$TMPDIR/format_some.dfasm" > /dev/null 2>&1 \
    && ! grep -q "__fmt_" "$TMPDIR/format_none.dfasm" && grep -q "call @__fmt_print" "$TMPDIR/format_some.dfasm" \
    && ! grep -q "call @__fmt_end" "$TMPDIR/format_some.dfasm"; then
    echo "PASS: format_text_only_when_used"
    PASS=$((PASS + 1))
else
    echo "FAIL: format_text_only_when_used"
    FAIL=$((FAIL + 1))
fi
format_error() {
    compile_fails "format_$1" "struct P { x: i64 }
fn main() (r: i64) {
    let n = 1
    let s = \"a\"
    let p = P { x: 1 }
$2
    mut r = 0 }" "$3"
}
format_error unknown_name 'println(format("{m}"))' 'line 6: undefined variable or function: m'
format_error unknown_field 'println(format("{p.y}"))' 'line 6: .*y'
format_error struct_value 'println(format("{p}"))' 'line 6: format writes numbers, bool and strings, and this is P'
format_error precision_of_int 'println(format("{n:.3}"))' 'line 6: a precision (.3) is for floats and strings, and this is i64'
format_error hex_of_string 'println(format("{s:x}"))' 'line 6: x, X, o and b write whole numbers, and this is string'
format_error zero_of_string 'println(format("{s:05}"))' 'line 6: 0 pads numbers, and this is string; a fill pads anything, as in {s:0>8}'
format_error plus_of_string 'println(format("{s:+}"))' 'line 6: + is for numbers, and this is string'
format_error alt_alone 'println(format("{n:#}"))' 'line 6: # puts 0x, 0o or 0b before a number of x, X, o or b'
format_error bad_spec 'println(format("{n:z}"))' 'line 6: the spec of a value of format is \[\[fill\]align\]\[+\]\[#\]\[0\]\[width\]\[.precision\]\[x|X|o|b|?\], and this is: z'
format_error dot_alone 'println(format("{n:.}"))' 'line 6: a . in the spec of a value of format comes before the digits of its precision'
format_error width_too_large 'println(format("{n:70000}"))' 'line 6: the width of a value of format is at most 65535'
format_error lone_close 'println(format("{n} }"))' 'line 6: a } of format stands alone: }} writes one'
format_error no_close 'println(format("{n"))' 'line 6: a { of format has no } after it: {{ writes one'
format_error bad_name 'println(format("{n.}"))' 'line 6: in the braces of format stands a name, a field of one (p.x) or nothing, and this is: n.'
format_error index 'println(format("{1}"))' 'line 6: in the braces of format stands a name, a field of one (p.x) or nothing, and this is: 1'
format_error too_few 'println(format("{} {}", n))' 'line 6: format has fewer values after its text than {} in it'
format_error too_many 'println(format("{}", n, n))' 'line 6: format has more values after its text than {} in it'
format_error not_a_literal 'let t = "{n}"
println(format(t))' 'line 7: format takes a string literal, whose braces name the values: format("n = {n}")'
format_error into_int 'let k: i64 = format("{n}")' 'line 6: expected i64, and this is string: k'
format_error buf_not_buf 'let k = buf_format(n, "{n}")' 'line 6: buf_format writes into a \*Buf of lib/buf.al (import "lib/buf.al"; let b = make(Buf)), and this is: i64'
format_error out_of_region 'let keep = ""
region { mut keep = format("x{n}") }' 'line 7: this value may be memory of the region around it, which goes back at the end of the region, so it cannot go into a variable from outside the region'
compile_fails "format_template_without_display" 'fn show<T>(x: T) (s: string) { mut s = format("{x}") }
fn main() (r: i64) { println(show(1)) mut r = 0 }' 'line 1: the type parameter T may be a type without format; its constraints say what it has, as in <T: Display>'
compile_fails "format_in_kernel" 'kernel fn k(a: [f32], n: i64) { println(format("{n}")) }
fn main() (r: i64) { mut r = 0 }' 'line 1: a kernel fn calls no function: format'

echo "--- Patterns ---"
# Patterns of match, if let, while let and let ... else: a variant with
# several values, names that take values, |, ranges, guards, struct
# patterns and patterns inside patterns (examples/lang/types/patterns.al
# has the rest); every value has an arm and every arm can run.
compile_and_run "pattern_generic_nested" 'enum Pair<T> { Two(T, T), One(T), Zero }
enum Shape { Rect(i64, i64), Circle(i64), Dot }
fn sum<T: Numeric>(p: Pair<T>) (r: T) {
    mut r = match p {
        Two(a, b) => a + b,
        One(a) => a,
        Zero => T(0),
    }
}
fn main() (r: i64) {
    let a = Two(3, 4)
    let b: Pair<f64> = Two(1.5, 2.25)
    println(sum(a))
    println(sum(b))
    println(sum(One(9)))
    let o: Option<Shape> = Some(Rect(2, 5))
    match o {
        Some(Rect(w, h)) => println(w * h),
        Some(Circle(_)) | Some(Dot) => println(0),
        None => println(-1),
    }
    let u: u64 = 18446744073709551615
    match u {
        0..=9 => println("small"),
        18446744073709551610..=18446744073709551615 => println("top"),
        _ => println("mid"),
    }
    let n = match "bob" {
        "al" | "bob" => 1,
        s => str_len(s),
    }
    println(n)
    for w in ["x", "yy", "zzz", "wwww"] {
        let k = match str_len(w) { 1 => "one", 2 | 3 => "few", _ => "many" }
        print(k)
        print(" ")
    }
    println("")
    let t = true
    match t { true => println("yes"), false => println("no") }
    let q = 7
    match q { 0..5 => println("low"), 5..10 => println("mid"), _ => println("high") }
    mut r = 0
}' '7
3.75
9
10
top
1
one few few many 
yes
mid' exact
compile_and_run "pattern_let_else_and_loops" 'struct Point { x: i64, y: i64 }
enum Cmd { Move(i64, i64), Say(string), Stop }
fn step(c: Cmd, p: *Point) (r: bool) {
    let Move(dx, dy) = c else { return false }
    mut p.x = p.x + dx
    mut p.y = p.y + dy
    mut r = true
}
fn main() (r: i64) {
    let p = make(Point)
    let cmds = [Move(1, 2), Move(3, 4), Say("hi"), Stop, Move(9, 9)]
    let moved = 0
    for c in cmds {
        if step(c, p) { mut moved = moved + 1 }
        if let Say(s) = c { println(s) }
    }
    let Point { x, y } = *p
    println(format("{moved} moves to {x}, {y}"))
    let i = 0
    while let Move(a, b) = cmds[i] {
        println(a + b)
        mut i = i + 1
    }
    for c in cmds {
        let Move(a, _) = c else { continue }
        if a > 2 { break }
        println(a)
    }
    mut r = 0
}' 'hi
3 moves to 13, 15
3
7
1'
pattern_error() {
    compile_fails "pattern_$1" "enum Shape { Rect(i64, i64), Circle(i64), Dot }
struct P { x: i64, y: i64 }
fn main() (r: i64) {
    let s = Dot
    let p = P { x: 1, y: 2 }
    let n = 5
$2
    mut r = 0 }" "$3"
}
pattern_error no_arm_for_a_variant 'match s { Rect(w, h) => println(w), Circle(c) => println(c) }' \
    'line 7: a match needs an arm for every variant, or _ for the rest; this one has none for: Dot'
pattern_error values_left_out 'match s { Rect(1, h) => println(h), Circle(c) => println(c), Dot => println(0) }' \
    'line 7: a match needs an arm for every value: the arms of this variant leave some of its values out (add an arm for them, or _ for the rest): Rect'
pattern_error arm_never_runs 'match s { Rect(w, h) => println(w), Rect(1, 2) => println(1), _ => println(0) }' \
    'line 7: this arm never runs: the arms before it take every value it takes'
pattern_error after_a_name 'match n { 1..=3 => println(1), x => println(x), _ => println(0) }' \
    'line 7: this arm never runs'
pattern_error guard_is_no_arm 'match n > 2 { true => println(1), x if x => println(0) }' \
    'line 7: this match has no arm for some values: add the arm _ for them'
pattern_error or_names 'match s { Rect(w, h) | Circle(w) => println(w), Dot => println(0) }' \
    'line 7: the alternatives of a pattern (|) take the same names, and this one takes fewer than the first'
pattern_error let_else_stays 'let Rect(w, h) = s else { println(1) }' \
    'line 7: the else of let ... else runs when the value does not fit the pattern, so it leaves: it ends with return, break or continue'
pattern_error let_refutable 'let Rect(w, h) = s' \
    'line 7: this pattern does not take every value: let PATTERN = VALUE else { ... } says what the others do'
pattern_error values_of_a_call 'let t = Rect(1)' \
    'line 7: this variant holds 2 values: NAME(A, B, ...): Rect'
pattern_error values_of_a_pattern 'match s { Rect(w) => println(w), _ => println(0) }' \
    'line 7: this variant holds 2 values, and its pattern has one for each: Rect'
pattern_error one_value 'match s { Circle(a, b) => println(a), _ => println(0) }' \
    'line 7: this variant holds one value, so its pattern has one: Circle'
pattern_error no_value 'match s { Dot(a) => println(a), _ => println(0) }' \
    'line 7: this variant holds no value: Dot'
pattern_error struct_field_left_out 'match p { P { x } => println(x) }' \
    'line 7: this pattern of the struct P has none for a field: name it, or end the pattern with .. for the rest: y'
pattern_error struct_no_field 'match p { P { x, z, .. } => println(x) }' \
    'line 7: the struct P has no such field: z'
pattern_error struct_other_type 'match s { P { x, .. } => println(x), _ => println(0) }' \
    'line 7: expected Shape, and this is a pattern of the struct: P'
pattern_error empty_range 'match n { 5..=3 => println(1), _ => println(0) }' \
    'line 7: this range has no number in it'
pattern_error unknown_variant 'match n { Foo => println(1), _ => println(0) }' \
    'line 7: no enum has this variant'
pattern_error float 'let f = 0.5 match f { 0.5 => println(1), _ => println(0) }' \
    'line 7: a float is no pattern: compare it in a guard'
pattern_error literal_type 'match n { "a" => println(1), x if x > 2 => println(0), _ => println(2) }' \
    'line 7: expected i64, and this is string'

echo "--- Select ---"
# select waits until one of its arms can go
# (examples/lang/concurrency/select.al has more): coroutines on the
# waiting lists of several channels at once, with and without a time, on 8
# workers and on one thread; main waits on its thread; _, after, closed
# channels, structs on the channels.
compile_and_run "select_workers" 'coro prod(c: chan<i64>, n: i64, k: i64, fin: chan<i64>) {
    for i in 0..n { chan_send(c, k) }
    chan_send(fin, 1)
}
coro cons(a: chan<i64>, b: chan<i64>, res: chan<i64>, stop: chan<i64>, timed: bool) {
    let sum = 0
    let going = true
    while going {
        if timed {
            select {
                v <- a => mut sum = sum + v,
                w <- b => mut sum = sum + w,
                _ <- stop => mut going = false,
                after(1) => mut sum = sum + 0,
            }
        } else {
            select {
                v <- a => mut sum = sum + v,
                w <- b => mut sum = sum + w,
                _ <- stop => mut going = false,
            }
        }
    }
    chan_send(res, sum)
}
coro boss(res: chan<i64>, stop: chan<i64>, a: chan<i64>, b: chan<i64>, nc: i64, fin: chan<i64>, np: i64) {
    for p in 0..np { let f = chan_recv(fin) }
    while chan_len(a) + chan_len(b) > 0 {
        select { after(1) => {} }
    }
    select { after(20) => {} }
    for i in 0..nc { chan_send(stop, 1) }
    let total = 0
    for i in 0..nc { mut total = total + chan_recv(res) }
    println(total)
}
fn main() (r: i64) {
    let a: chan<i64> = chan_new(4)
    let b: chan<i64> = chan_new(2)
    let res: chan<i64> = chan_new(64)
    let stop: chan<i64> = chan_new(64)
    let fin: chan<i64> = chan_new(64)
    let q = sched_new()
    sched_workers(q, 8)
    for p in 0..6 {
        if p % 2 == 0 { sched_spawn(q, coro_new(prod, a, 20000, p + 1, fin)) }
        else { sched_spawn(q, coro_new(prod, b, 20000, p + 1, fin)) }
    }
    for c in 0..10 { sched_spawn(q, coro_new(cons, a, b, res, stop, c % 2 == 0)) }
    sched_spawn(q, coro_new(boss, res, stop, a, b, 10, fin, 6))
    sched_run(q)
    mut r = 0
}' "420000"
compile_and_run "select_one_thread_and_main" 'struct Job { id: i64, name: string }
coro producer(c: chan<i64>, n: i64, base: i64) {
    for i in 0..n { chan_send(c, base + i) }
    chan_close(c)
}
coro jobs(c: chan<Job>) {
    chan_send(c, Job { id: 3, name: "abc" })
    chan_close(c)
}
coro consumer(a: chan<i64>, b: chan<i64>, j: chan<Job>) {
    let total = 0
    let open = true
    while open {
        select {
            v <- a => mut total = total + v,
            w <- b => mut total = total + w * 1000,
            x <- j => mut total = total + x.id * str_len(x.name) * 100000,
            after(100) => mut open = false,
        }
    }
    println(total)
}
fn main() (r: i64) {
    let a: chan<i64> = chan_new(4)
    let b: chan<i64> = chan_new(4)
    let j: chan<Job> = chan_new(1)
    let q = sched_new()
    sched_spawn(q, coro_new(producer, a, 10, 0))
    sched_spawn(q, coro_new(producer, b, 5, 1))
    sched_spawn(q, coro_new(jobs, j))
    sched_spawn(q, coro_new(consumer, a, b, j))
    sched_run(q)
    let s: chan<string> = chan_new(1)
    let f: chan<f64> = chan_new(1)
    select { s <- "first" => println("sent"), x <- f => println(x) }
    select { s <- "second" => println("again"), y <- s => println(y) }
    select { y <- s => println(y), _ => println("none") }
    select { y <- s => println(y), after(5) => println("time") }
    chan_send(f, 2.5)
    select { y <- s => println(y), x <- f => println(x * 2.0) }
    chan_close(s)
    select { y <- s => println(y) }
    println("end")
    mut r = 0
}' "915045
sent
first
none
time
5.0
end" exact
select_error() {
    compile_fails "select_$1" "fn main() (r: i64) {
    let a: chan<i64> = chan_new(1)
    let n = 5
$2
    mut r = 0 }" "$3"
}
select_error two_rests 'select { v <- a => println(v), _ => println(1), _ => println(2) }' \
    'line 4: a select has one arm _'
select_error rest_and_after 'select { v <- a => println(v), _ => println(1), after(5) => println(2) }' \
    'line 4: after never runs in a select with the arm _, which runs when no other arm can go at once'
select_error no_channel 'select { v <- n => println(v), _ => println(1) }' \
    'line 4: select takes values from channels and sends them to channels, and this is i64'
select_error send_type 'select { a <- "x" => println(1), _ => println(2) }' \
    'line 4: expected i64, and this is string'
select_error no_arrow 'select { a => println(1) }' \
    'line 4: an arm of select is NAME <- CHANNEL, CHANNEL <- VALUE, after(MS) or _; expected <-'
select_error after_type 'select { v <- a => println(v), after("x") => println(1) }' \
    'line 4: expected i64, and this is string'
compile_fails "select_stream_send" 'coro c(from: stream<i64>) { select { from <- 1 => println(1), _ => println(2) } }
fn main() (r: i64) { mut r = 0 }' 'line 1: a stream<T> parameter is an edge that the coroutine reads: it does not send to it'

# The bits of a whole number counted: popcount, clz and ctz, in a
# function, in a kernel fn and in a coroutine (which is written value by
# value on the machine stack); a function of the program with one of
# these names comes first.
compile_and_run "bit_counts" 'fn show(x: u64) { println(popcount(x) * 10000 + clz(x) * 100 + ctz(x)) }
kernel fn k(x: u64) (r: i64) { mut r = popcount(x) * 10000 + clz(x) * 100 + ctz(x) }
coro c(x: u64) (r: i64) { yield popcount(x) * 10000 + clz(x) * 100 + ctz(x) }
fn main() (r: i64) {
    let xs: [u64] = [0, 1, 0x8000000000000000, 0xffffffffffffffff, 0x00f0, 0x0123456789abcdef]
    for x in xs {
        show(x)
        println(k(x))
        let g = coro_new(c, x)
        println(coro_resume(g))
    }
    mut r = 0
}' '6464 6464 6464 16300 16300 16300 10063 10063 10063 640000 640000 640000 45604 45604 45604 320700 320700 320700'
compile_and_run "bit_counts_own_function_first" 'fn popcount(x: i64) (r: i64) { mut r = x + 1 }
fn main() (r: i64) { println(popcount(7)) println(clz(1)) mut r = 0 }' '8 63'
compile_fails "bit_counts_argument_count" 'fn main() (r: i64) { println(popcount(1, 2)) mut r = 0 }' \
    'line 1'
# prefetch asks for memory early and changes nothing
compile_and_run "prefetch_name" 'kernel fn k(a: [i64]) (r: i64) { prefetch(a.ptr + 8) mut r = a[1] }
fn main() (r: i64) { let a: [i64] = [4, 5, 6] prefetch(a.ptr) println(k(a)) mut r = 0 }' '5'

# frame([T], N): a slice in the frame of a kernel fn, all 0 at every let
compile_and_run "frame_slice" 'kernel fn k(x: [i64]) (r: i64) {
    let i: i64 = 0
    let sum: i64 = 0
    while i < x.len {
        let st: [u16] = frame([u16], 40)
        let big: [i64] = frame([i64], 100)
        mut sum = sum + st[i] + big[99 - i] + st.len + big.len
        mut st[i] = x[i]
        mut big[99 - i] = x[i] * 1000
        mut sum = sum + st[i] + big[99 - i]
        mut i = i + 1
    }
    mut r = sum
}
fn main() (r: i64) { let x: [i64] = [1, 2, 3] println(k(x)) mut r = 0 }' '6426'
compile_fails "frame_outside_a_kernel" 'fn main() (r: i64) { let s: [i64] = frame([i64], 4) mut r = s[0] }' \
    'line 1: frame(\[T\], N) is memory in the frame of a kernel fn; make(\[T\], n) takes memory anywhere'
compile_fails "frame_not_in_a_let" 'kernel fn k(n: i64) (r: i64) { let s: [i64] = frame([i64], 4) mut s = frame([i64], 4) mut r = s[0] }
fn main() (r: i64) { mut r = 0 }' 'line 1: frame(\[T\], N) is the value of a let'
compile_fails "frame_size_not_a_number" 'kernel fn k(n: i64) (r: i64) { let s: [i64] = frame([i64], n) mut r = s[0] }
fn main() (r: i64) { mut r = 0 }' 'line 1: frame(\[T\], N) takes a number N that is written there'
compile_fails "frame_too_large" 'kernel fn k(n: i64) (r: i64) { let s: [i64] = frame([i64], 513) mut r = s[0] }
fn main() (r: i64) { mut r = 0 }' 'line 1: a slice of frame() has 1 element to 4096 bytes'
compile_fails "frame_slice_as_a_value" 'kernel fn k(n: i64) (r: [i64]) { let s: [i64] = frame([i64], 4) mut r = s }
fn main() (r: i64) { mut r = 0 }' 'line 1: a slice of frame() is used as NAME\[i\] and NAME.len only: s'
compile_fails "frame_slice_address" 'kernel fn k(n: i64) (r: i64) { let s: [i64] = frame([i64], 4) mut r = s.ptr }
fn main() (r: i64) { mut r = 0 }' 'line 1: a slice of frame() is used as NAME\[i\] and NAME.len only: s'
compile_and_run_fails "frame_index_out_of_range" 'kernel fn k(n: i64) (r: i64) {
    let s: [i64] = frame([i64], 4)
    mut r = s[n]
}
fn main() (r: i64) { println(k(3)) mut r = k(4) }' 101 "frame_index_out_of_range.al:3: index 4 out of range for length 4"


# The store in a graph (lib/graph_store.al, which the compiler takes in):
# NAME[memo], source("store:NAME") and sink("store:NAME").  The store of
# these programs is a folder of the suite.
export ALANG_STORE="$TMPDIR/store"
MEMO_PRE='coro rows(out: chan<i64>, n: i64) { for y in 0..n { chan_send(out, y) } }
fn show(x: i64) { println(x) }
let g_count: i64 = 0'
compile_and_run "memo_function" "$MEMO_PRE"'
fn triple(x: i64) (r: i64) { mut r = x * 3 }
graph main { rows(4) |> triple[memo] |> show }' '0 3 6 9'
compile_and_run "memo_function_again" "$MEMO_PRE"'
fn triple(x: i64) (r: i64) { mut r = x * 3 }
graph main { rows(4) |> triple[memo] |> show }' '0 3 6 9'
compile_and_run "memo_copies_ordered_and_parts" "$MEMO_PRE"'
fn triple(x: i64) (r: i64) { mut r = x * 3 }
graph main { rows(6) |> triple[3, ordered, memo] |> filter[memo](|v: i64| v % 2 == 0) |> map[memo](|v: i64| v + 1) |> show }' '1 7 13'
compile_and_run "store_sink_then_source" "$MEMO_PRE"'
graph put(n: i64) { rows(n) |> map(|v: i64| v * v) |> sink("store:tests/squares") }
graph get(k: i64) { source("store:tests/squares") |> show }
fn main() (r: i64) {
    mut r = put(5)
    if r == 0 { mut r = get(0) }
}' '0 1 4 9 16'
compile_and_run "repeatable_function" "$MEMO_PRE"'
fn stamp() (r: i64) repeatable { mut r = __clock_ns() * 0 }
fn f(x: i64) (r: i64) requires x >= 0 repeatable { mut r = x + stamp() }
graph main { rows(3) |> f[memo] |> show }' '0 1 2'
compile_only "repeatable_extern" 'extern fn host_op(x: i64) (r: i64) repeatable
extern fn host_log(x: i64)
fn main() (r: i64) { mut r = 0 }'
memo_error() {
    compile_fails "memo_$1" "$MEMO_PRE
$2" "$3"
}
memo_error coroutine 'coro twice(from: chan<i64>, to: chan<i64>) { for v in from { chan_send(to, v * 2) } }
graph main { rows(3) |> twice[2, memo] |> show }' \
    'line 5: memo is for a function of one value, map(F) or filter(F); a coroutine may keep what it has from one value to the next, so the compiler cannot say that the same value gives the same result: twice'
memo_error clock 'fn f(x: i64) (r: i64) { mut r = x + __clock_ns() }
graph main { rows(3) |> f[memo] |> show }' \
    'line 5: f says memo, and it uses a value that depends on time or chance, so the same value of the edge may give another result: __clock_ns'
memo_error clock_in_a_call 'fn now() (r: i64) { mut r = __time_ns() }
fn f(x: i64) (r: i64) { mut r = x + now() }
graph main { rows(3) |> f[memo] |> show }' \
    'line 6: f says memo, and it uses a value that depends on time or chance, so the same value of the edge may give another result (in now): __time_ns'
memo_error file 'fn f(x: i64) (r: i64) { mut r = x + __os_open("/etc/hosts", 0) }
graph main { rows(3) |> f[memo] |> show }' \
    'line 5: f says memo, and it reads or changes a file, a socket or a process, so the same value of the edge may give another result (the objects of the store never change: what reads and writes them is allowed): __os_open'
memo_error store_name 'fn f(x: i64) (r: i64) {
    mut r = x
    if let Ok(n) = name_get("a") { mut r = n.version }
}
graph main { rows(3) |> f[memo] |> show }' \
    'line 8: f says memo, and it reads or changes a file, a socket or a process'
memo_error global_changed 'fn f(x: i64) (r: i64) { mut g_count = g_count + 1
 mut r = x }
graph main { rows(3) |> f[memo] |> show }' \
    'line 6: f says memo, and it changes a global: a node that says memo keeps nothing from one value to the next: g_count'
memo_error global_read 'fn bump() { mut g_count = g_count + 1 }
fn f(x: i64) (r: i64) { mut r = x + g_count }
graph main { rows(3) |> f[memo] |> show }' \
    'line 6: f says memo, and it reads a global that the program changes, so the same value of the edge may give another result: g_count'
memo_error extern 'extern fn host_op(x: i64) (r: i64)
fn f(x: i64) (r: i64) { mut r = host_op(x) }
graph main { rows(3) |> f[memo] |> show }' \
    'line 6: f says memo, and it calls an extern fn that its library does not mark as repeatable (extern fn NAME(...) (...) repeatable): host_op'
memo_error state 'struct S { n: i64 }
coro acc(from: chan<i64>, to: chan<i64>, s: *S) { for v in from { chan_send(to, v) } }
graph main { rows(3) |> acc[1, state, memo] |> show }' \
    'line 6: a node with state keeps what it has from one value to the next, so the same value may give another result: state and memo do not go together: acc'
memo_error fail 'fn f(x: i64) (r: i64) { mut r = x }
graph main { rows(3) |> f[1, memo, fail: skip] |> show }' \
    'line 5: a node that says memo stops the graph when it fails: fail: and memo do not go together: f'
# memo on a group of hosts: the daemon that runs the graph keeps the calls
# (dfvm/daemon/tests/replica_check.py); a program that its user starts
# runs every node itself, and remembers as on one host
compile_and_run "memo_on_a_group" "$MEMO_PRE"'
fn f(x: i64) (r: i64) { mut r = x + 10 }
graph main { rows(3) |> @w[]/f[1, memo] |> show }' '10 11 12'
compile_and_run "memo_on_a_group_again" "$MEMO_PRE"'
fn f(x: i64) (r: i64) { mut r = x + 10 }
graph main { rows(3) |> @w[]/f[1, memo] |> show }' '10 11 12'
# An edge whose values name objects of the store says where they are in a
# value, and a node that says memo its code: in the description of the
# graph, which a daemon reads (program --graph).  graph_says NAME SOURCE
# TEXT...: the description has every TEXT.
graph_says() {
    local name="graph_says_$1" src="$2" out t ok=1
    shift 2
    TOTAL=$((TOTAL + 1))
    printf '%s\n' "$src" > "$TMPDIR/$name.al"
    if exec_build "$TMPDIR/$name.al" "$TMPDIR/$name"; then
        out=$("$TMPDIR/$name" --graph < /dev/null 2>&1) || true
        for t in "$@"; do
            case "$out" in
                *"$t"*) ;;
                *) ok=0; echo "FAIL: $name - the description has no $t: $out" ;;
            esac
        done
        if [ "$ok" = 1 ]; then
            echo "PASS: $name"
            PASS=$((PASS + 1))
        else
            FAIL=$((FAIL + 1))
        fi
    else
        echo "FAIL: $name - $(cat "$TMPDIR/$name.log")"
        FAIL=$((FAIL + 1))
    fi
}
graph_says refs_and_memo 'import "lib/store.al"
struct Tile { row: i64, pixels: Ref<f32>, any: StoreObj, dir: Ref<Tree> }
coro rows(out: chan<i64>, n: i64) { for y in 0..n { chan_send(out, y) } }
fn make_tile(row: i64) (t: Tile) { mut t.row = row }
fn one(t: Tile) (r: Ref<f32>) { mut r = t.pixels }
fn half(x: f64) (r: f64) { mut r = x * 0.5 }
fn show(p: Ref<f32>) { println(p.len) }
fn say(x: f64) { println(x) }
graph main {
    rows(2) |> @w[]/make_tile[1, memo] |> one |> show
    rows(2) |> map(|v: i64| f64(v)) |> half[memo] |> say
}' '"of":"Tile","size":8,"refs":"8b,48o,128t,"' '"of":"Ref<f32>","size":8,"refs":"0b,"' \
    '"group":true,"memo":"' '/make_tile"' '/half","floats":true'
memo_error spawn 'coro one(to: chan<i64>, v: i64) { chan_send(to, v) }
graph main { rows(3) |> spawn one[4, memo] |> show }' \
    'line 5: memo is for a function of one value, map(F) or filter(F); spawn starts a copy for every value, whose results the library does not gather yet: one'
memo_error reduce 'graph main { rows(3) |> reduce[memo](|v, a| v + a, 0) |> show }' \
    'line 4: memo is for a function of one value, map(F) or filter(F); reduce keeps what it has from one value to the next'
memo_error ticks 'graph main { ticks[memo](10) |> show }' \
    'line 4: memo is for a function of one value, map(F) or filter(F); ticks sends when the time comes'
memo_error no_edge_written 'graph main { rows(3) |> show[memo] }' \
    'line 4: a node that says memo writes an edge: what it sends for a value is what is remembered: show'
memo_error value_of_the_graph 'graph main { let k: i64 = graph_num(0, 2)
 rows(3) |> map[memo](|v| v * k) |> show }' \
    'line 5: the closure of a node that says memo uses a value of the graph, which may differ from run to run: the value of the edge is all that the key of a call holds: k'
memo_error function_value 'graph main { let h = |v: i64| v + 1
 rows(3) |> map[memo](h) |> show }' \
    'line 5: F of a node that says memo is the name of a function or a closure: the compiler reads its code: map(F)'
memo_error twice 'fn f(x: i64) (r: i64) { mut r = x }
graph main { rows(3) |> f[memo, memo] |> show }' \
    'line 5: a node says memo once: f'
memo_error slice_on_the_edge 'fn f(x: i64) (r: [i64]) { mut r = make([i64], 2) }
fn g(x: [i64]) { println(x.len) }
graph main { rows(3) |> f[memo] |> g }' \
    'line 6: a node that says memo is remembered by the bytes of the values it reads and writes, so its edges carry numbers, bool, string, msg and structs of numbers: f'
memo_error sink_copies 'graph main { rows(3) |> sink[2]("store:a") }' \
    'line 4: sink("store:NAME") makes one object of all the values and gives it the name when the graph ends: it has one copy'
memo_error sink_group 'graph main { rows(3) |> @w[]/sink("store:a") }' \
    'line 4: sink("store:NAME") makes one object of all the values and gives it the name when the graph ends: it runs on one host, not on a group'
memo_error source_copies 'graph main { source[3]("store:a") |> show }' \
    'line 4: source("store:NAME") gives what the name holds once: it has one copy, on one host'
memo_error sink_no_name 'graph main { rows(3) |> sink("store:") }' \
    'line 4: tcp-listen:, tcp:, udp: and listen: need a port (a number up to 65535), file: a path, and store: a name: store:'
memo_error sink_of_strings 'fn f(x: i64) (r: string) { mut r = "a" }
graph main { rows(3) |> f |> sink("store:a") }' \
    'line 5: a source or a sink of the store has the values of a blob, numbers, bool and structs of numbers, or the entries of a tree, references (Ref<T>, StoreObj), and its edge carries: string'
compile_fails "repeatable_of_a_while" 'fn f(x: i64) (r: i64) { while x > 0 repeatable { mut x = x - 1 } mut r = x }
fn main() (r: i64) { mut r = f(1) }' 'line 1: requires, ensures, secret and needs stand after the results of a function, before its {'
unset ALANG_STORE

echo ""
echo "--- Hosts that a node needs ---"
# the system and the processor of this machine, and one that it is not
case "$(uname -s)" in
    Darwin) HERE_OS=macos; OTHER_OS=linux ;;
    FreeBSD) HERE_OS=freebsd; OTHER_OS=macos ;;
    *) HERE_OS=linux; OTHER_OS=macos ;;
esac
case "$(uname -m)" in
    arm64|aarch64) HERE_CPU=aarch64 ;;
    *) HERE_CPU=x86_64 ;;
esac
NEEDS_PRE='import "lib/host.al"
coro rows(out: chan<i64>, n: i64) { for y in 0..n { chan_send(out, y) } }
fn show(x: i64) { println(x) }'
compile_and_run "needs_here_fits" "$NEEDS_PRE"'
fn twice(x: i64) (r: i64) needs('"$HERE_OS | $OTHER_OS, $HERE_CPU"') { mut r = x * 2 }
graph main { rows(3) |> twice |> show }' '0 2 4'
compile_and_run_fails "needs_label_lacking" "$NEEDS_PRE"'
fn fast(x: i64) (r: i64) needs("ssd") { mut r = x }
fn twice(x: i64) (r: i64) { mut r = fast(x) * 2 }
graph main { rows(3) |> twice |> show }' 1 'graph main: twice needs ssd, which this machine lacks'
compile_and_run_fails "needs_other_system" "$NEEDS_PRE"'
fn twice(x: i64) (r: i64) needs('"$OTHER_OS"') { mut r = x * 2 }
graph main { rows(3) |> twice |> show }' 1 "graph main: twice needs $OTHER_OS, which this machine lacks"
compile_and_run_fails "needs_in_brackets" "$NEEDS_PRE"'
fn twice(x: i64) (r: i64) { mut r = x * 2 }
graph main { rows(3) |> twice[2, needs("gpu-a100")] |> show }' 1 'graph main: twice needs gpu-a100, which this machine lacks'
# a call that asks the host first does not count
compile_and_run "needs_guarded" "$NEEDS_PRE"'
fn fast(x: i64) (r: i64) needs("ssd") { mut r = x }
fn other(x: i64) (r: i64) needs('"$OTHER_OS"') { mut r = x }
fn twice(x: i64) (r: i64) {
    mut r = x * 2
    if host_has("ssd") && __target_os() == 9 { mut r = fast(other(r)) }
    if __target_os() == 9 { mut r = other(r) } else if !host_has("ssd") { mut r = r + 0 } else { mut r = fast(r) }
}
graph main { rows(3) |> twice |> show }' '0 2 4'
export ALANG_HAS=ssd,gpu-a100
compile_and_run "needs_label_there" "$NEEDS_PRE"'
fn fast(x: i64) (r: i64) needs("ssd") { mut r = x + 1 }
graph main { rows(3) |> fast[needs("gpu-a100")] |> show }' '1 2 3'
unset ALANG_HAS
# what --graph shows the daemon
TOTAL=$((TOTAL + 1))
printf '%s\n' "$NEEDS_PRE"'
fn fast(x: i64) (r: i64) needs(linux | freebsd, "ssd") { mut r = x + 1 }
fn plain(x: i64) (r: i64) { mut r = x }
graph main { rows(3) |> @far/fast |> plain[needs(fuse)] |> show }' > "$TMPDIR/needs_graph.al"
if build_exe "$TMPDIR/needs_graph.al" "$TMPDIR/needs_graph" "$TMPDIR/needs_graph.log" \
    && "$TMPDIR/needs_graph" --graph | grep -q '"name":"fast","host":"far","copies":1,"needs":"linux|freebsd,ssd"' \
    && "$TMPDIR/needs_graph" --graph | grep -q '"name":"plain","host":"here","copies":1,"needs":"fuse"' \
    && ! "$TMPDIR/needs_graph" --graph | grep -q '"name":"rows",[^}]*needs'; then
    echo "PASS: needs_graph_description"
    PASS=$((PASS + 1))
else
    echo "FAIL: needs_graph_description"
    FAIL=$((FAIL + 1))
fi
# the lines of the DFVM text, and what the assembler makes of them
TOTAL=$((TOTAL + 1))
printf '%s\n' 'import "lib/host.al"
extern fn gpu_add(a: i64, b: i64) (r: i64) needs(mlx)
fn only(x: i64) (r: i64) needs('"$OTHER_OS"') { mut r = x }
fn main() (r: i64) {
    println(__target_has())
    if host_has("mlx") { mut r = gpu_add(1, 2) }
}' > "$TMPDIR/needs_lines.al"
printf '%s\n' 'fn only(x: i64) (r: i64) needs('"$OTHER_OS"') { mut r = x }
fn main() (r: i64) { mut r = only(0) }' > "$TMPDIR/needs_main.al"
if compile_asm "$TMPDIR/needs_lines.al" "$TMPDIR/needs_lines.dfasm" "$TMPDIR/needs_lines.log" \
    && grep -q '^\.needs @gpu_add mlx$' "$TMPDIR/needs_lines.dfasm" \
    && ! grep -q '^\.needs @main' "$TMPDIR/needs_lines.dfasm" \
    && "$DFVM_AS" "$TMPDIR/needs_lines.dfasm" "$TMPDIR/needs_lines" --exec --host-stubs > "$TMPDIR/needs_lines.log" 2>&1 \
    && [ "$("$TMPDIR/needs_lines")" = "" ] \
    && compile_asm "$TMPDIR/needs_main.al" "$TMPDIR/needs_main.dfasm" "$TMPDIR/needs_main.log" \
    && grep -q "^\.needs @main $OTHER_OS\$" "$TMPDIR/needs_main.dfasm" \
    && ! "$DFVM_AS" "$TMPDIR/needs_main.dfasm" "$TMPDIR/needs_main" --exec > "$TMPDIR/needs_main.log" 2>&1 \
    && grep -q "the program needs $OTHER_OS, and this is not the target" "$TMPDIR/needs_main.log"; then
    echo "PASS: needs_lines"
    PASS=$((PASS + 1))
else
    echo "FAIL: needs_lines"
    FAIL=$((FAIL + 1))
fi
compile_fails "needs_unknown_word" 'fn f() (r: i64) needs(linx) { mut r = 1 }
fn main() (r: i64) { mut r = f() }' 'line 1: needs takes macos, linux, freebsd, web, aarch64, x86_64, wasm, fuse, mlx, cuda, here, or a label in quotes: linx'
compile_fails "needs_word_in_quotes" 'fn f() (r: i64) needs("mlx") { mut r = 1 }
fn main() (r: i64) { mut r = f() }' 'line 1: this is a word of needs, written without quotes: mlx'
compile_fails "needs_bad_label" 'fn f() (r: i64) needs("Big Disk") { mut r = 1 }
fn main() (r: i64) { mut r = f() }' 'line 1: a label of needs has 1 to 32 small letters, digits and . _ -: Big Disk'
compile_fails "needs_empty" 'fn f() (r: i64) needs() { mut r = 1 }
fn main() (r: i64) { mut r = f() }' 'line 1: needs takes macos, linux, freebsd, web, aarch64, x86_64, wasm, fuse, mlx, cuda, here, or a label in quotes, not: )'
compile_fails "needs_of_a_while" 'fn f(x: i64) (r: i64) { while x > 0 needs(linux) { mut x = x - 1 } mut r = x }
fn main() (r: i64) { mut r = f(1) }' 'line 1: requires, ensures, secret and needs stand after the results of a function, before its {'
compile_fails "needs_node_conflict" "$NEEDS_PRE"'
fn a(x: i64) (r: i64) needs(linux) { mut r = x }
fn b(x: i64) (r: i64) needs(macos) { mut r = a(x) }
graph main { rows(3) |> b |> show }' 'line 6: a node needs what no host has at once (macos,linux): b'
compile_fails "needs_mlx_on_linux" "$NEEDS_PRE"'
fn b(x: i64) (r: i64) { mut r = x }
graph main { rows(3) |> b[needs(mlx, linux)] |> show }' 'a node needs what no host has at once (mlx,linux): b'
compile_fails "needs_cuda_on_macos" "$NEEDS_PRE"'
fn b(x: i64) (r: i64) { mut r = x }
graph main { rows(3) |> b[needs(cuda, macos)] |> show }' 'a node needs what no host has at once (cuda,macos): b'
compile_fails "needs_host_conflict" "$NEEDS_PRE"'
fn a(x: i64) (r: i64) needs(linux) { mut r = x }
fn b(x: i64) (r: i64) needs(macos) { mut r = x }
graph main { rows(3) |> @far/a |> @far/b |> show }' 'the nodes of the host far need what no host has at once: a needs linux; b needs macos'
compile_fails "needs_twice_in_brackets" "$NEEDS_PRE"'
fn b(x: i64) (r: i64) { mut r = x }
graph main { rows(3) |> b[needs(linux), needs(fuse)] |> show }' 'a node says needs once: b'
compile_only "needs_extern_and_repeatable" 'extern fn host_op(x: i64) (r: i64) needs(mlx) repeatable
extern fn host_op2(x: i64) (r: i64) repeatable needs("gpu")
fn main() (r: i64) { mut r = 0 }'
# files, sockets, processes and the store stay on the machine that starts
# the graph: here
compile_fails "here_on_a_group" "$NEEDS_PRE"'
import "lib/os.al"
fn load(x: i64) (r: i64) { mut r = os_open("/etc/hosts") + x }
graph main { rows(3) |> @workers[]/load |> show }' 'line 6: files, sockets, processes and the store stay on the machine that starts the graph, and a node on a group of hosts runs on others (os_open in load): load'
compile_fails "here_said_on_a_group" "$NEEDS_PRE"'
fn calm(x: i64) (r: i64) needs(here) { mut r = x }
graph main { rows(3) |> @workers[]/calm |> show }' 'line 5: a node that needs here runs on the machine that starts the graph, not on a group of hosts: calm'
compile_fails "here_sink_on_a_group" "$NEEDS_PRE"'
graph main { rows(3) |> @workers[]/sink("file:/tmp/out") }' 'stay on the machine that starts the graph, and a node on a group of hosts runs on others (sink("file:/tmp/out")): sink'
compile_and_run "here_runs_alone" "$NEEDS_PRE"'
import "lib/os.al"
fn load(x: i64) (r: i64) needs(here) { mut r = x * 2 }
graph main { rows(3) |> @far/load |> show }' '0 2 4'
TOTAL=$((TOTAL + 1))
printf '%s\n' "$NEEDS_PRE"'
import "lib/os.al"
fn load(x: i64) (r: i64) {
    let fd: i64 = os_open("/etc/hosts")
    mut r = x
    if fd >= 0 { os_close(fd) }
}
fn calm(x: i64) (r: i64) needs(here) { mut r = x }
fn asks(x: i64) (r: i64) {
    mut r = x
    if host_has("fuse") { mut r = x + 1 }
}
fn says(x: i64) (r: i64) { println(x) mut r = x }
graph main {
    rows(3) |> @far/load |> @far/calm |> @far/asks |> @far/says |> sink("stdout")
    source("file:/etc/hosts") |> show
}' > "$TMPDIR/here_graph.al"
if build_exe "$TMPDIR/here_graph.al" "$TMPDIR/here_graph" "$TMPDIR/here_graph.log" \
    && "$TMPDIR/here_graph" --graph > "$TMPDIR/here_graph.json" \
    && grep -q '"name":"load","host":"far","copies":1,"needs":"here","local":"os_open in load"' "$TMPDIR/here_graph.json" \
    && grep -q '"name":"calm","host":"far","copies":1,"needs":"here",' "$TMPDIR/here_graph.json" \
    && ! grep -q '"name":"asks",[^}]*needs' "$TMPDIR/here_graph.json" \
    && ! grep -q '"name":"says",[^}]*needs' "$TMPDIR/here_graph.json" \
    && ! grep -q '"name":"sink",[^}]*needs' "$TMPDIR/here_graph.json" \
    && grep -q '"name":"source","host":"here","copies":1,"needs":"here","local":"source(\\"file:/etc/hosts\\")"' "$TMPDIR/here_graph.json"; then
    echo "PASS: here_graph_description"
    PASS=$((PASS + 1))
else
    echo "FAIL: here_graph_description"
    FAIL=$((FAIL + 1))
fi
compile_warns "needs_syscall_number" 'fn f() (r: i64) { mut r = __syscall(20) }
fn main() (r: i64) { mut r = f() }' "__syscall with a number is a call of one system" yes
compile_warns "needs_syscall_in_if" 'fn f() (r: i64) {
    mut r = 0
    if __target_os() == 1 { mut r = __syscall(39) }
}
fn main() (r: i64) { mut r = f() }' "__syscall with a number" no
compile_warns "needs_syscall_named_system" 'fn f() (r: i64) needs(linux) { mut r = __syscall(39) }
fn main() (r: i64) { mut r = 0 }' "__syscall with a number" no
compile_warns "needs_syscall_variable" 'fn f(nr: i64) (r: i64) { mut r = __syscall(nr) }
fn main() (r: i64) { mut r = 0 }' "__syscall with a number" no

# Every script of the repository is one that bash reads: run_all.sh, which
# no step of CI runs, could not start for a day (an apostrophe in a line
# of its list of suites).
TOTAL=$((TOTAL + 1))
SCRIPT_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
bad_scripts=""
while IFS= read -r script; do
    case "$(head -1 "$script")" in
        '#!/bin/sh'*) sh -n "$script" 2> /dev/null || bad_scripts="$bad_scripts ${script#"$SCRIPT_ROOT"/}" ;;
        *) bash -n "$script" 2> /dev/null || bad_scripts="$bad_scripts ${script#"$SCRIPT_ROOT"/}" ;;
    esac
done < <(find "$SCRIPT_ROOT" -name '*.sh' -not -path '*/.git/*' -not -path '*/tmp/*' -not -path '*/node_modules/*' -not -path '*/.build/*' -not -path '*/.claude/*')
if [ -z "$bad_scripts" ]; then
    echo "PASS: scripts_parse"
    PASS=$((PASS + 1))
else
    echo "FAIL: scripts_parse (bash -n refuses:$bad_scripts)"
    FAIL=$((FAIL + 1))
fi

set -e

echo ""
echo "============================================"
echo "  Results: $PASS/$TOTAL passed, $FAIL failed"
echo "============================================"
if [ $FAIL -eq 0 ]; then
    echo "All tests passed!"
    exit 0
else
    echo "$FAIL test(s) failed."
    exit 1
fi
