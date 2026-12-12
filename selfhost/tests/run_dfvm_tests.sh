#!/bin/bash
# DFVM test suite for alang self-hosting compiler (L1)
# Compiles .al programs to DFVM bytecode, runs them, and verifies output.
# Every program also goes through DFVM assembly: the compiler writes the
# text (--emit-dfvm-asm), the DFVM assembler (selfhost/dfvm_as.al) turns it
# into bytecode, and that bytecode must be the same bytes as the compiler's
# own --dfvm output.
#
# Usage:
#   ./selfhost/tests/run_dfvm_tests.sh
#
# L1 (/tmp/parser_test) is built with the C bootstrap when it is missing or
# older than parser.al, and the assembler is built by L1 (see common.sh).
# To run the suite with other programs, set ALANG_COMPILER to a compiler
# and DFVM_AS to an assembler built for this machine.

set +e  # Don't exit on error - we handle failures ourselves

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0
TOTAL=0
KNOWN_FAIL=0

. "$ROOT/selfhost/tests/common.sh"

if [ -n "${ALANG_COMPILER:-}" ]; then
    COMPILER="$ALANG_COMPILER"
else
    if ! ensure_l1 /tmp/parser_test; then
        echo "FAIL: could not build L1 with the bootstrap compiler"
        exit 1
    fi
    COMPILER=/tmp/parser_test
fi
cd "$ROOT"

if [ -z "${DFVM_AS:-}" ]; then
    DFVM_AS="$TMPDIR/dfvm-as"
    if ! build_exe "$ROOT/selfhost/dfvm_as.al" "$DFVM_AS" "$TMPDIR/dfvm-as.log"; then
        echo "FAIL: could not build the DFVM assembler (selfhost/dfvm_as.al)"
        cat "$TMPDIR/dfvm-as.log"
        exit 1
    fi
fi

# via_assembly NAME AL_FILE DFVM_FILE
# Compiles AL_FILE to DFVM assembly, assembles it, and checks that the
# result is byte-identical to DFVM_FILE (the compiler's own bytecode).
# Prints the failure and returns 1 if any step fails.
via_assembly() {
    local name="$1" al_file="$2" dfvm_file="$3"
    local asm_file="$TMPDIR/${name}.dfasm"
    local asm_dfvm="$TMPDIR/${name}.asm.dfvm"
    if ! $COMPILER "$al_file" "$asm_file" --emit-dfvm-asm > "$TMPDIR/${name}_asm.log" 2>&1; then
        echo "FAIL: $name - writing DFVM assembly failed"
        cat "$TMPDIR/${name}_asm.log"
        return 1
    fi
    if ! "$DFVM_AS" "$asm_file" "$asm_dfvm" --bytecode > "$TMPDIR/${name}_as.log" 2>&1; then
        echo "FAIL: $name - the DFVM assembler rejected the compiler's text"
        cat "$TMPDIR/${name}_as.log"
        return 1
    fi
    if ! cmp -s "$dfvm_file" "$asm_dfvm"; then
        echo "FAIL: $name - assembled bytecode differs from the --dfvm output"
        return 1
    fi
    return 0
}

# dfvm_test NAME SOURCE EXPECTED_OUTPUT
# Compiles SOURCE to .dfvm, runs it, checks stdout matches EXPECTED_OUTPUT
dfvm_test() {
    local name="$1"
    local src="$2"
    local expected="$3"
    TOTAL=$((TOTAL + 1))

    local al_file="$TMPDIR/${name}.al"
    local dfvm_file="$TMPDIR/${name}.dfvm"

    echo "$src" > "$al_file"

    # Compile to DFVM bytecode
    if ! $COMPILER "$al_file" "$dfvm_file" --dfvm > "$TMPDIR/${name}_compile.log" 2>&1; then
        echo "FAIL: $name - DFVM compilation failed"
        cat "$TMPDIR/${name}_compile.log"
        FAIL=$((FAIL + 1))
        return 1
    fi

    # Check DFVM file was created and has magic bytes
    local magic
    magic=$(xxd -l 4 "$dfvm_file" 2>/dev/null | awk '{print $2}')
    if [ "$magic" != "4644" ] && [ "$magic" != "4446" ]; then
        # DFVM magic is "DFVM" = 44 46 56 4d, xxd shows as "4446" or similar
        if ! xxd "$dfvm_file" | head -1 | grep -q "DFVM"; then
            echo "FAIL: $name - output is not valid DFVM (magic=$magic)"
            FAIL=$((FAIL + 1))
            return 1
        fi
    fi

    # The same program through DFVM assembly must give the same bytecode
    if ! via_assembly "$name" "$al_file" "$dfvm_file"; then
        FAIL=$((FAIL + 1))
        return 1
    fi

    run_and_check "$name" "$dfvm_file" "$expected"
}

