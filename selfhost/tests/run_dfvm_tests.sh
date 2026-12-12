#!/bin/bash
# DFVM test suite for alang self-hosting compiler (L1)
# Compiles .al programs to DFVM bytecode, runs them, and verifies output.
# Every program also goes through DFVM assembly: the compiler writes the
# text (--emit-dfvm-asm), the DFVM assembler (selfhost/dfvm_as.al) turns it
# into bytecode, and that bytecode must be the same bytes as the compiler's
# own --dfvm output.
#
# The assembler also writes object files (--object).  Every program whose
# instructions object files can hold is assembled to an object file for
# this machine, linked with the system linker and run, and must print the
# same as under the interpreter.
#
# Usage:
#   ./selfhost/tests/run_dfvm_tests.sh
#
# Environment:
#   ALANG_COMPILER, DFVM_AS   see below
#   DFVM_NATIVE=0             leave out everything that needs the linker
#   DFVM_CROSS_AARCH64=1      on Linux x86-64 with aarch64-linux-gnu-ld and
#                             qemu-aarch64: also link and run the programs
#                             as aarch64 Linux objects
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

NATIVE_RUN=0
NATIVE_SKIP=0

# link_object EXE OBJECT...
# Links object files written by the assembler for this machine into EXE.
link_object() {
    local exe="$1"
    shift
    if [ "$(uname -s)" = "Darwin" ]; then
        ld -arch arm64 -platform_version macos 14.0 14.0 -o "$exe" "$@" \
            -l System -syslibroot "$ALANG_SDK" -e _main
    else
        ld -o "$exe" "$@"
    fi
}

# clean_text
# Filters stdin the way the checks compare output: no NUL bytes, blanks or
# newlines, at most 1000 bytes.
clean_text() {
    tr -d '\000 \n' | head -c 1000
}

# native_check NAME EXPECTED_OUTPUT
# Assembles $TMPDIR/NAME.dfasm to an object file, links it, runs it, and
# compares what it prints.  Returns 0 when the output is right, and also
# when the program uses something object files cannot hold yet (counted in
# NATIVE_SKIP).  Prints the failure and returns 1 otherwise.
native_check() {
    local name="$1"
    local expected="$2"
    [ "${DFVM_NATIVE:-1}" = "0" ] && return 0
    local asm_file="$TMPDIR/${name}.dfasm"
    local obj="$TMPDIR/${name}.o"
    local exe="$TMPDIR/${name}.exe"
    local log="$TMPDIR/${name}_obj.log"
    if ! "$DFVM_AS" "$asm_file" "$obj" --object > "$log" 2>&1; then
        if grep -q "is not supported in object files yet" "$log"; then
            NATIVE_SKIP=$((NATIVE_SKIP + 1))
            return 0
        fi
        echo "FAIL: $name - the DFVM assembler could not write an object file"
        cat "$log"
        return 1
    fi
    if ! link_object "$exe" "$obj" > "$log" 2>&1; then
        echo "FAIL: $name - the linker rejected the object file"
        cat "$log"
        return 1
    fi
    local clean_expected
    clean_expected=$(echo "$expected" | tr -d ' \n')
    local got
    got=$("$exe" 2>/dev/null | clean_text)
    if [ "$got" != "$clean_expected" ]; then
        echo "FAIL: $name - as native code it printed '$got', expected '$clean_expected'"
        return 1
    fi
    if [ "${DFVM_CROSS_AARCH64:-0}" = "1" ]; then
        if ! "$DFVM_AS" "$asm_file" "$obj" --object --target=linux --aarch64 > "$log" 2>&1 \
            || ! aarch64-linux-gnu-ld -o "$exe" "$obj" > "$log" 2>&1; then
            echo "FAIL: $name - no aarch64 Linux program from the object file"
            cat "$log"
            return 1
        fi
        got=$(qemu-aarch64 "$exe" 2>/dev/null | clean_text)
        if [ "$got" != "$clean_expected" ]; then
            echo "FAIL: $name - as aarch64 Linux code it printed '$got', expected '$clean_expected'"
            return 1
        fi
    fi
    NATIVE_RUN=$((NATIVE_RUN + 1))
    return 0
}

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
# Runs the bytecode with the interpreter and compares what it prints, then
# does the same with the program as native code (native_check), from
# $TMPDIR/NAME.dfasm.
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

    if [ "$clean_output" != "$clean_expected" ]; then
        echo "FAIL: $name - expected '$clean_expected', got '$clean_output'"
        echo "  raw output: $output"
        FAIL=$((FAIL + 1))
    elif ! native_check "$name" "$expected"; then
        FAIL=$((FAIL + 1))
    else
        echo "PASS: $name"
        PASS=$((PASS + 1))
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

