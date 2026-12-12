#!/bin/bash
# DFVM test suite for alang self-hosting compiler (L1)
# Compiles .al programs to DFVM bytecode, runs them, and verifies output.
#
# Usage:
#   ./selfhost/tests/run_dfvm_tests.sh
#
# Prerequisites:
#   - Bootstrap compiler built: cd bootstrap && make minica_test_build
#   - L1 built and linked as /tmp/L1 (or /tmp/parser_test)

set +e  # Don't exit on error - we handle failures ourselves

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0
TOTAL=0
KNOWN_FAIL=0

# Build L1 if not present
LD=/Library/Developer/CommandLineTools/usr/bin/ld
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk

if [ ! -f /tmp/L1 ]; then
    if [ -f /tmp/parser_test ]; then
        cp /tmp/parser_test /tmp/L1
    else
        echo "Building L1..."
        cd "$ROOT/bootstrap" && make minica_test_build > /dev/null 2>&1
        cd "$ROOT"
        ./bootstrap/minica_test_build selfhost/parser.al /tmp/L1.o --aarch64 --mach-o 2>/dev/null
        $LD -arch arm64 -platform_version macos 14.0 14.0 -o /tmp/L1 /tmp/L1.o \
            -l System -syslibroot $SDK -e _main 2>/dev/null
    fi
fi

COMPILER=/tmp/L1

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

echo ""
echo "============================================"
echo "  Results: $PASS/$TOTAL passed, $FAIL failed ($KNOWN_FAIL known failures)"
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

echo "============================================"
if [ $FAIL -eq 0 ]; then
    echo "All DFVM tests passed!"
    exit 0
else
    echo "$FAIL test(s) failed."
    exit 1
fi