# run_and_check NAME DFVM_FILE EXPECTED_OUTPUT
# Runs the bytecode with the interpreter and compares what it prints.
run_and_check() {
    local name="$1"
    local dfvm_file="$2"
    local expected="$3"

    # Run DFVM bytecode
    local output
    output=$($COMPILER "$dfvm_file" /dev/null --run-dfvm 2>"$TMPDIR/${name}_run.log" || true | tr -d "\000")
    local rc=$?

    if [ $rc -ne 0 ]; then
        echo "FAIL: $name - DFVM interpreter exited with code $rc"
        cat "$TMPDIR/${name}_run.log"
        FAIL=$((FAIL + 1))
        return 1
    fi

    # Check output (strip DFVM RUN / DFVM DONE markers)
    local clean_output
    clean_output=$(echo "$output" | tr -d "\000" | sed "s/DFVM RUN//g; s/DFVM DONE//g" | tr -d " \n" | head -c 1000)

    local clean_expected
    clean_expected=$(echo "$expected" | tr -d ' \n')

    if [ "$clean_output" = "$clean_expected" ]; then
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name - expected '$clean_expected', got '$clean_output'"
        echo "  raw output: $output"
        FAIL=$((FAIL + 1))
    fi
}

# dfvm_asm_test NAME ASSEMBLY EXPECTED_OUTPUT
# Assembles hand-written DFVM assembly, runs it, checks stdout.
dfvm_asm_test() {
    local name="$1"
    local text="$2"
    local expected="$3"
    TOTAL=$((TOTAL + 1))

    local asm_file="$TMPDIR/${name}.dfasm"
    local dfvm_file="$TMPDIR/${name}.dfvm"
    printf '%s\n' "$text" > "$asm_file"

    if ! "$DFVM_AS" "$asm_file" "$dfvm_file" --bytecode > "$TMPDIR/${name}_as.log" 2>&1; then
        echo "FAIL: $name - the DFVM assembler failed"
        cat "$TMPDIR/${name}_as.log"
        FAIL=$((FAIL + 1))
        return 1
    fi
    run_and_check "$name" "$dfvm_file" "$expected"
}

# dfvm_asm_error_test NAME ASSEMBLY EXPECTED_MESSAGE
# The assembler must reject ASSEMBLY: exit status 1, no output file, and
# an error that contains EXPECTED_MESSAGE (which starts with the line
# number, as in ":3: error: unknown label").
dfvm_asm_error_test() {
    local name="$1"
    local text="$2"
    local expected="$3"
    TOTAL=$((TOTAL + 1))

    local asm_file="$TMPDIR/${name}.dfasm"
    local dfvm_file="$TMPDIR/${name}.dfvm"
    printf '%s\n' "$text" > "$asm_file"
    rm -f "$dfvm_file"

    "$DFVM_AS" "$asm_file" "$dfvm_file" --bytecode > "$TMPDIR/${name}_as.log" 2>&1
    local rc=$?
    if [ $rc -ne 1 ]; then
        echo "FAIL: $name - expected exit status 1, got $rc"
        FAIL=$((FAIL + 1))
    elif [ -e "$dfvm_file" ]; then
        echo "FAIL: $name - an output file was written for bad input"
        FAIL=$((FAIL + 1))
    elif ! grep -qF -- "$expected" "$TMPDIR/${name}_as.log"; then
        echo "FAIL: $name - expected an error with '$expected', got:"
        cat "$TMPDIR/${name}_as.log"
        FAIL=$((FAIL + 1))
    else
        echo "PASS: $name"
        PASS=$((PASS + 1))
    fi
}