# dfvm_asm_error_test NAME ASSEMBLY EXPECTED_MESSAGE [FORMAT]
# The assembler must reject ASSEMBLY: exit status 1, no output file, and
# an error that contains EXPECTED_MESSAGE (which starts with the line
# number, as in ":3: error: unknown label").  FORMAT is the kind of
# output asked for, --bytecode unless given.
dfvm_asm_error_test() {
    local name="$1"
    local text="$2"
    local expected="$3"
    local format="${4:---bytecode}"
    TOTAL=$((TOTAL + 1))

    local asm_file="$TMPDIR/${name}.dfasm"
    local dfvm_file="$TMPDIR/${name}.dfvm"
    printf '%s\n' "$text" > "$asm_file"
    rm -f "$dfvm_file"

    "$DFVM_AS" "$asm_file" "$dfvm_file" $format > "$TMPDIR/${name}_as.log" 2>&1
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

# dfvm_object_test NAME ASSEMBLY EXPECTED_OUTPUT EXPECTED_STATUS [ARG...]
# For what only native code shows: assembles hand-written DFVM assembly
# to an object file, links it, runs it with the ARGs, and checks what it
# prints and its exit status.
dfvm_object_test() {
    local name="$1"
    local text="$2"
    local expected="$3"
    local status="$4"
    shift 4
    TOTAL=$((TOTAL + 1))

    printf '%s\n' "$text" > "$TMPDIR/${name}.dfasm"
    object_run_check "$name" "$expected" "$status" "$TMPDIR/${name}.dfasm" -- "$@"
}

# object_run_check NAME EXPECTED_OUTPUT EXPECTED_STATUS DFASM... -- [ARG...]
# Assembles each DFASM file to an object file, links them all into one
# program, runs it with the ARGs, and checks output and exit status.
# Counts the test as passed or failed.
object_run_check() {
    local name="$1"
    local expected="$2"
    local status="$3"
    shift 3
    local exe="$TMPDIR/${name}.exe"
    local log="$TMPDIR/${name}_obj.log"
    local objs=()
    while [ $# -gt 0 ] && [ "$1" != "--" ]; do
        if ! "$DFVM_AS" "$1" "$1.o" --object > "$log" 2>&1; then
            echo "FAIL: $name - the DFVM assembler could not write an object file"
            cat "$log"
            FAIL=$((FAIL + 1))
            return 1
        fi
        objs+=("$1.o")
        shift
    done
    shift
    if ! link_object "$exe" "${objs[@]}" > "$log" 2>&1; then
        echo "FAIL: $name - the linker rejected the object files"
        cat "$log"
        FAIL=$((FAIL + 1))
        return 1
    fi
    local got
    got=$("$exe" "$@" 2>/dev/null; echo "[$?]")
    got=$(echo "$got" | clean_text)
    local want
    want=$(echo "$expected[$status]" | tr -d ' \n')
    if [ "$got" = "$want" ]; then
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name - expected '$want' (output and [exit status]), got '$got'"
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

dfvm_asm_error_test "asm_err_param_after_local" \
    '.func @main
    local a: i64
    param b: i64
    push_i64 0
    ret
.endfunc' \
    ":3: error: param after other lines of the function: b"

echo "--- DFVM object files ---"

if [ "${DFVM_NATIVE:-1}" = "0" ]; then
    echo "(left out: DFVM_NATIVE=0)"
else

# The result of main is the exit status of the program.
dfvm_object_test "obj_exit_status" \
    '.func @main
    ret r: i64
    push_i64 6
    push_i64 7
    i64.mul
    ret
.endfunc' \
    "" 42

# main gets the number of arguments and the argument vector.
dfvm_object_test "obj_argc" \
    '.func @main
    param argc: i64
    param argv: i64
    ret r: i64
    push_local argc
    call_builtin println_i64 1
    pop
    push_local argc
    ret
.endfunc' \
    "3" 3 one two

dfvm_object_test "obj_halt" \
    '.func @main
    push_str "before"
    call_builtin println_str 1
    pop
    halt
    push_str "after"
    call_builtin println_str 1
    pop
    push_i64 9
    ret
.endfunc' \
    "before" 0

# The smallest number has no positive counterpart.
dfvm_object_test "obj_smallest_number" \
    '.func @main
    ret r: i64
    push_i64 -9223372036854775808
    call_builtin println_i64 1
    pop
    push_i64 -9223372036854775808
    push_i64 10
    i64.div
    call_builtin println_i64 1
    pop
    push_i64 -9223372036854775808
    push_i64 10
    i64.rem
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "-9223372036854775808-922337203685477580-8" 0

# Division rounds toward zero and the remainder has the sign of the
# dividend; shr keeps the sign.
dfvm_object_test "obj_signed_arithmetic" \
    '.func @show
    param v: i64
    ret r: i64
    push_local v
    call_builtin print_i64 1
    pop
    push_str ","
    call_builtin print_str 1
    ret
.endfunc
.func @main
    ret r: i64
    push_i64 -7
    push_i64 2
    i64.div
    call @show 1
    pop
    push_i64 -7
    push_i64 2
    i64.rem
    call @show 1
    pop
    push_i64 7
    push_i64 -2
    i64.div
    call @show 1
    pop
    push_i64 7
    push_i64 -2
    i64.rem
    call @show 1
    pop
    push_i64 -256
    push_i64 4
    i64.shr
    call @show 1
    pop
    push_i64 1
    push_i64 62
    i64.shl
    call @show 1
    pop
    push_i64 -5
    i64.neg
    call @show 1
    pop
    push_i64 281474976710656
    push_i64 -281474976710656
    i64.lt
    call @show 1
    pop
    push_i64 0
    ret
.endfunc' \
    "-3,-1,-3,1,-16,4611686018427387904,5,0," 0

# 600 slots: more than a frame of the interpreter holds, and far enough
# from the frame pointer to need the long forms of the slot instructions.
obj_many_locals_text() {
    local i
    echo ".func @fill"
    echo "    param a: i64"
    echo "    ret r: i64"
    for i in $(seq 0 599); do echo "    local v$i: i64"; done
    for i in 0 1 15 16 31 32 33 255 256 509 510 511 512 599; do
        echo "    push_local a"
        echo "    push_i64 $i"
        echo "    i64.add"
        echo "    pop_local v$i"
    done
    echo "    push_i64 0"
    for i in 0 1 15 16 31 32 33 255 256 509 510 511 512 599; do
        echo "    push_local v$i"
        echo "    i64.add"
    done
    echo "    push_local v300"
    echo "    i64.add"
    echo "    ret"
    echo ".endfunc"
    echo ".func @main"
    echo "    ret r: i64"
    echo "    push_i64 1000"
    echo "    call @fill 1"
    echo "    call_builtin println_i64 1"
    echo "    pop"
    echo "    push_i64 0"
    echo "    ret"
    echo ".endfunc"
}
dfvm_object_test "obj_many_locals" "$(obj_many_locals_text)" "17280" 0

# 5000 globals: the ones from 4096 on need another instruction on aarch64,
# and so do strings that far into the data.
obj_many_globals_text() {
    local i
    for i in $(seq 0 4999); do echo ".global @g$i: i64 = $((i * 3 - 7000))"; done
    echo ".func @main"
    echo "    ret r: i64"
    for i in 0 4095 4096 4999; do
        echo "    push_global @g$i"
        echo "    call_builtin println_i64 1"
        echo "    pop"
    done
    echo "    push_i64 77"
    echo "    pop_global @g4999"
    echo "    push_global @g4999"
    echo "    push_global @g4998"
    echo "    i64.add"
    echo "    call_builtin println_i64 1"
    echo "    pop"
    echo '    push_str "behind 40000 bytes of globals"'
    echo "    call_builtin println_str 1"
    echo "    pop"
    echo "    push_i64 0"
    echo "    ret"
    echo ".endfunc"
}
dfvm_object_test "obj_many_globals" "$(obj_many_globals_text)" \
    "-7000528552887997 8071 behind40000bytesofglobals" 0

# Two object files: main calls functions of the other file.  Each file
# has its own globals and strings.
TOTAL=$((TOTAL + 1))
cat > "$TMPDIR/obj_two_main.dfasm" <<'DFASM'
.global @count: i64 = 5
.func @main
    ret r: i64
    push_i64 14
    call @triple 1
    call_builtin println_i64 1
    pop
    push_i64 2
    call @triple 1
    pop
    call @report 0
    call_builtin println_i64 1
    pop
    push_global @count
    call_builtin println_i64 1
    pop
    push_str "main file"
    call_builtin println_str 1
    pop
    push_i64 0
    ret
.endfunc
DFASM
cat > "$TMPDIR/obj_two_lib.dfasm" <<'DFASM'
.global @count: i64 = 100
.func @triple
    param x: i64
    ret r: i64
    push_global @count
    push_i64 1
    i64.add
    pop_global @count
    push_local x
    push_i64 3
    i64.mul
    ret
.endfunc
.func @report
    ret r: i64
    push_str "library file"
    call_builtin println_str 1
    pop
    push_global @count
    ret
.endfunc
DFASM
object_run_check "obj_two_files" "42 library file 102 5 main file" 0 \
    "$TMPDIR/obj_two_main.dfasm" "$TMPDIR/obj_two_lib.dfasm" --

fi

echo "--- DFVM object file errors ---"

dfvm_asm_error_test "obj_err_argument_count" \
    '.func @f
    param a: i64
    ret r: i64
    push_local a
    ret
.endfunc
.func @main
    push_i64 1
    push_i64 2
    call @f 2
    ret
.endfunc' \
    ":10: error: the argument count is not the number of parameters of the function" \
    --object

dfvm_asm_error_test "obj_err_builtin" \
    '.func @main
    push_i64 1
    push_i64 2
    call_builtin fadd 2
    ret
.endfunc' \
    ":4: error: this builtin is not supported in object files yet" \
    --object

dfvm_asm_error_test "obj_err_yield" \
    '.func @main
    push_i64 1
    yield
    ret
.endfunc' \
    ":3: error: yield is not supported in object files yet" \
    --object

dfvm_asm_error_test "obj_err_function_value_of_other_file" \
    '.func @main
    push_fn @elsewhere
    ret
.endfunc' \
    ":2: error: push_fn of a function from another file is not supported in object files yet" \
    --object

dfvm_asm_error_test "obj_err_main_parameters" \
    '.func @main
    param a: i64
    param b: i64
    param c: i64
    push_i64 1
    ret
.endfunc' \
    ": error: main takes at most 2 parameters (argc and argv) in an object file" \
    --object

dfvm_asm_error_test "obj_err_outside_function" \
    'push_i64 1
.func @main
    push_i64 1
    ret
.endfunc' \
    ":1: error: instruction outside a function" \
    --object

echo ""
echo "============================================"
echo "  Results: $PASS/$TOTAL passed, $FAIL failed ($KNOWN_FAIL known failures)"
if [ "${DFVM_NATIVE:-1}" != "0" ]; then
    echo "  As native code too: $NATIVE_RUN programs ($NATIVE_SKIP use what object files"
    echo "  cannot hold yet: coroutines, channels, float and string builtins)"
fi
echo "============================================"
if [ $FAIL -eq 0 ]; then
    echo "All DFVM tests passed!"
    exit 0
else
    echo "$FAIL test(s) failed."
    exit 1
fi