# dfvm_test_known_fail NAME SOURCE EXPECTED_OUTPUT
# Same as dfvm_test but expected to fail (known bug)
dfvm_test_known_fail() {
    local name="$1"
    local src="$2"
    local expected="$3"
    TOTAL=$((TOTAL + 1))
    KNOWN_FAIL=$((KNOWN_FAIL + 1))

    local al_file="$TMPDIR/${name}.al"
    local dfvm_file="$TMPDIR/${name}.dfvm"

    echo "$src" > "$al_file"

    if ! $COMPILER "$al_file" "$dfvm_file" --dfvm > "$TMPDIR/${name}_compile.log" 2>&1; then
        echo "KNOWN-FAIL: $name (compilation failed - expected)"
        FAIL=$((FAIL + 1))
        return 1
    fi

    local output
    output=$($COMPILER "$dfvm_file" /dev/null --run-dfvm 2>"$TMPDIR/${name}_run.log" || true | tr -d "\000")

    local clean_output
    clean_output=$(echo "$output" | tr -d "\000" | sed "s/DFVM RUN//g; s/DFVM DONE//g" | tr -d " \n" | head -c 1000)

    local clean_expected
    clean_expected=$(echo "$expected" | tr -d " \n")

    if [ "$clean_output" = "$clean_expected" ]; then
        echo "UNEXPECTED-PASS: $name - test passed but was expected to fail!"
        PASS=$((PASS + 1))
    else
        echo "KNOWN-FAIL: $name (expected '$clean_expected', got '$clean_output')"
        FAIL=$((FAIL + 1))
    fi
}


echo "============================================"
echo "  alang DFVM Bytecode Test Suite"
echo "============================================"
echo ""

echo "--- Basic Programs ---"
dfvm_test "dfvm_minimal" \
    'fn main() { mut r = 0 }' \
    ""

dfvm_test "dfvm_println_int" \
    'fn main() { println(42) }' \
    "42"

dfvm_test "dfvm_println_neg" \
    'fn main() { println(-7) }' \
    "-7"

dfvm_test "dfvm_println_zero" \
    'fn main() { println(0) }' \
    "0"

echo ""
echo "--- Arithmetic ---"
dfvm_test "dfvm_add" \
    'fn main() { let a = 10 + 20 println(a) }' \
    "30"

dfvm_test "dfvm_sub" \
    'fn main() { let a = 50 - 8 println(a) }' \
    "42"

dfvm_test "dfvm_mul" \
    'fn main() { let a = 6 * 7 println(a) }' \
    "42"

dfvm_test "dfvm_div" \
    'fn main() { let a = 84 / 2 println(a) }' \
    "42"

dfvm_test "dfvm_mod" \
    'fn main() { let a = 17 % 5 println(a) }' \
    "2"

dfvm_test "dfvm_precedence" \
    'fn main() { let a = 2 + 3 * 4 println(a) }' \
    "14"

echo ""
echo "--- Function Calls ---"
dfvm_test "dfvm_two_fns" \
    'fn helper() { mut r = 1 }
fn main() { println(42) }' \
    "42"

dfvm_test "dfvm_fn_no_args" \
    'fn foo() { mut r = 42 }
fn main() { let x = foo() println(x) }' \
    "42"

dfvm_test "dfvm_fn_with_args" \
    'fn add(a, b) { mut r = a + b }
fn main() { let x = add(3, 4) println(x) }' \
    "7"

dfvm_test "dfvm_fn_nested" \
    'fn inc(x) { mut r = x + 1 }
fn add(a, b) { mut r = a + b }
fn main() { let x = add(inc(5), inc(10)) println(x) }' \
    "17"

echo ""
echo "--- Control Flow ---"
dfvm_test "dfvm_if_true" \
    'fn main() { let x = 10 if x > 5 { println(1) } else { println(0) } }' \
    "1"

dfvm_test "dfvm_if_false" \
    'fn main() { let x = 3 if x > 5 { println(1) } else { println(0) } }' \
    "0"

dfvm_test "dfvm_while_loop" \
    'fn main() { let i = 0 while i < 5 { println(i) mut i = i + 1 } }' \
    "01234"

dfvm_test "dfvm_while_sum" \
    'fn main() { let i = 0 let s = 0 while i < 10 { mut s = s + i mut i = i + 1 } println(s) }' \
    "45"

echo ""
echo "--- Recursion ---"
dfvm_test "dfvm_fib10" \
    'fn fib(n) { if n < 2 { mut r = n } else { mut r = fib(n - 1) + fib(n - 2) } }
fn main() { let x = fib(10) println(x) }' \
    "55"

dfvm_test "dfvm_factorial" \
    'fn fact(n) { if n <= 1 { mut r = 1 } else { mut r = n * fact(n - 1) } }
fn main() { let x = fact(5) println(x) }' \
    "120"

echo ""
echo "--- Strings ---"
dfvm_test "dfvm_string_hello" \
    'fn main() { println("Hello, World!") }' \
    "Hello,World!"

dfvm_test "dfvm_string_empty" \
    'fn main() { println("") }' \
    ""

# More than 1023 strings in one program.  dfvm_str_add kept a table of
# 1024 slots without a bound: the compiler crashed, or wrote a program
# with wrong strings, from the 1024th string on.
many_puts=$(printf 'puts(""); %.0s' $(seq 1 100))
many_src=""
for n in 1 2 3 4 5 6 7 8 9 10 11; do
    many_src="${many_src}fn f$n() (r: i64) { $many_puts mut r = 0 }
"
done
dfvm_test "dfvm_string_many" \
    "${many_src}fn main() (r: i64) { puts(\"al\"); f1(); f2(); f3(); f4(); f5(); f6(); f7(); f8(); f9(); f10(); f11(); puts(\"ang\"); mut r = 0 }" \
    "alang"

# && and || had no bytecode: both operands stayed on the stack and the
# result was the right one.
dfvm_test "dfvm_logical_and_or" \
    'fn main() (r: i64) { let z: i64 = 0; let five: i64 = 5; println(five < 3 && z == 0); println(five > 3 && z == 0); println(five < 3 || z == 0); println(five < 3 || z == 1); println(!(five < 3 && z == 0)); if five > 3 && z == 0 { println(7) }; if five < 3 || z == 1 { println(8) }; let n: i64 = 0; while n < 3 && five > 3 { mut n = n + 1 }; println(n); mut r = 0 }' \
    "0110173"

# Unary !: the logical not of a bool and the bitwise not of an integer, as
# in native code.
dfvm_test "dfvm_unary_not" \
    'fn small(a: i64) (r: bool) { mut r = a < 10 } fn main() (r: i64) { let z: i64 = 0; let five: i64 = 5; let t: bool = true; println(!t); println(!(z < five)); println(!(five < z)); println(!small(50)); println(!five + 10); println(five & !(1 << 2)); println(!z + 3); if !small(50) { println(9) }; mut r = 0 }' \
    "00114129"

echo ""
echo "--- Global Variables ---"
dfvm_test "dfvm_global_read" \
    'let g_val = 42
fn main() { println(g_val) }' \
    "42"

dfvm_test "dfvm_global_write" \
    'let g_val = 10
fn main() { mut g_val = 99 println(g_val) }' \
    "99"

echo ""
echo "--- Comparison Operators ---"
dfvm_test "dfvm_cmp_eq" \
    'fn main() { if 5 == 5 { println(1) } else { println(0) } }' \
    "1"

dfvm_test "dfvm_cmp_ne" \
    'fn main() { if 5 != 3 { println(1) } else { println(0) } }' \
    "1"

dfvm_test "dfvm_cmp_lt" \
    'fn main() { if 3 < 5 { println(1) } else { println(0) } }' \
    "1"

dfvm_test "dfvm_cmp_ge" \
    'fn main() { if 5 >= 5 { println(1) } else { println(0) } }' \
    "1"

echo ""
echo "--- Bitwise Operators ---"
dfvm_test "dfvm_bit_and" \
    'fn main() { let a = 255 & 15 println(a) }' \
    "15"

dfvm_test "dfvm_bit_or" \
    'fn main() { let a = 240 | 15 println(a) }' \
    "255"

dfvm_test "dfvm_bit_shl" \
    'fn main() { let a = 1 << 8 println(a) }' \
    "256"

echo ""
echo "--- Coroutines ---"
dfvm_test "dfvm_coro_create" \
    'coro gen() (r: i32) { yield 42 }
fn main() { let s = __coro_create(gen); println(999) }' \
    "999"

dfvm_test "dfvm_coro_single_yield" \
    'coro gen() (r: i32) { yield 42 }
fn main() { let s = __coro_create(gen); let v = __coro_resume(s); println(v) }' \
    "42"

dfvm_test "dfvm_coro_multi_yield" \
    'coro doubler() (r: i32) { yield 100; yield 200; yield 300 }
fn main() { let s = __coro_create(doubler); let v1 = __coro_resume(s); println(v1); let v2 = __coro_resume(s); println(v2); let v3 = __coro_resume(s); println(v3) }' \
    "100200300"

dfvm_test "dfvm_coro_with_params" \
    'coro counter(n: i32) (r: i32) { yield n; yield n + 1; yield n + 2 }
fn main() { let s = __coro_create(counter, 5); let v1 = __coro_resume(s); println(v1); let v2 = __coro_resume(s); println(v2); let v3 = __coro_resume(s); println(v3) }' \
    "567"

dfvm_test "dfvm_coro_interleaved" \
    'coro gen1() (r: i32) { yield 10; yield 20 }
coro gen2() (r: i32) { yield 100; yield 200 }
fn main() { let s1 = __coro_create(gen1); let s2 = __coro_create(gen2); let a = __coro_resume(s1); println(a); let b = __coro_resume(s2); println(b); let c = __coro_resume(s1); println(c); let d = __coro_resume(s2); println(d) }' \
    "1010020200"

dfvm_test "dfvm_coro_done_not_done"     'coro gen() (r: i32) { yield 42 }
fn main() { let s = __coro_create(gen); let v = __coro_resume(s); let d = __coro_done(s); println(d) }'     "0"

dfvm_test "dfvm_coro_done_finished"     'coro gen() (r: i32) { yield 42 }
fn main() { let s = __coro_create(gen); let v1 = __coro_resume(s); let v2 = __coro_resume(s); let d = __coro_done(s); println(d) }'     "1"

dfvm_test "dfvm_coro_done_no_yield"     'coro gen() (r: i32) { yield 1; yield 2; yield 3 }
fn main() { let s = __coro_create(gen); let d = __coro_done(s); println(d) }'     "0"

dfvm_test "dfvm_coro_loop_yield"     'coro gen() (r: i32) { let i = 0; while i < 3 { yield i; mut i = i + 1 } }
fn main() { let s = __coro_create(gen); let v1 = __coro_resume(s); println(v1); let v2 = __coro_resume(s); println(v2); let v3 = __coro_resume(s); println(v3) }'     "012"

dfvm_test "dfvm_coro_param_arithmetic"     'coro adder(n: i32) (r: i32) { yield n + 10; yield n + 20; yield n + 30 }
fn main() { let s = __coro_create(adder, 5); let v1 = __coro_resume(s); println(v1); let v2 = __coro_resume(s); println(v2); let v3 = __coro_resume(s); println(v3) }'     "152535"

dfvm_test "dfvm_coro_done_immediate"     'coro gen() (r: i32) { yield 99 }
fn main() { let s = __coro_create(gen); let d = __coro_done(s); println(d) }'     "0"



echo "--- Channel Builtins ---"
dfvm_test "dfvm_chan_create" \
    'fn main() { let ch = __chan_create(4); println(ch > 0) }' \
    "1"

dfvm_test "dfvm_chan_send_recv" \
    'fn main() { let ch = __chan_create(4); let s = __chan_send(ch, 42); let v = __chan_recv(ch); println(v) }' \
    "42"

dfvm_test "dfvm_chan_multi" \
    'fn main() { let ch = __chan_create(8); let s1 = __chan_send(ch, 10); let s2 = __chan_send(ch, 20); let s3 = __chan_send(ch, 30); let v1 = __chan_recv(ch); let v2 = __chan_recv(ch); let v3 = __chan_recv(ch); println(v1); println(v2); println(v3) }' \
    "102030"

dfvm_test "dfvm_chan_full" \
    'fn main() { let ch = __chan_create(2); let s1 = __chan_send(ch, 1); let s2 = __chan_send(ch, 2); let s3 = __chan_send(ch, 3); println(s1); println(s2); println(s3) }' \
    "110"

dfvm_test "dfvm_chan_empty" \
    'fn main() { let ch = __chan_create(4); let v = __chan_recv(ch); println(v) }' \
    "0"

dfvm_test "dfvm_chan_wraparound" \
    'fn main() { let ch = __chan_create(2); let a = __chan_send(ch, 100); let b = __chan_send(ch, 200); let c = __chan_send(ch, 300); let v1 = __chan_recv(ch); let d = __chan_send(ch, 300); let v2 = __chan_recv(ch); let v3 = __chan_recv(ch); println(v1); println(v2); println(v3) }' \
    "100200300"


echo "--- Stream Types ---"
dfvm_test "dfvm_stream_coro" \
    'coro gen() (r: stream<i32>) { yield 42 }
fn main() { let s = __coro_create(gen); let v = __coro_resume(s); println(v) }' \
    "42"

dfvm_test "dfvm_stream_coro_multi" \
    'coro gen() (r: stream<i32>) { yield 1; yield 2; yield 3 }
fn main() { let s = __coro_create(gen); let v1 = __coro_resume(s); let v2 = __coro_resume(s); let v3 = __coro_resume(s); println(v1); println(v2); println(v3) }' \
    "123"

dfvm_test "dfvm_stream_coro_params" \
    'coro counter(n: i32) (r: stream<i32>) { yield n; yield n + 1; yield n + 2 }
fn main() { let s = __coro_create(counter, 10); let v1 = __coro_resume(s); let v2 = __coro_resume(s); let v3 = __coro_resume(s); println(v1); println(v2); println(v3) }' \
    "101112"

echo "--- DFVM Closures ---"
dfvm_test "dfvm_closure_1param" \
    'fn main() (r: i32) { let f = |x| x * 2; let result = __call_fn(f, 21); println(result); mut r = 0 }' \
    "42"

dfvm_test "dfvm_closure_2param" \
    'fn main() (r: i32) { let add = |x, y| x + y; let result = __call_fn(add, 15, 27); println(result); mut r = 0 }' \
    "42"

dfvm_test "dfvm_closure_3param" \
    'fn main() (r: i32) { let f = |a, b, c| a * 100 + b * 10 + c; let result = __call_fn(f, 1, 2, 3); println(result); mut r = 0 }' \
    "123"

dfvm_test "dfvm_closure_multi" \
    'fn main() (r: i32) { let double = |x| x * 2; let add = |x, y| x + y; let r1 = __call_fn(double, 21); println(r1); let r2 = __call_fn(add, 15, 27); println(r2); let r3 = __call_fn(double, 100); println(r3); mut r = 0 }' \
    "4242200"

dfvm_test "dfvm_closure_addr" \
    'fn main() (r: i32) { let f = |x| x + 1; let addr = f; if addr > 0 { println(1) } else { println(0) }; mut r = 0 }' \
    "1"

echo "--- DFVM assembly written by the compiler ---"
# Each of these also runs through via_assembly (see dfvm_test).

dfvm_test "dfvm_forward_call" \
    'fn main() { println(later(5)) }
fn first(x: i64) (r: i64) { mut r = x + 1 }
fn later(x: i64) (r: i64) { mut r = first(x) + 100 }' \
    "106"

dfvm_test "dfvm_mutual_recursion" \
    'fn is_even(n: i64) (r: i64) { if n == 0 { mut r = 1 } else { mut r = is_odd(n - 1) } }
fn is_odd(n: i64) (r: i64) { if n == 0 { mut r = 0 } else { mut r = is_even(n - 1) } }
fn main() { println(is_even(10)); println(is_even(7)) }' \
    "10"

dfvm_test "dfvm_twelve_closures" \
    'fn main() (r: i32) { let c0 = |x| x + 0; let c1 = |x| x + 1; let c2 = |x| x + 2; let c3 = |x| x + 3; let c4 = |x| x + 4; let c5 = |x| x + 5; let c6 = |x| x + 6; let c7 = |x| x + 7; let c8 = |x| x + 8; let c9 = |x| x + 9; let c10 = |x| x + 10; let c11 = |x| x + 11; println(__call_fn(c0, 100)); println(__call_fn(c9, 100)); println(__call_fn(c10, 100)); println(__call_fn(c11, 100)); mut r = 0 }' \
    "100109110111"

dfvm_test "dfvm_string_with_semicolon" \
    'fn main() { println("a;b"); println(";;c") }' \
    "a;b;;c"

dfvm_test "dfvm_string_with_backslash" \
    'fn main() { println("tab\there") }' \
    'tab\there'

dfvm_test "dfvm_large_constants" \
    'fn main() { println(9223372036854775807); println(0 - 9223372036854775807); println(4294967296) }' \
    "9223372036854775807-92233720368547758074294967296"

dfvm_test "dfvm_globals_through_assembly" \
    'let g_a = 7
let g_zero = 0
let g_b = 35
fn bump() (r: i64) { mut g_zero = g_zero + g_a; mut r = g_zero }
fn main() { let x = bump(); println(bump() + g_b) }' \
    "49"

echo "--- DFVM assembly written by hand ---"

dfvm_asm_test "asm_hello" \
    ';; the smallest program
.func @main
    push_str "hello"
    call_builtin println_str 1
    pop
    push_i64 0
    ret
.endfunc' \
    "hello"

# Named labels, a loop and the three kinds of slot, as in the example of
# design document 15 ("DFVM Text Format").
dfvm_asm_test "asm_named_labels" \
    '.func @sum_to
    param n: i64
    ret acc: i64
    local i: i64
    push_i64 0
    pop_local acc
    push_i64 1
    pop_local i
loop:
    push_local i
    push_local n
    i64.gt
    br_if done
    push_local acc
    push_local i
    i64.add
    pop_local acc
    push_local i
    push_i64 1
    i64.add
    pop_local i
    br loop
done:
    push_local acc
    ret
.endfunc

.func @main
    push_i64 100
    call @sum_to 1
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "5050"

# The same label name in two functions, a function used before its text,
# and main in front of the functions it calls.
dfvm_asm_test "asm_labels_per_function" \
    '.func @main
    push_i64 5
    call @clamp_low 1
    call_builtin println_i64 1
    pop
    push_i64 50
    call @clamp_high 1
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc
.func @clamp_low
    param v: i64
    push_local v
    push_i64 10
    i64.ge
    br_if out
    push_i64 10
    pop_local v
out:
    push_local v
    ret
.endfunc
.func @clamp_high
    param v: i64
    push_local v
    push_i64 20
    i64.le
    br_if out
    push_i64 20
    pop_local v
out:
    push_local v
    ret
.endfunc' \
    "1020"

dfvm_asm_test "asm_globals" \
    '.global @counter: i64 = 40
.global @unset: i64 = 0
.global @negative: i64 = -3
.func @main
    push_global @counter
    push_i64 2
    i64.add
    pop_global @counter
    push_global @counter
    call_builtin println_i64 1
    pop
    push_global @unset
    call_builtin println_i64 1
    pop
    push_global @negative
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "420-3"

# A function value: push_fn, then call_ptr with the function value and its
# two arguments (3 values).
dfvm_asm_test "asm_function_value" \
    '.func @main
    local f: i64
    br over
.func @mul_add
    param a: i64
    param b: i64
    push_local a
    push_local b
    i64.mul
    push_i64 1
    i64.add
    ret
.endfunc
over:
    push_fn @mul_add
    pop_local f
    push_local f
    push_i64 6
    push_i64 7
    call_ptr 3
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "43"

dfvm_asm_test "asm_string_escapes" \
    '.func @main
    push_str "q\"q \x41\x42 back\\slash ; no comment"   ; a comment
    call_builtin println_str 1
    pop
    push_i64 0
    ret
.endfunc' \
    'q"q AB back\slash ; no comment'

dfvm_asm_test "asm_arithmetic" \
    '.func @main
    push_i64 -17
    push_i64 5
    i64.div
    call_builtin println_i64 1
    pop
    push_i64 -17
    push_i64 5
    i64.rem
    call_builtin println_i64 1
    pop
    push_i64 6
    i64.neg
    call_builtin println_i64 1
    pop
    push_i64 0
    i64.eqz
    push_i64 3
    i64.shl
    push_i64 12
    i64.xor
    call_builtin println_i64 1
    pop
    push_i64 -9223372036854775808
    push_i64 1
    i64.add
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "-3-2-64-9223372036854775807"

# A builtin may be given by its number (4 is println_str).
dfvm_asm_test "asm_builtin_by_number" \
    '.func @main
    push_str "by number"
    call_builtin 4 1
    pop
    push_i64 0
    ret
.endfunc' \
    "by number"

echo "--- DFVM assembler errors ---"

dfvm_asm_error_test "asm_err_unknown_instruction" \
    '.func @main
    push_i64 1
    frobnicate 3
    ret
.endfunc' \
    ":3: error: unknown instruction: frobnicate"

dfvm_asm_error_test "asm_err_unknown_label" \
    '.func @main
    br nowhere
    ret
.endfunc' \
    ":2: error: unknown label: nowhere"

# A label of another function is not visible.
dfvm_asm_error_test "asm_err_label_of_other_function" \
    '.func @other
there:
    push_i64 0
    ret
.endfunc
.func @main
    br there
.endfunc' \
    ":7: error: unknown label: there"

dfvm_asm_error_test "asm_err_label_twice" \
    '.func @main
again:
    push_i64 0
again:
    ret
.endfunc' \
    ":4: error: defined twice: again"

dfvm_asm_error_test "asm_err_function_twice" \
    '.func @main
    push_i64 0
    ret
.endfunc
.func @main
    push_i64 0
    ret
.endfunc' \
    ":5: error: defined twice: main"

dfvm_asm_error_test "asm_err_unknown_function" \
    '.func @main
    call @missing 0
    ret
.endfunc' \
    ":2: error: unknown function: missing"

dfvm_asm_error_test "asm_err_unknown_local" \
    '.func @main
    local a: i64
    push_local b
    ret
.endfunc' \
    ":3: error: unknown local: b"

dfvm_asm_error_test "asm_err_unknown_global" \
    '.func @main
    push_global @g
    ret
.endfunc' \
    ":2: error: unknown global: g"

dfvm_asm_error_test "asm_err_bad_number" \
    '.func @main
    push_i64 12x
    ret
.endfunc' \
    ":2: error: expected a number: 12x"

dfvm_asm_error_test "asm_err_open_string" \
    '.func @main
    push_str "no end
    ret
.endfunc' \
    ":2: error: string without closing quote"

dfvm_asm_error_test "asm_err_extra_text" \
    '.func @main
    push_i64 1 2
    ret
.endfunc' \
    ":2: error: unexpected text: 2"

dfvm_asm_error_test "asm_err_missing_endfunc" \
    '.func @main
    push_i64 0
    ret' \
    ":3: error: .func without .endfunc"

dfvm_asm_error_test "asm_err_no_main" \
    '.func @helper
    push_i64 0
    ret
.endfunc' \
    ": error: no function named main"

echo ""
echo "============================================"
echo "  Results: $PASS/$TOTAL passed, $FAIL failed ($KNOWN_FAIL known failures)"
echo "============================================"
if [ $FAIL -eq 0 ]; then
    echo "All DFVM tests passed!"
    exit 0
else
    echo "$FAIL test(s) failed."
    exit 1
fi
