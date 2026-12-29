#!/bin/bash
# DFVM test suite for alang self-hosting compiler (L1)
# Compiles .al programs to DFVM bytecode, runs them, and verifies output.
# Every program also goes through DFVM assembly: the compiler writes the
# text (its default output), the DFVM assembler (selfhost/dfvm_as.al) turns it
# into bytecode, and that bytecode must be the same bytes as the compiler's
# own --dfvm output.
#
# The assembler also writes object files (--object).  Every program whose
# instructions object files can hold is assembled to an object file for
# this machine, linked with the system linker and run, and must print the
# same as under the interpreter.
#
# Programs that use memory or system call instructions run as native code
# only: the interpreter does not run those instructions.
#
# Every program that runs from an object file is also run from memory by
# the assembler itself (--run, the just-in-time path) and must print the
# same once more.
#
# With deno installed, every program that runs as native code also becomes
# a WebAssembly module (--exec --target=web), which must print the same
# (web_check).  run_web_tests.sh has the tests of what only the web has.
#
# Usage:
#   ./selfhost/tests/run_dfvm_tests.sh
#
# Environment:
#   ALANG_COMPILER, DFVM_AS   see below
#   DFVM_NATIVE=0             leave out everything that needs the linker
#                             (and with it the runs from memory)
#   DFVM_RUN=0                leave out the runs from memory (--run)
#   DFVM_EXEC=0               leave out the executable files (--exec)
#   DFVM_WEB=0                leave out the WebAssembly modules
#   DFVM_LIBC=1               macOS: the object files call libSystem
#                             (--object --libc) instead of the kernel; the
#                             runs from memory, the executable files and
#                             the modules are left out, as they have no
#                             such form
#   DFVM_IOS_SIM=1            macOS: the object files are for the iOS
#                             simulator (--target=ios-simulator), linked
#                             with its SDK and run in the simulator that
#                             DFVM_IOS_DEVICE names (default: the booted
#                             one) with xcrun simctl spawn; the rest as
#                             for DFVM_LIBC
#   DFVM_CROSS_AARCH64=1      on Linux x86-64 with aarch64-linux-gnu-ld and
#                             qemu-aarch64: also link and run the programs
#                             as aarch64 Linux objects and executable files
#   DFVM_LLDB=1               also run lldb on a program with DWARF lines
#                             (gdb runs where there is one)
#
# L1 (/tmp/parser_test) is built by the seed (selfhost/seed.sh) when it is
# missing or older than parser.al, and the assembler is built from L1's
# DFVM assembly by a first assembler that the seed builds (see common.sh).  To run
# the suite with other programs, set ALANG_COMPILER to a compiler and
# DFVM_AS to an assembler built for this machine.

set +e  # Don't exit on error - we handle failures ourselves

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0
TOTAL=0
KNOWN_FAIL=0

. "$ROOT/selfhost/tests/common.sh"

if ! use_compiler; then
    echo "FAIL: could not build the compiler (L1) with the seed"
    exit 1
fi
cd "$ROOT"

if ! use_dfvm_as "$TMPDIR"; then
    echo "FAIL: could not build the DFVM assembler (selfhost/dfvm_as.al)"
    [ -f "$TMPDIR/dfvm-as.log" ] && cat "$TMPDIR/dfvm-as.log"
    exit 1
fi

NATIVE_RUN=0
NATIVE_SKIP=0
MEMORY_RUN=0
EXEC_RUN=0
WEB_RUN=0
WEB_SKIP=0
command -v deno > /dev/null || DFVM_WEB=0
OBJ_FLAGS=""
RUN_IN=()
if [ "${DFVM_LIBC:-0}" = "1" ]; then
    OBJ_FLAGS="--libc"
fi
if [ "${DFVM_IOS_SIM:-0}" = "1" ]; then
    OBJ_FLAGS="--target=ios-simulator"
    RUN_IN=(xcrun simctl spawn "${DFVM_IOS_DEVICE:-booted}")
    IOS_SIM_SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
    # the programs are for the simulator, linked with its SDK
    link_object() {
        local exe="$1"
        shift
        ld -arch arm64 -platform_version ios-simulator 18.0 18.0 -o "$exe" "$@" \
            -l System -syslibroot "$IOS_SIM_SDK" -e _alang_main
    }
fi
if [ -n "$OBJ_FLAGS" ]; then
    DFVM_RUN=0
    DFVM_EXEC=0
    DFVM_WEB=0
fi

# clean_text
# Filters stdin the way the checks compare output: no NUL bytes, blanks or
# newlines, at most 1000 bytes.
clean_text() {
    tr -d '\000 \n' | head -c 1000
}

# web_check NAME DFASM WANT [ARG...]
# Makes a WebAssembly module from the file DFASM, runs it with the ARGs
# and compares its output and "[exit status]" with WANT.  Returns 0 when
# they are right, and when the program is not one for the web: the
# assembler says so, or it starts threads or uses sockets, poll and the
# like, which fail in a module (counted in WEB_SKIP).  Prints the failure and returns 1
# otherwise.
web_check() {
    local name="$1" asm_file="$2" want="$3"
    shift 3
    [ "${DFVM_WEB:-1}" = "0" ] && return 0
    local wasm="$TMPDIR/${name}.wasm"
    local log="$TMPDIR/${name}_web.log"
    if grep -q -E 'call_builtin (socket_|os_poll|os_set_nonblock|os_mprotect|os_fork|os_mkdir|target_|thread_spawn|cpu_count)' "$asm_file"; then
        WEB_SKIP=$((WEB_SKIP + 1))
        return 0
    fi
    if ! "$DFVM_AS" "$asm_file" "$wasm" --exec --target=web > "$log" 2>&1; then
        if grep -q "not available on the web" "$log"; then
            WEB_SKIP=$((WEB_SKIP + 1))
            return 0
        fi
        echo "FAIL: $name - the DFVM assembler could not write a WebAssembly module"
        cat "$log"
        return 1
    fi
    local got
    got=$(perl -e 'alarm 60; exec @ARGV' deno run -A "$ROOT/selfhost/tests/web_run.js" \
        "$wasm" "$@" 2> "$log" < /dev/null; echo "[$?]")
    got=$(printf '%s\n' "$got" | clean_text)
    if [ "$got" != "$want" ]; then
        echo "FAIL: $name - as a WebAssembly module: expected '$want' (output and [exit status]), got '$got'"
        cat "$log"
        return 1
    fi
    WEB_RUN=$((WEB_RUN + 1))
    return 0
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
    if ! "$DFVM_AS" "$asm_file" "$obj" --object $OBJ_FLAGS > "$log" 2>&1; then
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
    clean_expected=$(printf '%s\n' "$expected" | tr -d ' \n')
    local got
    got=$("${RUN_IN[@]}" "$exe" 2>/dev/null | clean_text)
    if [ "$got" != "$clean_expected" ]; then
        echo "FAIL: $name - as native code it printed '$got', expected '$clean_expected'"
        return 1
    fi
    if [ "${DFVM_RUN:-1}" != "0" ]; then
        got=$("$DFVM_AS" "$asm_file" --run 2>/dev/null | clean_text)
        if [ "$got" != "$clean_expected" ]; then
            echo "FAIL: $name - run from memory (--run) it printed '$got', expected '$clean_expected'"
            return 1
        fi
        MEMORY_RUN=$((MEMORY_RUN + 1))
    fi
    if [ "${DFVM_EXEC:-1}" != "0" ]; then
        if ! "$DFVM_AS" "$asm_file" "$exe.x" --exec > "$log" 2>&1; then
            echo "FAIL: $name - the DFVM assembler could not write an executable file (--exec)"
            cat "$log"
            return 1
        fi
        got=$("$exe.x" 2>/dev/null | clean_text)
        if [ "$got" != "$clean_expected" ]; then
            echo "FAIL: $name - as an executable file (--exec) it printed '$got', expected '$clean_expected'"
            return 1
        fi
        EXEC_RUN=$((EXEC_RUN + 1))
    fi
    # the exit status is that of the native program
    got=$("${RUN_IN[@]}" "$exe" 2>/dev/null; echo "[$?]")
    got=$(printf '%s\n' "$got" | clean_text)
    web_check "$name" "$asm_file" "$got" || return 1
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
        if [ "${DFVM_EXEC:-1}" != "0" ]; then
            if ! "$DFVM_AS" "$asm_file" "$exe.x" --exec --target=linux --aarch64 > "$log" 2>&1; then
                echo "FAIL: $name - no aarch64 Linux executable file (--exec)"
                cat "$log"
                return 1
            fi
            got=$(qemu-aarch64 "$exe.x" 2>/dev/null | clean_text)
            if [ "$got" != "$clean_expected" ]; then
                echo "FAIL: $name - as an aarch64 Linux executable file it printed '$got', expected '$clean_expected'"
                return 1
            fi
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

    printf '%s\n' "$src" > "$al_file"

    # Compile to DFVM bytecode
    if ! $COMPILER "$al_file" "$dfvm_file" --dfvm > "$TMPDIR/${name}_compile.log" 2>&1; then
        echo "FAIL: $name - DFVM compilation failed"
        cat "$TMPDIR/${name}_compile.log"
        FAIL=$((FAIL + 1))
        return 1
    fi

    # Check DFVM file was created and starts with the magic "DFVM"
    local magic
    magic=$(hex_bytes "$dfvm_file" 0 4)
    if [ "$magic" != "4446564d" ]; then
        echo "FAIL: $name - output is not valid DFVM (magic=$magic)"
        FAIL=$((FAIL + 1))
        return 1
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
    output=$({ $COMPILER "$dfvm_file" /dev/null --run-dfvm 2>"$TMPDIR/${name}_run.log" || true; })
    local rc=$?

    if [ $rc -ne 0 ]; then
        echo "FAIL: $name - DFVM interpreter exited with code $rc"
        cat "$TMPDIR/${name}_run.log"
        FAIL=$((FAIL + 1))
        return 1
    fi

    # Check output
    local clean_output
    clean_output=$(printf '%s\n' "$output" | tr -d " \n" | head -c 1000)

    local clean_expected
    clean_expected=$(printf '%s\n' "$expected" | tr -d ' \n')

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
    local first="$1"
    local objs=()
    while [ $# -gt 0 ] && [ "$1" != "--" ]; do
        if ! "$DFVM_AS" "$1" "$1.o" --object $OBJ_FLAGS > "$log" 2>&1; then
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
    got=$("${RUN_IN[@]}" "$exe" "$@" 2>/dev/null; echo "[$?]")
    got=$(printf '%s\n' "$got" | clean_text)
    local want
    want=$(printf '%s\n' "$expected[$status]" | tr -d ' \n')
    if [ "$got" != "$want" ]; then
        echo "FAIL: $name - expected '$want' (output and [exit status]), got '$got'"
        FAIL=$((FAIL + 1))
        return 1
    fi
    # A program of one file also runs from memory, with the same arguments.
    if [ ${#objs[@]} -eq 1 ] && [ "${DFVM_RUN:-1}" != "0" ]; then
        got=$("$DFVM_AS" "$first" --run "$@" 2>/dev/null; echo "[$?]")
        got=$(printf '%s\n' "$got" | clean_text)
        if [ "$got" != "$want" ]; then
            echo "FAIL: $name - run from memory (--run): expected '$want' (output and [exit status]), got '$got'"
            FAIL=$((FAIL + 1))
            return 1
        fi
        MEMORY_RUN=$((MEMORY_RUN + 1))
    fi
    # And as an executable file that the assembler writes itself.
    if [ ${#objs[@]} -eq 1 ] && [ "${DFVM_EXEC:-1}" != "0" ]; then
        if ! "$DFVM_AS" "$first" "$exe.x" --exec > "$log" 2>&1; then
            echo "FAIL: $name - the DFVM assembler could not write an executable file (--exec)"
            cat "$log"
            FAIL=$((FAIL + 1))
            return 1
        fi
        got=$("$exe.x" "$@" 2>/dev/null; echo "[$?]")
        got=$(printf '%s\n' "$got" | clean_text)
        if [ "$got" != "$want" ]; then
            echo "FAIL: $name - as an executable file (--exec): expected '$want' (output and [exit status]), got '$got'"
            FAIL=$((FAIL + 1))
            return 1
        fi
        EXEC_RUN=$((EXEC_RUN + 1))
    fi
    if [ ${#objs[@]} -eq 1 ] && ! web_check "$name" "$first" "$want" "$@"; then
        FAIL=$((FAIL + 1))
        return 1
    fi
    echo "PASS: $name"
    PASS=$((PASS + 1))
}

# dfvm_native_test NAME SOURCE EXPECTED_OUTPUT
# For programs with memory instructions, which the interpreter does not
# run: compiles SOURCE to bytecode and to assembly, checks that the
# assembled bytecode is the compiler's own, and runs the program as native
# code (native_check).
dfvm_native_test() {
    local name="$1"
    local src="$2"
    local expected="$3"
    TOTAL=$((TOTAL + 1))

    local al_file="$TMPDIR/${name}.al"
    local dfvm_file="$TMPDIR/${name}.dfvm"
    printf '%s\n' "$src" > "$al_file"
    if ! $COMPILER "$al_file" "$dfvm_file" --dfvm > "$TMPDIR/${name}_compile.log" 2>&1; then
        echo "FAIL: $name - DFVM compilation failed"
        cat "$TMPDIR/${name}_compile.log"
        FAIL=$((FAIL + 1))
        return 1
    fi
    if ! via_assembly "$name" "$al_file" "$dfvm_file"; then
        FAIL=$((FAIL + 1))
        return 1
    fi
    local before=$NATIVE_RUN
    if ! native_check "$name" "$expected"; then
        FAIL=$((FAIL + 1))
        return 1
    fi
    if [ "$NATIVE_RUN" = "$before" ]; then
        echo "FAIL: $name - the program did not run as native code"
        cat "$TMPDIR/${name}_obj.log"
        FAIL=$((FAIL + 1))
        return 1
    fi
    echo "PASS: $name"
    PASS=$((PASS + 1))
}

# dfvm_host_test NAME SOURCE EXPECTED_OUTPUT EXPECTED_STATUS
# Like dfvm_native_test, for programs that make system calls: the
# interpreter does not run those, and a program that calls __syscall with
# the numbers of this machine runs here only (object_run_check).
dfvm_host_test() {
    local name="$1"
    local src="$2"
    local expected="$3"
    local status="$4"
    TOTAL=$((TOTAL + 1))

    local al_file="$TMPDIR/${name}.al"
    local dfvm_file="$TMPDIR/${name}.dfvm"
    printf '%s\n' "$src" > "$al_file"
    if ! $COMPILER "$al_file" "$dfvm_file" --dfvm > "$TMPDIR/${name}_compile.log" 2>&1; then
        echo "FAIL: $name - DFVM compilation failed"
        cat "$TMPDIR/${name}_compile.log"
        FAIL=$((FAIL + 1))
        return 1
    fi
    if ! via_assembly "$name" "$al_file" "$dfvm_file"; then
        FAIL=$((FAIL + 1))
        return 1
    fi
    object_run_check "$name" "$expected" "$status" "$TMPDIR/${name}.dfasm" --
}

# dfvm_compile_error_test NAME SOURCE EXPECTED_MESSAGE
# The compiler must refuse to write DFVM output for SOURCE: exit status 1,
# an error that contains EXPECTED_MESSAGE, and no output file.
dfvm_compile_error_test() {
    local name="$1"
    local src="$2"
    local expected="$3"
    TOTAL=$((TOTAL + 1))

    local al_file="$TMPDIR/${name}.al"
    local out_file="$TMPDIR/${name}.dfasm"
    printf '%s\n' "$src" > "$al_file"
    rm -f "$out_file"
    within 10 $COMPILER "$al_file" "$out_file" --emit-dfvm-asm > "$TMPDIR/${name}_compile.log" 2>&1
    local rc=$?
    if [ $rc -ne 1 ]; then
        echo "FAIL: $name - expected exit status 1, got $rc"
        FAIL=$((FAIL + 1))
    elif [ -e "$out_file" ]; then
        echo "FAIL: $name - an output file was written for a program with errors"
        FAIL=$((FAIL + 1))
    elif ! grep -qF -- "$expected" "$TMPDIR/${name}_compile.log"; then
        echo "FAIL: $name - expected an error with '$expected', got:"
        cat "$TMPDIR/${name}_compile.log"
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

    printf '%s\n' "$src" > "$al_file"

    if ! $COMPILER "$al_file" "$dfvm_file" --dfvm > "$TMPDIR/${name}_compile.log" 2>&1; then
        echo "KNOWN-FAIL: $name (compilation failed - expected)"
        FAIL=$((FAIL + 1))
        return 1
    fi

    local output
    output=$({ $COMPILER "$dfvm_file" /dev/null --run-dfvm 2>"$TMPDIR/${name}_run.log" || true; })

    local clean_output
    clean_output=$(printf '%s\n' "$output" | tr -d " \n" | head -c 1000)

    local clean_expected
    clean_expected=$(printf '%s\n' "$expected" | tr -d " \n")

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
    'fn main() (r: i64) { mut r = 0 }' \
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
    'fn helper() (r: i64) { mut r = 1 }
fn main() { println(42) }' \
    "42"

dfvm_test "dfvm_fn_no_args" \
    'fn foo() (r: i64) { mut r = 42 }
fn main() { let x = foo() println(x) }' \
    "42"

dfvm_test "dfvm_fn_with_args" \
    'fn add(a, b) (r: i64) { mut r = a + b }
fn main() { let x = add(3, 4) println(x) }' \
    "7"

dfvm_test "dfvm_fn_nested" \
    'fn inc(x) (r: i64) { mut r = x + 1 }
fn add(a, b) (r: i64) { mut r = a + b }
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
    'fn fib(n) (r: i64) { if n < 2 { mut r = n } else { mut r = fib(n - 1) + fib(n - 2) } }
fn main() { let x = fib(10) println(x) }' \
    "55"

dfvm_test "dfvm_factorial" \
    'fn fact(n) (r: i64) { if n <= 1 { mut r = 1 } else { mut r = n * fact(n - 1) } }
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
    "falsetruetruefalsetrue73"

# Unary !: the logical not of a bool and the bitwise not of an integer, as
# in native code.
dfvm_test "dfvm_unary_not" \
    'fn small(a: i64) (r: bool) { mut r = a < 10 } fn main() (r: i64) { let z: i64 = 0; let five: i64 = 5; let t: bool = true; println(!t); println(!(z < five)); println(!(five < z)); println(!small(50)); println(!five + 10); println(five & !(1 << 2)); println(!z + 3); if !small(50) { println(9) }; mut r = 0 }' \
    "falsefalsetruetrue4129"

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

dfvm_test "dfvm_coro_loop_yield"     'coro gen() (r: i64) { let i = 0; while i < 3 { yield i; mut i = i + 1 } }
fn main() { let s = __coro_create(gen); let v1 = __coro_resume(s); println(v1); let v2 = __coro_resume(s); println(v2); let v3 = __coro_resume(s); println(v3) }'     "012"

dfvm_test "dfvm_coro_param_arithmetic"     'coro adder(n: i32) (r: i32) { yield n + 10; yield n + 20; yield n + 30 }
fn main() { let s = __coro_create(adder, 5); let v1 = __coro_resume(s); println(v1); let v2 = __coro_resume(s); println(v2); let v3 = __coro_resume(s); println(v3) }'     "152535"

dfvm_test "dfvm_coro_done_immediate"     'coro gen() (r: i32) { yield 99 }
fn main() { let s = __coro_create(gen); let d = __coro_done(s); println(d) }'     "0"



echo "--- Channel Builtins ---"
dfvm_test "dfvm_chan_create" \
    'fn main() { let ch = __chan_create(4); println(ch > 0) }' \
    "true"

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

# A closure in a variable is called by the variable's name, like a
# function, and a parameter may have a type.  The call looks at the value
# first (a closure that took variables over is a record, which only
# machine code can make), so this also runs in the interpreter.
dfvm_test "dfvm_closure_called_by_name" \
    'fn apply(f: fn(i64) (i64), x: i64) (r: i64) { mut r = f(x) }
fn main() (r: i32) { let f = |x: i64| x + 1; let g = |x, y| x * y; println(f(41)); println(g(6, 7)); println(f(g(2, 3))); println(apply(f, 9)); mut r = 0 }' \
    "4242710"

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

# An escape in a string literal: \t is a tab, which the assembly writes
# as an escape again.
dfvm_test "dfvm_string_with_backslash" \
    'fn main() { println("tab\there") }' \
    $'tab\there'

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

echo "--- Loops, logic and results ---"

dfvm_test "dfvm_break" \
    'fn first_multiple(n: i64, limit: i64) (r: i64) {
    let i: i64 = 1
    mut r = 0 - 1
    while i < limit {
        if (i % n) == 0 { mut r = i; break }
        mut i = i + 1
    }
}
fn main() { println(first_multiple(7, 100)); println(first_multiple(200, 100)) }' \
    "7-1"

dfvm_test "dfvm_two_breaks_in_one_loop" \
    'fn pick(a: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < 100 {
        if i == a { mut r = 1000 + i; break }
        if i == 5 { mut r = 2000 + i; break }
        mut i = i + 1
    }
}
fn main() { println(pick(3)); println(pick(50)) }' \
    "10032005"

dfvm_test "dfvm_continue" \
    'fn odd_sum(n: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while i < n {
        mut i = i + 1
        if (i % 2) == 0 { continue }
        mut r = r + i
    }
}
fn main() { println(odd_sum(10)) }' \
    "25"

dfvm_test "dfvm_for" \
    'fn main() {
    let s: i64 = 0
    for i in 0..5 { mut s = s + i }
    println(s)
    for j in 3..3 { println(99) }
    for k in 10..13 { println(k) }
}' \
    "10101112"

dfvm_test "dfvm_for_break_continue" \
    'fn for_sum(n: i64) (r: i64) {
    mut r = 0
    for k in 0..n {
        if k == 3 { continue }
        if k == 8 { break }
        mut r = r + k
    }
}
fn main() { println(for_sum(100)); println(for_sum(2)) }' \
    "251"

dfvm_test "dfvm_nested_loops" \
    'fn grid() (r: i64) {
    let j: i64 = 0
    mut r = 0
    for i in 1..4 {
        mut j = 0
        while j < 10 {
            mut j = j + 1
            if j > i { break }
            mut r = r + 1
        }
    }
}
fn outer_continue() (r: i64) {
    let a: i64 = 0
    let b: i64 = 0
    mut r = 0
    while a < 4 {
        mut a = a + 1
        mut b = 0
        while b < 3 {
            mut b = b + 1
            if b == 2 { continue }
            mut r = r + 10
        }
        if a == 2 { continue }
        mut r = r + 1
    }
}
fn main() { println(grid()); println(outer_continue()) }' \
    "683"

dfvm_test "dfvm_logical_and_or_in_conditions" \
    'fn main() {
    if (1 < 2) && (2 < 3) { println(1) } else { println(0) }
    if (1 < 2) && (3 < 2) { println(1) } else { println(0) }
    if (1 > 2) || (2 > 3) { println(1) } else { println(0) }
    println((5 > 2) || (1 > 2))
}' \
    "100true"

# The value of a call or an expression that ends a function with a result
# is that result when the function never sets its result variable; one
# that sets it returns what it set.
dfvm_test "dfvm_result_of_last_call" \
    'fn seven() (r: i64) { mut r = 7 }
fn f() (r: i64) { seven() }
fn g() (r: i64) { mut r = 1; seven() }
fn main() { println(f()); println(g()) }' \
    "71"

dfvm_test "dfvm_result_of_last_expression" \
    'fn add(a: i64, b: i64) (r: i64) { a + b }
fn main() { println(add(10, 20)) }' \
    "30"

# A block of 3000 statements (the emitter used to recurse once per
# statement).
dfvm_long_block() {
    echo 'fn main() {'
    echo '    let s: i64 = 0'
    for i in $(seq 1 3000); do echo "    mut s = s + $i"; done
    echo '    println(s)'
    echo '}'
}
dfvm_test "dfvm_long_block" "$(dfvm_long_block)" "4501500"

# __print_str and __print_str_ln are the print builtins for strings.
dfvm_test "dfvm_print_str_builtins" \
    'fn main() (r: i64) {
    let s: string = 0
    mut s = "abc"
    __print_str(s)
    __print_str_ln("def")
    __print_str_ln(s)
    mut r = 0
}' \
    "abcdef abc"

echo "--- Structs and arrays ---"

# A local of a struct type has one slot for every field, so the local
# declared after it keeps its own value.
dfvm_test "dfvm_struct_fields" \
    'struct Point {
    x: i64,
    y: i64
}
fn main() (r: i64) {
    let p: Point
    let q: i64 = 5
    mut p.x = 10
    mut p.y = 32
    println(p.x + p.y)
    println(q)
    mut p.x = p.y + q
    println(p.x)
    mut r = 0
}' \
    "42 5 37"

dfvm_test "dfvm_struct_nested" \
    'struct Point {
    x: i64,
    y: i64
}
struct Rect {
    tl: Point,
    br: Point
}
fn area(w: i64, h: i64) (r: i64) {
    mut r = w * h
}
fn main() (r: i64) {
    let a: Rect
    let b: Rect
    mut a.tl.x = 1
    mut a.tl.y = 2
    mut a.br.x = 11
    mut a.br.y = 22
    mut b.br.y = 7
    println(area(a.br.x - a.tl.x, a.br.y - a.tl.y))
    println(a.tl.x + a.tl.y + a.br.x + a.br.y)
    println(b.tl.x + b.tl.y + b.br.x + b.br.y)
    mut r = 0
}' \
    "200 36 7"

dfvm_test "dfvm_struct_literal" \
    'struct Point {
    x: i64,
    y: i64
}
fn main() (r: i64) {
    let k: i64 = 3
    let p: Point = Point { x: 10, y: 32 * k }
    let q: Point = Point { y: 4 }
    println(p.x + p.y)
    println(q.x)
    println(q.y)
    mut r = 0
}' \
    "106 0 4"

# e? returns from the function when e is Err, with values of the caller
# still on the operand stack (the arguments before it), and gives what Ok
# holds otherwise, also the fields of a struct.
dfvm_test "dfvm_try_operator" \
    'struct Pair {
    a: i64,
    b: i64
}
fn pair(n: i64) (r: Result<Pair, i64>) {
    if n < 0 { return Err(n) }
    Ok(Pair { a: n, b: n * 2 })
}
fn sum3(x: i64, y: i64, z: i64) (r: i64) { x * 100 + y * 10 + z }
fn combine(n: i64, m: i64) (r: Result<Pair, i64>) {
    let p = pair(n)?
    let s = sum3(p.a, pair(m)?.b, pair(n + m)?.a)
    Ok(Pair { a: s, b: 0 })
}
fn show(r: Result<Pair, i64>) {
    match r {
        Ok(p) => println(p.a),
        Err(e) => println(e)
    }
}
fn main() (r: i64) {
    show(combine(1, 2))
    show(combine(-1, 2))
    show(combine(1, -3))
    show(combine(3, -1))
    mut r = 0
}' \
    "143 -1 -3 -1"

# A local without a struct type that starts with a struct literal takes
# the slots up to the last field the literal sets, so the local declared
# next does not share them.
dfvm_test "dfvm_struct_literal_without_type" \
    'struct Triple {
    a: i64,
    b: i64,
    c: i64
}
fn main() (r: i64) {
    let before: i64 = 11
    let t = Triple { a: 5, b: 6 }
    let after: i64 = 22
    mut t.b = t.b + 100
    println(t.a)
    println(t.b)
    println(before)
    println(after)
    mut r = 0
}' \
    "5 106 11 22"

# Only a variable of a struct type has fields.
dfvm_compile_error_test "dfvm_err_field_of_a_number" \
    'struct Point {
    x: i64,
    y: i64
}
fn main() (r: i64) {
    let p: i64 = 0
    mut p.y = 1
    mut r = 0
}' \
    "error: line 7: a value of type i64 has no fields (the address of a struct NAME has the type *NAME): y"

if [ "${DFVM_NATIVE:-1}" = "0" ]; then
    echo "(left out: DFVM_NATIVE=0)"
else

# An enum value is the address of 16 bytes: the number of the variant and
# its argument.  match compares the number and binds the argument.
dfvm_native_test "dfvm_enum_match" \
    'enum Shape {
    Circle(i64),
    Square(i64),
    Empty
}
enum Color {
    Red,
    Green,
    Blue
}
fn area(s: Shape) (r: i64) {
    mut r = 0 - 1
    match s {
        Circle(rad) => mut r = 3 * rad * rad,
        Square(side) => mut r = side * side,
        Empty => mut r = 0
    }
}
fn pick(n: i64) (r: Shape) {
    mut r = Empty
    if n == 1 { mut r = Circle(n + 1) }
    if n == 2 { mut r = Square(n * 5) }
}
fn main() (r: i64) {
    let i: i64 = 0
    let c: Color = Red
    let hits: i64 = 0
    println(area(Circle(2)))
    println(area(Square(7)))
    println(area(Empty))
    while i < 3 {
        println(area(pick(i)))
        mut i = i + 1
    }
    mut c = Green
    match c {
        Red => println(1),
        Green => match pick(2) {
            Circle(x) => println(x),
            Square(y) => println(y + 1000),
            Empty => {}
        },
        Blue => println(3)
    }
    mut c = Blue
    match c {
        Red => mut hits = hits + 1,
        Green => mut hits = hits + 10,
        _ => {}
    }
    println(hits)
    mut i = 0
    while i < 4 {
        match c {
            Blue => mut hits = hits + 100,
            _ => {}
        }
        mut i = i + 1
    }
    println(hits)
    mut r = 0
}' \
    "12 49 0 0 12 100 1010 0 400"

# a[i] is the 8 bytes at a + i * 8.
dfvm_native_test "dfvm_array_index" \
    'fn fill(a: i64, n: i64) (r: i64) {
    let i: i64 = 0
    while i < n {
        mut a[i] = i * i
        mut i = i + 1
    }
    mut r = 0
}
fn main() (r: i64) {
    let n: i64 = 10
    let a: i64 = 0
    let idx: i64 = 0
    let i: i64 = 0
    let sum: i64 = 0
    mut a = __malloc(n * 8)
    mut idx = __malloc(n * 8)
    mut r = fill(a, n)
    while i < n {
        mut idx[i] = n - 1 - i
        mut sum = sum + a[i]
        mut i = i + 1
    }
    println(sum)
    println(a[idx[2]])
    println(a[1 + 2] + a[n - 1])
    mut a[idx[9]] = 1000
    println(a[0])
    println(__mem_load(a + 16))
    mut r = 0
}' \
    "285 49 90 1000 4"

fi

echo "--- Slices in the interpreter ---"

# The interpreter runs slices: make gives memory of its own block (alloc),
# loads and stores work in that memory, ret2 and push_ret2 carry the
# length of a slice result, f32_round and bounds_fail work as in machine
# code.  Each program also runs as machine code (native_check).
dfvm_test "dfvm_slices_whole_numbers" \
    'struct Buf {
    id: i64,
    data: [i32],
}
fn sum(xs: [i32]) (r: i64) {
    for x in xs {
        mut r = r + x
    }
}
fn tail(xs: [i32], k: i64) (o: [i32]) {
    mut o = xs[k..]
}
fn main() (r: i64) {
    let xs: [i32] = make([i32], 6)
    let i: i64 = 0
    while i < 6 {
        mut xs[i] = i * 3 - 4
        mut i = i + 1
    }
    println(sum(xs))
    let t = tail(xs, 2)
    println(t.len)
    println(t[0])
    let bs: [u8] = make([u8], 2)
    mut bs[0] = 300
    println(bs[0])
    let ws: [i16] = make([i16], 2)
    mut ws[0] = 0 - 30000
    mut ws[1] = 70000
    println(ws[0] + ws[1])
    let us: [u16] = make([u16], 1)
    mut us[0] = 0 - 1
    println(us[0])
    let ls: [i64] = make([i64], 2)
    mut ls[1] = 1 << 40
    println(ls[1] + ls[0])
    let b: Buf = Buf { id: 9, data: xs[1..4] }
    mut b.data[0] = 100
    println(xs[1] + b.data.len)
    let total = |s: [i32]| (o: i64) {
        for v in s {
            mut o = o + v
        }
    }
    println(total(b.data))
    let pick = |s: [i32], k: i64| s[k..k + 1]
    let q: [i32] = pick(b.data, 2)
    println(q.len * 10 + q[0])
    println(0 - (1 << 63))
    mut r = 0
}' \
    "21 4 2 44 -25536 65535 1099511627776 103 107 15 -9223372036854775808"

# Floats move through memory with the bits of machine code: f32.load and
# bf16.load widen exactly, f32.store, bf16.store and f32_round round to
# nearest even (also below the smallest normal float, at infinity and for
# a NaN).  The bits are printed, no float arithmetic.
dfvm_test "dfvm_slices_float_bits" \
    'fn main() (r: i64) {
    let ys: [f64] = make([f64], 1)
    let fs: [f32] = make([f32], 2)
    let hs: [bf16] = make([bf16], 4)
    let d: f64 = 0.1
    mut fs[0] = d
    println(__mem_load(fs.ptr) & 4294967295)
    mut hs[0] = d
    println(__mem_load(hs.ptr) & 65535)
    mut d = fs[0]
    mut ys[0] = d
    println(__mem_load(ys.ptr))
    __mem_store(ys.ptr, 4607182418800017408 + 268435456)
    mut fs[1] = ys[0]
    println(__mem_load(fs.ptr + 4) & 4294967295)
    __mem_store(ys.ptr, 4607182418800017408 + 805306368)
    mut fs[1] = ys[0]
    println(__mem_load(fs.ptr + 4) & 4294967295)
    __mem_store(ys.ptr, 3936146074321813504)
    mut fs[0] = ys[0]
    println(__mem_load(fs.ptr) & 4294967295)
    __mem_store(ys.ptr, 5183643171103440896)
    mut fs[0] = ys[0]
    println(__mem_load(fs.ptr) & 4294967295)
    __mem_store(ys.ptr, 9221120237041090561)
    mut hs[1] = ys[0]
    println((__mem_load(hs.ptr) >> 16) & 65535)
    __mem_store(fs.ptr, 1)
    mut d = fs[0]
    mut ys[0] = d
    println(__mem_load(ys.ptr))
    __mem_store(hs.ptr, 49024)
    mut d = hs[0]
    mut ys[0] = d
    println(__mem_load(ys.ptr))
    let g: f32 = ys[0]
    mut fs[0] = g
    println(__mem_load(fs.ptr) & 4294967295)
    mut r = 0
}' \
    "1036831949 15821 4591870180174331904 1065353216 1065353218 1 2139095040 32704 3936146074321813504 -4616189618054758400 3212836864"

# A failed check of an index stops the interpreter as it stops machine
# code: one line on the standard error and status 101.
TOTAL=$((TOTAL + 1))
printf '%s\n' 'fn main() (r: i64) {' '    let xs: [i32] = make([i32], 3)' \
    '    println(xs.len)' '    println(xs[1..5].len)' '    mut r = 0' '}' > "$TMPDIR/interp_bounds.al"
if ! $COMPILER "$TMPDIR/interp_bounds.al" "$TMPDIR/interp_bounds.dfvm" --dfvm > "$TMPDIR/interp_bounds.log" 2>&1; then
    echo "FAIL: interpreter_bounds_fail - DFVM compilation failed"
    cat "$TMPDIR/interp_bounds.log"
    FAIL=$((FAIL + 1))
else
    $COMPILER "$TMPDIR/interp_bounds.dfvm" /dev/null --run-dfvm > "$TMPDIR/interp_bounds.out" 2> "$TMPDIR/interp_bounds.err"
    ib_rc=$?
    ib_err=$(cat "$TMPDIR/interp_bounds.err")
    ib_out=$(tr -d ' \n' < "$TMPDIR/interp_bounds.out")
    if [ $ib_rc -eq 101 ] && [ "$ib_out" = "3" ] \
        && [ "$ib_err" = "$TMPDIR/interp_bounds.al:4: range end 5 out of range for length 3" ]; then
        echo "PASS: interpreter_bounds_fail"
        PASS=$((PASS + 1))
    else
        echo "FAIL: interpreter_bounds_fail - status $ib_rc, printed '$ib_out', error '$ib_err'"
        FAIL=$((FAIL + 1))
    fi
fi

echo "--- Routes ---"

# A route is a function: it calls the handler of the first arm whose
# condition holds and returns its result.
dfvm_test "dfvm_route" \
    'fn low(x: i64) (r: i64) { mut r = x + 1 }
fn mid(x: i64) (r: i64) { mut r = x * 2 }
fn high(x: i64) (r: i64) { mut r = 0 - x }
fn other(x: i64) (r: i64) { mut r = 7 }
route Classify {
    p if p < 10 => low,
    p if p <= 100000 => mid,
    q if q == 123456789 => high,
    _ => other
}
route Always { _ => mid }
route Never { p if p == 1 => low }
fn main() (r: i64) {
    println(Classify(3))
    println(Classify(10))
    println(Classify(70000))
    println(Classify(123456789))
    println(Classify(200000))
    println(Always(21))
    println(Never(1) + Never(5))
    mut r = 0
}' \
    "4 20 140000 -123456789 7 42 2"

echo "--- Compiler errors for DFVM output ---"

dfvm_compile_error_test "dfvm_err_break_outside_loop" \
    'fn main() (r: i64) {
    break
    mut r = 0
}' \
    "error: line 2: break outside of a loop"

dfvm_compile_error_test "dfvm_err_continue_outside_loop" \
    'fn main() (r: i64) {
    continue
    mut r = 0
}' \
    "error: line 2: continue outside of a loop"

dfvm_compile_error_test "dfvm_err_route_handler" \
    'route R { p if p == 1 => missing }
fn main() (r: i64) {
    println(R(1))
    mut r = 0
}' \
    "error: line 4: the handler of a route is not a function of the program: missing"

dfvm_compile_error_test "dfvm_err_graph_stage" \
    'import "lib/graph.al"
graph main { source("file:x") |> missing |> sink("stdout") }' \
    "error: line 2: there is no edge, coroutine, function, route, graph or part of the library with this name: missing"

dfvm_compile_error_test "dfvm_err_graph_and_main" \
    'import "lib/graph.al"
fn inc(x: i64) (r: i64) { mut r = x + 1 }
graph g { source("file:x") |> inc |> sink("stdout") }
fn main() (r: i64) { mut r = 0 }' \
    "error: line 3: a program with a graph that runs (one without parameters) cannot have a function main: g"

# A loop over a channel waits, so only a coroutine can have one.
dfvm_compile_error_test "dfvm_err_for_chan_in_fn" \
    'fn f(c: chan<i64>) (r: i64) {
    mut r = 0
    for v in c { mut r = r + v }
}
fn main() (r: i64) { mut r = f(__chan_create(1)) }' \
    "error: line 3: a for over a channel waits for its values"

# Graphs of coroutines: what the compiler says about nodes and edges that
# do not fit.  A program with a graph has lib/graph.al without importing
# it, from the folder the compiler runs in; in a folder without it the
# compiler says so.
TOTAL=$((TOTAL + 1))
mkdir -p "$TMPDIR/nolib"
printf '%s\n' 'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    from(3) |> print
}' > "$TMPDIR/nolib/g.al"
cp "$TMPDIR/nolib/g.al" "$TMPDIR/graph_no_import.al"
case "$COMPILER" in
    /*) compiler_abs="$COMPILER" ;;
    *) compiler_abs="$ROOT/$COMPILER" ;;
esac
(cd "$TMPDIR/nolib" && unset ALANG_HOME && within 10 "$compiler_abs" g.al g.dfasm) > "$TMPDIR/graph_no_library.log" 2>&1
rc=$?
if [ $rc -eq 1 ] && [ ! -e "$TMPDIR/nolib/g.dfasm" ] \
    && grep -qF "error: line 3: a graph needs lib/graph.al, which the compiler takes from the folder it runs in or from \$ALANG_HOME, and it is in neither" "$TMPDIR/graph_no_library.log" \
    && within 10 $COMPILER "$TMPDIR/graph_no_import.al" "$TMPDIR/graph_no_import.dfasm" > /dev/null 2>&1 \
    && within 30 "$DFVM_AS" "$TMPDIR/graph_no_import.dfasm" "$TMPDIR/graph_no_import" --exec > /dev/null 2>&1 \
    && [ "$(within 10 "$TMPDIR/graph_no_import" | tr '\n' ' ')" = "0 1 2 " ]; then
    echo "PASS: dfvm_err_graph_no_library"
    PASS=$((PASS + 1))
else
    echo "FAIL: dfvm_err_graph_no_library - exit status $rc:"
    cat "$TMPDIR/graph_no_library.log"
    FAIL=$((FAIL + 1))
fi

dfvm_compile_error_test "dfvm_err_graph_unknown_node" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    from(3) |> printt
}' \
    "error: line 5: there is no edge, coroutine, function, route, graph or part of the library with this name: printt"

dfvm_compile_error_test "dfvm_err_graph_unknown_edge" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    from(3) |> (a, b)
}' \
    "error: line 5: there is no edge with this name (NAME = chan<TYPE>(SIZE) declares one): a"

dfvm_compile_error_test "dfvm_err_graph_edge_twice" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    a = chan<i64>(1)
    a = chan<i64>(1)
    from(3) |> a |> print
}' \
    "error: line 6: this edge is declared twice: a"

dfvm_compile_error_test "dfvm_err_graph_edge_form" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    a = 5
    from(3) |> a |> print
}' \
    "error: line 5: an edge is declared as NAME = chan<TYPE>(SIZE): a"

dfvm_compile_error_test "dfvm_err_graph_edge_type" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    a = chan<f32x8>(1)
    from(3) |> a |> print
}' \
    "error: line 5: a vector cannot go through an edge: it is a local of a kernel fn: f32x8"

dfvm_compile_error_test "dfvm_err_graph_edge_alone" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    a = chan<i64>(1)
    from(3) |> a
    a
}' \
    "error: line 7: an edge alone does nothing: connect it to a node with |>"

dfvm_compile_error_test "dfvm_err_graph_two_edges" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    a = chan<i64>(1)
    b = chan<i64>(1)
    from(3) |> a |> b |> print
}' \
    "error: line 7: two edges follow each other: a node must stand between them"

dfvm_compile_error_test "dfvm_err_graph_no_writer" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    a = chan<i64>(1)
    a |> print
}' \
    "error: line 6: no node writes this edge: a"

dfvm_compile_error_test "dfvm_err_graph_no_reader" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    a = chan<i64>(1)
    from(3) |> a
}' \
    "error: line 6: no node reads this edge: a"

dfvm_compile_error_test "dfvm_err_graph_host_of_edge" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    a = chan<i64>(1)
    from(3) |> @left/a |> print
}' \
    "error: line 6: an edge belongs to no host, only a node does: a"

dfvm_compile_error_test "dfvm_err_graph_host_form" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    from(3) |> @left print
}' \
    "error: line 5: a node on a host is written @HOST/NODE, on a group of hosts @HOST[]/NODE: left"

dfvm_compile_error_test "dfvm_err_graph_group_form" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    from(3) |> @left[2]/print
}' \
    "error: line 5: a node on a host is written @HOST/NODE, on a group of hosts @HOST[]/NODE: left"

dfvm_compile_error_test "dfvm_err_graph_group_mixed" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    from(3) |> @left[]/over |> @left/print
}' \
    "error: line 5: a host is a group (@HOST[]/) in all nodes or in none: left"

dfvm_compile_error_test "dfvm_err_graph_group_here" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    from(3) |> @here[]/print
}' \
    "error: line 5: here is one host, not a group"

dfvm_compile_error_test "dfvm_err_graph_group_source" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    @left[]/from(3) |> print
}' \
    "error: line 6: a node on a group of hosts reads one edge, whose values are the work that the hosts share: from"

dfvm_compile_error_test "dfvm_err_graph_copies" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    from(3) |> print[2
}' \
    "error: line 5: expected ] after the number of copies and the options of the node: print"

dfvm_compile_error_test "dfvm_err_graph_parameters" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    from |> print
}' \
    "error: line 5: the parameters of this node do not fit: first the channels it reads, then those it writes, then its arguments: from"

dfvm_compile_error_test "dfvm_err_graph_types" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<f64>) { for v in a { println(v) } }
graph main {
    from(3) |> print
}' \
    "error: line 5: this node has another type for the values of an edge than the edge or its other end: print"

dfvm_compile_error_test "dfvm_err_graph_no_chan" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: f64) { println(__f2i(a)) }
graph main {
    from(3) |> print
}' \
    "error: line 6: this parameter gets a channel of the graph, so its type is chan<TYPE>: a"

dfvm_compile_error_test "dfvm_err_graph_order" \
    'import "lib/graph.al"
coro from(n: i64, to: chan<i64>) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    from(3) |> print
}' \
    "error: line 5: this parameter gets an argument of the node, not an edge: the edges come first: to"

dfvm_compile_error_test "dfvm_err_graph_function" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
fn two(a: i64, b: i64) (r: i64) { mut r = a + b }
graph main {
    from(3) |> two |> print
}' \
    "error: line 6: a node is a coroutine (coro), or a function that takes one value from an edge and gives one: two"

dfvm_compile_error_test "dfvm_err_graph_no_nodes" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph main {
    let n: i64 = 3
}' \
    "error: line 4: this graph has no nodes: main"

dfvm_compile_error_test "dfvm_err_graph_twice" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a { from(3) |> print }
graph b { from(3) |> print }' \
    "error: line 5: a program has one graph that runs: the one without parameters that no graph uses as a node: b"

dfvm_compile_error_test "dfvm_err_graph_coroutines_and_main" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a { from(3) |> print }
fn main() (r: i64) { mut r = 0 }' \
    "error: line 4: a program with a graph that runs (one without parameters) cannot have a function main: a"

dfvm_compile_error_test "dfvm_err_graph_open" \
    'coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a { from(3) |> print' \
    "error: line 4: the graph has no closing brace: a"

# Graphs with parameters, which stand in other graphs as nodes.
dfvm_compile_error_test "dfvm_err_graph_in_itself" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, y: chan<i64>) { x |> b |> y }
graph b(x: chan<i64>, y: chan<i64>) { x |> over |> a |> y }
graph main { from(3) |> a |> print }' \
    "error: line 6: a graph cannot stand in itself, directly or through other graphs: a"

dfvm_compile_error_test "dfvm_err_graph_use_count" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, y: chan<i64>, k: i64) { x |> over |> y }
graph main { from(3) |> a |> print }' \
    "error: line 6: the parameters of this node do not fit: first the channels it reads, then those it writes, then its arguments: a"

dfvm_compile_error_test "dfvm_err_graph_use_way" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, y: chan<i64>) { x |> over |> y }
graph main {
    e = chan<i64>(4)
    f = chan<i64>(4)
    (e, f) |> print
    a |> (e, f)
}' \
    "error: line 10: the node writes an edge where the graph reads its parameter: x"

dfvm_compile_error_test "dfvm_err_graph_use_type" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<f64>, y: chan<i64>) { x |> half |> y }
fn half(x: f64) (r: i64) { mut r = __f2i(x * 0.5) }
graph main { from(3) |> a |> print }' \
    "error: line 7: this node has another type for the values of an edge than the edge or its other end: a"

dfvm_compile_error_test "dfvm_err_graph_use_argument" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, y: chan<i64>, k: i64) { x |> over |> y }
graph main { from(3) |> a("k") |> print }' \
    "error: line 6: expected i64, and this is string"

dfvm_compile_error_test "dfvm_err_graph_use_group" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, y: chan<i64>) { x |> over |> y }
graph main { from(3) |> @left[]/a |> print }' \
    "error: line 6: a graph does not run on a group of hosts as a whole (@HOST[]/); its nodes can: a"

dfvm_compile_error_test "dfvm_err_graph_group_in_two" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, y: chan<i64>) { x |> @left[]/over |> y }
graph main { from(3) |> a |> @left/over |> print }' \
    "error: line 6: a host is a group (@HOST[]/) in all nodes or in none: left"

dfvm_compile_error_test "dfvm_err_graph_param_both" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, y: chan<i64>) {
    x |> over |> x
    from(1) |> y
}
graph main { from(3) |> a |> print }' \
    "error: line 5: a graph reads an edge that is its parameter, or writes it, not both: x"

dfvm_compile_error_test "dfvm_err_graph_param_unused" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, y: chan<i64>, z: chan<i64>) { x |> over |> y }
graph main { from(3) |> print }' \
    "error: line 5: no node of the graph uses this parameter: z"

dfvm_compile_error_test "dfvm_err_graph_param_order" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(y: chan<i64>, x: chan<i64>) { x |> over |> y }
graph main { from(3) |> print }' \
    "error: line 5: the edges that a graph reads come first among its parameters, then those it writes: x"

dfvm_compile_error_test "dfvm_err_graph_param_edges_first" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, k: i64, y: chan<i64>) { x |> over |> y }
graph main { from(3) |> print }' \
    "error: line 5: the edges come first among the parameters of a graph: those it reads, those it writes, then its arguments: y"

dfvm_compile_error_test "dfvm_err_graph_param_type" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, y: chan<i64>, k) { x |> over |> y }
graph main { from(3) |> print }' \
    "error: line 5: a parameter of a graph needs a type: stream<TYPE> or chan<TYPE> for an edge: k"

dfvm_compile_error_test "dfvm_err_graph_param_edge_type" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<f32x8>, y: chan<i64>) { from(1) |> y }
graph main { from(3) |> print }' \
    "error: line 5: a vector cannot go through an edge: it is a local of a kernel fn: f32x8"

dfvm_compile_error_test "dfvm_err_graph_name_twice" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, y: chan<i64>) { x |> over |> y }
graph a(x: chan<i64>, y: chan<i64>) { x |> over |> y }
graph main { from(3) |> a |> print }' \
    "error: line 6: there is a graph of this name already: a"

dfvm_compile_error_test "dfvm_err_graph_name_of_function" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph over(x: chan<i64>, y: chan<i64>) { x |> print }
graph main { from(3) |> print }' \
    "error: line 5: a graph and a function or coroutine of the program have the same name: over"

# spawn NAME: a new coroutine or graph for every value of the edge it reads.
SPAWN_TOP='coro numbers(out: chan<i64>, n: i64) { for i in 0..n { if __chan_send_b(out, i) != 1 { break } } }
coro tell(out: chan<i64>, v: i64) { let e: i64 = __chan_send_b(out, v) }'
dfvm_compile_error_test "dfvm_err_graph_spawn_reads" \
    "$SPAWN_TOP"'
graph main { spawn tell |> sink("stdout") }' \
    "error: line 3: spawn reads one edge, and starts a new NAME for each of its values: tell"

dfvm_compile_error_test "dfvm_err_graph_spawn_kind" \
    "$SPAWN_TOP"'
fn twice(x: i64) (r: i64) { mut r = x * 2 }
graph main { numbers(3) |> spawn twice |> sink("stdout") }' \
    "error: line 4: spawn starts a coroutine of channels or a graph with parameters for every value (a coroutine that yields can be a node of such a graph): twice"

dfvm_compile_error_test "dfvm_err_graph_spawn_params" \
    "$SPAWN_TOP"'
coro late(out: chan<i64>) { let e: i64 = __chan_send_b(out, 1) }
graph main { numbers(3) |> spawn late |> sink("stdout") }' \
    "error: line 4: the parameters of what spawn starts do not fit: first the channels it writes, then its arguments, then the value: late"

dfvm_compile_error_test "dfvm_err_graph_spawn_params_why" \
    "$SPAWN_TOP"'
coro late(out: chan<i64>) { let e: i64 = __chan_send_b(out, 1) }
graph main { numbers(3) |> spawn late |> sink("stdout") }' \
    "  the node writes 1 edges and has 0 arguments, with the value 2, and the parameters are 1"

dfvm_compile_error_test "dfvm_err_graph_spawn_value_type" \
    "$SPAWN_TOP"'
coro say(out: chan<i64>, s: string) { let e: i64 = __chan_send_b(out, __str_len(s)) }
graph main { numbers(3) |> spawn say |> sink("stdout") }' \
    "error: line 4: this node has another type for the values of an edge than the edge or its other end: say"

dfvm_compile_error_test "dfvm_err_graph_spawn_group" \
    "$SPAWN_TOP"'
graph main { numbers(3) |> @farm[]/spawn tell |> @farm/sink("stdout") }' \
    "error: line 3: a host is a group (@HOST[]/) in all nodes or in none: farm"

dfvm_compile_error_test "dfvm_err_graph_spawn_host_inside" \
    "$SPAWN_TOP"'
graph each(out: chan<i64>, v: i64) {
    @left/numbers(v) |> out
}
graph main { numbers(3) |> spawn each |> sink("stdout") }' \
    "error: line 4: a graph that spawn starts runs on the host of spawn, so its nodes name no host: numbers"

dfvm_compile_error_test "dfvm_err_graph_spawn_graph_reads" \
    "$SPAWN_TOP"'
graph each(from: chan<i64>, v: i64) {
    from |> sink("stdout")
}
graph main {
    out = chan<i64>(8)
    numbers(3) |> spawn each |> out
    out |> sink("stdout")
}' \
    "error: line 8: the node writes an edge where the graph reads its parameter: from"

# Coroutines that yield as nodes: their results are the edges they write.
dfvm_compile_error_test "dfvm_err_graph_yield_results" \
    'coro two(n: i64) (a: stream<i64>, b: stream<i64>) { for i in 0..n { yield a <- i } }
graph main { two(3) |> sink("stdout") }' \
    "this one has 2 results"

dfvm_compile_error_test "dfvm_err_graph_yield_edges_first" \
    'coro f(from: chan<i64>, n: i64, c: chan<i64>) (r: stream<i64>) { for v in from { yield v + n } }
coro src(n: i64) (r: stream<i64>) { for i in 0..n { yield i } }
graph main { src(3) |> f(2, __chan_create(1)) |> sink("stdout") }' \
    "error: line 3: this parameter gets an argument of the node, not an edge: the edges come first: c"

dfvm_compile_error_test "dfvm_err_graph_yield_type" \
    'struct Pt { x: i64, y: i64 }
coro gen(n: i64) (r: stream<i64>) { for i in 0..n { yield i } }
fn show(p: Pt) (s: string) { mut s = __str_fmt_int(p.x) }
graph main { gen(3) |> show |> sink("stdout") }' \
    "error: line 4: this node has another type for the values of an edge than the edge or its other end: show"

# Ports: a coroutine or a graph reads its parameters stream<T> and writes
# its results stream<T>.
PORT_SRC='coro count(n: i64) (r: stream<i64>) { for i in 0..n { yield i } }
coro sq(from: stream<i64>) (to: stream<i64>) { for v in from { yield v * v } }'
dfvm_compile_error_test "dfvm_err_graph_port_send" \
    'coro f(from: stream<i64>) { let e: i64 = chan_send(from, 1) }
fn main() { }' \
    "error: line 1: a stream<T> parameter is an edge that the coroutine reads: it does not send to it or close it (a chan<T> parameter may)"
dfvm_compile_error_test "dfvm_err_graph_port_fn" \
    'fn f(from: stream<i64>) (r: i64) { mut r = 0 }
fn main() { }' \
    "error: line 1: a parameter stream<T> is an edge that a coroutine reads, so it stands in a coroutine (coro) or a graph; a function takes chan<T>: from"
dfvm_compile_error_test "dfvm_err_graph_port_chan" \
    "$PORT_SRC
coro both(from: stream<i64>, out: chan<i64>) { for v in from { let e: i64 = chan_send(out, v) } }
graph main { count(3) |> both |> sink(\"stdout\") }" \
    "error: line 4: a coroutine with ports gets the edges it reads as parameters stream<T> and writes its results stream<T>, so no parameter of it is a chan<T>: both"
dfvm_compile_error_test "dfvm_err_graph_port_fit" \
    "$PORT_SRC
graph main { count(3) |> sq(2) |> sink(\"stdout\") }" \
    "  the node reads 1, writes 1 and has 1 arguments; the coroutine reads 1, writes 1 and has 0 other parameters"
dfvm_compile_error_test "dfvm_err_graph_port_result" \
    "$PORT_SRC
graph g(from: stream<i64>) (to: i64) { from |> sq |> sink(\"stdout\") }
graph main { count(3) |> g }" \
    "error: line 3: a result of a graph is an edge that it writes: NAME: stream<TYPE>: to"
dfvm_compile_error_test "dfvm_err_graph_port_both" \
    "$PORT_SRC
graph g(from: stream<i64>, to: chan<i64>) { from |> sq |> to }
graph main { count(3) |> g |> sink(\"stdout\") }" \
    "error: line 3: a graph gets its edges as parameters stream<T> and results stream<T>, or all as parameters chan<T>, not both: g"
dfvm_compile_error_test "dfvm_err_graph_port_writes_param" \
    "$PORT_SRC
graph g(from: stream<i64>) (to: stream<i64>) {
    count(3) |> from
    count(3) |> sq |> to
}
graph main { count(3) |> g |> sink(\"stdout\") }" \
    "error: line 3: a graph reads the edges that are its parameters stream<T>, and this one is written in it (the edges it writes are its results): from"
dfvm_compile_error_test "dfvm_err_graph_port_reads_result" \
    "$PORT_SRC
graph g(from: stream<i64>) (to: stream<i64>) {
    from |> sq |> to
    to |> sink(\"stdout\")
}
graph main { count(3) |> g |> sink(\"stdout\") }" \
    "error: line 3: a graph writes the edges that are its results, and this one is read in it (the edges it reads are its parameters stream<T>): to"

dfvm_compile_error_test "dfvm_err_graph_port_name" \
    "$PORT_SRC
graph main { a = chan<i64>(4)
count(3) |> sq |> (out: a)
a |> sink(\"stdout\") }" \
    "error: line 4: the node has no port of this name: the edges it reads are its parameters stream<T>, those it writes its results: out"
dfvm_compile_error_test "dfvm_err_graph_port_name_part" \
    "$PORT_SRC
graph main { a = chan<i64>(4)
b = chan<i64>(4)
count(3) |> split(|v| v > 1) |> (yes: a, no: b)
(a, b) |> merge |> sink(\"stdout\") }" \
    "error: line 5: only the edges of a coroutine or a graph have names in a chain (NAME: EDGE): split"

# First values on edges, delay and scan.
dfvm_compile_error_test "dfvm_err_graph_first_size" \
    "$PORT_SRC
graph main { a = chan<i64>(1, first: [1, 2])
count(3) |> a |> sink(\"stdout\") }" \
    "error: line 3: an edge holds as many values as its size says, and this one has more first values: a"
dfvm_compile_error_test "dfvm_err_graph_first_list" \
    "$PORT_SRC
graph main { a = chan<i64>(2, first: 1)
count(3) |> a |> sink(\"stdout\") }" \
    "error: line 3: expected [ after first: the values are written first: [VALUE, ...], not: 1"
dfvm_compile_error_test "dfvm_err_graph_first_type" \
    "$PORT_SRC
graph main { count(3) |> delay(\"x\") |> sink(\"stdout\") }" \
    "error: line 3: expected i64, and this is string: a first value of the edge"
dfvm_compile_error_test "dfvm_err_graph_first_hosts" \
    "$PORT_SRC
graph main { a = chan<i64>(2, first: [1])
count(3) |> @left/sq |> a |> sink(\"stdout\") }" \
    "error: line 3: an edge with first values (first: [...] or delay) has its writers and its readers on one host: a"
dfvm_compile_error_test "dfvm_err_graph_delay_args" \
    "$PORT_SRC
graph main { count(3) |> delay() |> sink(\"stdout\") }" \
    "error: line 3: the arguments of this part do not fit: it is written: delay(VALUE)"
dfvm_compile_error_test "dfvm_err_graph_scan_closure" \
    "$PORT_SRC
graph main { count(3) |> scan(|v| v, 0) |> sink(\"stdout\") }" \
    "error: line 3: the closure of scan takes two parameters, the value and what the calls before gave"

# Joins, windows and time, edges that drop, copies in order and by key,
# failures, functions that give a Result (dataflow wave 2).
dfvm_compile_error_test "dfvm_err_graph_zip_edges" \
    "$PORT_SRC
graph main { count(3) |> zip(|a, b| a + b) |> sink(\"stdout\") }" \
    "error: line 3: zip reads two edges and writes one"
dfvm_compile_error_test "dfvm_err_graph_zip_closure" \
    "$PORT_SRC
graph main { a = chan<i64>(4)
b = chan<i64>(4)
count(3) |> a
count(3) |> b
(a, b) |> zip(|x| x) |> sink(\"stdout\") }" \
    "error: line 7: the closure of zip takes two parameters, a value of each edge"
dfvm_compile_error_test "dfvm_err_graph_join_key" \
    "$PORT_SRC
graph main { a = chan<i64>(4)
b = chan<i64>(4)
count(3) |> a
count(3) |> b
(a, b) |> join(|v| 1.5, |v| v, 2, |x, y| x) |> sink(\"stdout\") }" \
    "error: line 7: the closure of a key gives a whole number, and this one gives: f64"
dfvm_compile_error_test "dfvm_err_graph_window_count" \
    "$PORT_SRC
graph main { count(3) |> window(2.5) |> sink(\"stdout\") }" \
    "error: line 3: N of window(N) is a whole number"
dfvm_compile_error_test "dfvm_err_graph_window_type" \
    "$PORT_SRC
graph main { count(3) |> window(2) |> map(|xs: [f64]| xs.len) |> sink(\"stdout\") }" \
    "error: line 3: window gives a slice of the values it reads, [T] of T"
dfvm_compile_error_test "dfvm_err_graph_timeout_value" \
    "$PORT_SRC
graph main { count(3) |> timeout(10, \"x\") |> sink(\"stdout\") }" \
    "error: line 3: expected i64, and this is string: VALUE of timeout(MS, VALUE)"
dfvm_compile_error_test "dfvm_err_graph_time_group" \
    "$PORT_SRC
graph main { count(3) |> @w[]/debounce(5) |> sink(\"stdout\") }" \
    "error: line 3: debounce keeps what it has from one value to the next, so it does not run on a group of hosts"
dfvm_compile_error_test "dfvm_err_graph_listen_type" \
    "$PORT_SRC
graph main { source(\"listen:8080\") |> map(|v: f64| v) |> sink(\"stdout\") }" \
    "error: line 3: source(\"listen:PORT\") gives the descriptors of the connections, whole numbers, and its edge carries: f64"
dfvm_compile_error_test "dfvm_err_graph_full_word" \
    "$PORT_SRC
graph main { a = chan<i64>(4, full: drop_some)
count(3) |> a |> sink(\"stdout\") }" \
    "error: line 3: a full edge drops the new value (full: drop_new) or the oldest one (full: drop_oldest), or keeps the latest one (full: latest), not: drop_some"
dfvm_compile_error_test "dfvm_err_graph_full_latest" \
    "$PORT_SRC
graph main { a = chan<i64>(4, full: latest)
count(3) |> a |> sink(\"stdout\") }" \
    "error: line 3: full: latest keeps one value, the newest: the size is 1 or left out: a"
dfvm_compile_error_test "dfvm_err_graph_full_msg" \
    "$PORT_SRC
graph main { a = chan<msg>(4, full: drop_new)
count(3) |> map(|v| (m: msg) { mut m = msg_new(8) }) |> a |> sink(\"stdout\") }" \
    "error: line 3: an edge of messages cannot drop them (full: ...): their owner gives them back: a"
dfvm_compile_error_test "dfvm_err_graph_full_hosts" \
    "$PORT_SRC
graph main { a = chan<i64>(4, full: drop_new)
count(3) |> @left/sq |> a |> sink(\"stdout\") }" \
    "error: line 3: an edge that drops values (full: ...) has its writers and its readers on one host: a"
dfvm_compile_error_test "dfvm_err_graph_option" \
    "$PORT_SRC
graph main { count(3) |> sq[4, sorted] |> sink(\"stdout\") }" \
    "error: line 3: an option of a node is ordered, by F, state, memo, needs(...) or fail: stop, skip, restart(K, MS) or an edge, not: sorted"
dfvm_compile_error_test "dfvm_err_graph_order_both" \
    "$PORT_SRC
graph main { count(3) |> sq[4, by sq, ordered] |> sink(\"stdout\") }" \
    "error: line 3: a node takes its values in order or by a key, not both: sq"
dfvm_compile_error_test "dfvm_err_graph_by_key" \
    "$PORT_SRC
graph main { count(3) |> sq[4, by |v| 1.5] |> sink(\"stdout\") }" \
    "error: line 3: the closure of a key gives a whole number, and this one gives: f64"
dfvm_compile_error_test "dfvm_err_graph_order_group" \
    "$PORT_SRC
graph main { count(3) |> @w[]/sq[ordered] |> sink(\"stdout\") }" \
    "error: line 3: a node on a group of hosts takes its values as its hosts come, not in order or by a key: sq"
dfvm_compile_error_test "dfvm_err_graph_fail_word" \
    "$PORT_SRC
graph main { count(3) |> sq[fail: maybe] |> sink(\"stdout\") }" \
    "error: line 3: fail: is stop, skip, restart(K, MS) or the name of an edge of strings, which gets the text of a failure, not: maybe"
dfvm_compile_error_test "dfvm_err_graph_fail_ordered" \
    "$PORT_SRC
graph main { count(3) |> sq[2, ordered, fail: skip] |> sink(\"stdout\") }" \
    "error: line 3: a node whose copies keep the order of the values stops the graph when it fails: fail: and ordered do not go together: sq"
dfvm_compile_error_test "dfvm_err_graph_fail_edge" \
    "$PORT_SRC
graph main { e = chan<i64>(2)
count(3) |> sq[fail: e] |> sink(\"stdout\")
e |> sink(\"stdout\") }" \
    "error: line 4: fail: EDGE sends the text of a failure, so the edge carries strings, and this one carries: i64"
# NAME[N, state]: a coroutine whose last parameter is the address of a
# struct of values, which reads one edge
STATE_SRC="$PORT_SRC
struct T { n: i64 }
struct W { s: string }
coro tally(from: stream<i64>, st: *T) (to: stream<i64>) { for v in from { mut st.n = st.n + v } yield st.n }"
dfvm_compile_error_test "dfvm_err_graph_state_twice" \
    "$STATE_SRC
graph main { count(3) |> tally[state, state] |> sink(\"stdout\") }" \
    "error: line 6: a node says state once: tally"
dfvm_compile_error_test "dfvm_err_graph_state_group" \
    "$STATE_SRC
graph main { count(3) |> @w[]/tally[state] |> sink(\"stdout\") }" \
    "error: line 6: a node on a group of hosts keeps no state: a host that is lost would take it along: tally"
dfvm_compile_error_test "dfvm_err_graph_state_ordered" \
    "$STATE_SRC
graph main { count(3) |> tally[2, ordered, state] |> sink(\"stdout\") }" \
    "error: line 6: a node with state takes its values as they come or by a key: state and ordered do not go together: tally"
dfvm_compile_error_test "dfvm_err_graph_state_part" \
    "$STATE_SRC
graph main { count(3) |> map[state](|v| v) |> sink(\"stdout\") }" \
    "error: line 6: state is for a coroutine of the program, whose last parameter *S is the address of its state: map"
dfvm_compile_error_test "dfvm_err_graph_state_param" \
    "$STATE_SRC
graph main { count(3) |> sq[state] |> sink(\"stdout\") }" \
    "error: line 6: the last parameter of a coroutine with state is *S, the address of its state, a struct, and this one is: from"
dfvm_compile_error_test "dfvm_err_graph_state_flat" \
    "$STATE_SRC
coro words(from: stream<i64>, st: *W) (to: stream<i64>) { for v in from { yield v } }
graph main { count(3) |> words[state] |> sink(\"stdout\") }" \
    "  it carries W, whose field s is of the type string"
dfvm_compile_error_test "dfvm_err_graph_state_reads" \
    "$STATE_SRC
coro two(a: stream<i64>, b: stream<i64>, st: *T) (to: stream<i64>) { for v in a { yield v } }
graph main { x = chan<i64>(2)
y = chan<i64>(2)
count(3) |> x
count(3) |> y
(x, y) |> two[state] |> sink(\"stdout\") }" \
    "error: line 11: a node with state reads one edge: the library hands its copies one value at a time: two"
# a source with state yields the values of one edge
dfvm_compile_error_test "dfvm_err_graph_state_source_chan" \
    "$STATE_SRC
coro from(out: chan<i64>, st: *T) { chan_send(out, st.n) }
graph main { from[state] |> sink(\"stdout\") }" \
    "error: line 7: a source with state yields the values of one edge, and its state says what comes next: from"
dfvm_compile_error_test "dfvm_err_graph_state_source_edges" \
    "$STATE_SRC
coro both(st: *T) (a: stream<i64>, b: stream<i64>) { yield a <- st.n
yield b <- st.n }
graph main { x = chan<i64>(2)
y = chan<i64>(2)
both[state] |> (a: x, b: y)
x |> sink(\"stdout\")
y |> sink(\"stdout\") }" \
    "error: line 10: a source with state yields the values of one edge, and its state says what comes next: both"
dfvm_compile_error_test "dfvm_err_graph_result_edges" \
    "$PORT_SRC
fn twice(v: i64) (r: i64) { mut r = v * 2 }
graph main { a = chan<i64>(2)
b = chan<i64>(2)
count(3) |> twice |> (a, b)
a |> sink(\"stdout\")
b |> sink(\"stdout\") }" \
    "error: line 6: a function writes two edges when it gives a Result<T, E>: Ok to the first, Err to the second; this one gives: i64"

dfvm_compile_error_test "dfvm_err_graph_eval_form" \
    "$PORT_SRC
fn main() { let r: [i64] = graph_eval(1, [1]) }" \
    "error: line 3: graph_eval(NODE(ARGUMENTS), VALUES) runs a graph, a coroutine or a function on the values of a slice"
dfvm_compile_error_test "dfvm_err_graph_eval_node" \
    "$PORT_SRC
fn main() { let r: [i64] = graph_eval(nothing(2), [1]) }" \
    "error: line 3: graph_eval runs a graph, a coroutine or a function that reads one edge and writes one, and this is none: nothing"

# A global that two nodes use and one of them changes, or that the copies
# of a node change: the nodes run on several threads at once.
SHARED='let total: i64 = 0
coro count(n: i64) (r: stream<i64>) { for i in 0..n { yield i } }
fn bump(v: i64) (r: i64) {
    mut total = total + v
    mut r = v
}
fn look(v: i64) (r: i64) { mut r = v + total }
coro note(from: stream<i64>) { for v in from { mut total = total + 1 } }'
dfvm_compile_error_test "dfvm_err_graph_shared_global" \
    "$SHARED
graph main { count(5) |> bump |> look |> sink(\"stdout\") }" \
    "error: line 9: two nodes of the graph main use this global and one of them changes it, or the copies of a node change it, but the nodes run on several threads at once (let w: i64 = graph_threads(1) runs them on one thread): total"
dfvm_compile_error_test "dfvm_err_graph_shared_copies" \
    "$SHARED
graph main { count(5) |> note[2] }" \
    "  note changes it, and its copies run at once"

dfvm_compile_error_test "dfvm_err_graph_no_brace" \
    'import "lib/graph.al"
coro from(to: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(to, i) } }
coro over(a: chan<i64>, b: chan<i64>) { for v in a { let e: i64 = __chan_send_b(b, v) } }
coro print(a: chan<i64>) { for v in a { println(v) } }
graph a(x: chan<i64>, y: chan<i64>) x |> over |> y }
graph main { from(3) |> print }' \
    "error: line 5: expected { after the name of the graph, its parameters or its results: a"

# The parts of lib/graph.al (source, sink, map, filter, reduce, broadcast,
# merge, concat, split, route) and routes of the program as nodes: what
# the compiler says when their edges, arguments and types do not fit.
PARTS_TOP='import "lib/graph.al"
fn inc(x: i64) (r: i64) { mut r = x + 1 }
fn half(x: f64) (r: f64) { mut r = x * 0.5 }
fn add(v: i64, r: i64) (s: i64) { mut s = v + r }
coro gen(out: chan<i64>) { __chan_send_b(out, 1) }
coro genf(out: chan<f64>) { __chan_send_b(out, 1.5) }
coro eat(from: chan<i64>) { for v in from { println(v) } }'

dfvm_compile_error_test "dfvm_err_part_source_reads" \
    "$PARTS_TOP"'
graph main { gen |> source("file:x") |> sink("stdout") }' \
    'error: line 8: a source reads no edge and writes one'

dfvm_compile_error_test "dfvm_err_part_sink_writes" \
    "$PARTS_TOP"'
graph main { gen |> sink("stdout") |> eat }' \
    'error: line 8: a sink reads one edge and writes none'

dfvm_compile_error_test "dfvm_err_part_split_edges" \
    "$PARTS_TOP"'
graph main { a = chan<i64>(1)
 b = chan<i64>(1)
 c = chan<i64>(1)
 gen |> split(inc) |> (a, b, c)
 (a, b, c) |> merge |> eat }' \
    'error: line 11: split reads one edge and writes two: the first for the values that fit'

dfvm_compile_error_test "dfvm_err_part_no_arguments" \
    "$PARTS_TOP"'
graph main { gen |> map |> eat }' \
    'error: line 8: the arguments of this part do not fit: it is written: map(F)'

dfvm_compile_error_test "dfvm_err_part_arguments" \
    "$PARTS_TOP"'
graph main { gen |> merge(inc) |> eat }' \
    'error: line 8: the arguments of this part do not fit: it is written: merge'

dfvm_compile_error_test "dfvm_err_part_reduce_first" \
    "$PARTS_TOP"'
graph main { gen |> reduce(add) |> eat }' \
    'error: line 8: the arguments of this part do not fit: it is written: reduce(F, FIRST)'

dfvm_compile_error_test "dfvm_err_part_route_function" \
    "$PARTS_TOP"'
graph main { gen |> route |> eat }' \
    'error: line 8: the arguments of this part do not fit: it is written: route(F)'

dfvm_compile_error_test "dfvm_err_part_source_place" \
    "$PARTS_TOP"'
graph main { source("x") |> eat }' \
    'error: line 8: a source is file:PATH, tcp-listen:PORT, tcp:PORT, udp:PORT, listen:PORT, store:NAME or stdin: x'

dfvm_compile_error_test "dfvm_err_part_sink_place" \
    "$PARTS_TOP"'
graph main { gen |> sink("stdin") }' \
    'error: line 8: a sink is stdout, file:PATH, tcp:PORT, udp:PORT or store:NAME: stdin'

dfvm_compile_error_test "dfvm_err_part_port" \
    "$PARTS_TOP"'
graph main { gen |> sink("tcp:http") }' \
    'error: line 8: tcp-listen:, tcp:, udp: and listen: need a port (a number up to 65535), file: a path, and store: a name: tcp:http'

dfvm_compile_error_test "dfvm_err_part_port_high" \
    "$PARTS_TOP"'
graph main { source("tcp-listen:65536") |> eat }' \
    'error: line 8: tcp-listen:, tcp:, udp: and listen: need a port (a number up to 65535), file: a path, and store: a name: tcp-listen:65536'

dfvm_compile_error_test "dfvm_err_part_path" \
    "$PARTS_TOP"'
graph main { source("file:") |> eat }' \
    'error: line 8: tcp-listen:, tcp:, udp: and listen: need a port (a number up to 65535), file: a path, and store: a name: file:'

dfvm_compile_error_test "dfvm_err_part_place_number" \
    "$PARTS_TOP"'
graph main { gen |> sink(5) }' \
    'error: line 8: the place of a source or a sink is a string, as in: source("file:PATH")'

dfvm_compile_error_test "dfvm_err_part_coroutine" \
    "$PARTS_TOP"'
graph main { gen |> map(eat) |> eat }' \
    'error: line 8: F is a function or a closure, and this is a coroutine: eat'

dfvm_compile_error_test "dfvm_err_part_function_values" \
    "$PARTS_TOP"'
graph main { gen |> map(add) |> eat }' \
    'error: line 8: the function of a part takes one value and gives one; the part is map(F): add'

dfvm_compile_error_test "dfvm_err_part_reduce_function" \
    "$PARTS_TOP"'
graph main { gen |> reduce(inc, 0) |> eat }' \
    'error: line 8: the function of reduce takes two values, the value and what the calls before gave, and gives one: inc'

dfvm_compile_error_test "dfvm_err_part_filter_function" \
    "$PARTS_TOP"'
graph main { genf |> filter(half) |> sink("stdout") }' \
    'error: line 8: the function of filter(F) says yes or no: it gives a bool or a whole number, and this one gives: f64'

dfvm_compile_error_test "dfvm_err_part_route_number" \
    "$PARTS_TOP"'
fn where(x: i64) (r: bool) { mut r = x > 1 }
graph main { gen |> route(where) |> eat }' \
    'error: line 9: the function of route(F) gives the number of an edge, a whole number, and this one gives: bool'

dfvm_compile_error_test "dfvm_err_part_function_type" \
    "$PARTS_TOP"'
graph main { gen |> map(half) |> sink("stdout") }' \
    'error: line 8: this node has another type for the values of an edge than the edge or its other end: map'

dfvm_compile_error_test "dfvm_err_part_closure_parameters" \
    "$PARTS_TOP"'
graph main { gen |> map(|a, b| a + b) |> eat }' \
    'error: line 8: the closure of a part takes one parameter, the value: map(F)'

dfvm_compile_error_test "dfvm_err_part_reduce_closure" \
    "$PARTS_TOP"'
graph main { gen |> reduce(|a| a, 0) |> eat }' \
    'error: line 8: the closure of reduce takes two parameters, the value and what the calls before gave'

dfvm_compile_error_test "dfvm_err_part_closure_type" \
    "$PARTS_TOP"'
graph main { gen |> map(|x: f64| x * 0.5) |> sink("stdout") }' \
    'error: line 8: this node has another type for the values of an edge than the edge or its other end: map'

dfvm_compile_error_test "dfvm_err_part_closure_gives" \
    "$PARTS_TOP"'
graph main { gen |> map(|x| x > 3) |> eat }' \
    'the closure gives bool, and the edge carries i64'

dfvm_compile_error_test "dfvm_err_part_closure_gives_nothing" \
    "$PARTS_TOP"'
graph main { gen |> map(|x| { println(x) }) |> eat }' \
    'the closure gives nothing, and the edge carries i64'

dfvm_compile_error_test "dfvm_err_part_filter_closure" \
    "$PARTS_TOP"'
graph main { genf |> filter(|x| x * 0.5) |> sink("stdout") }' \
    'error: line 8: the closure of filter(F) says yes or no: it gives a bool or a whole number, and this one gives: f64'

dfvm_compile_error_test "dfvm_err_part_route_closure" \
    "$PARTS_TOP"'
graph main { gen |> route(|x| x > 2) |> eat }' \
    'error: line 8: the closure of route(F) gives the number of an edge, a whole number, and this one gives: bool'

dfvm_compile_error_test "dfvm_err_part_one_type" \
    "$PARTS_TOP"'
graph main { f = chan<f64>(1)
 gen |> filter(|x| x > 2) |> f |> sink("stdout") }' \
    'error: line 9: this part passes values on, so all its edges carry one type: filter'

dfvm_compile_error_test "dfvm_err_part_merge_types" \
    "$PARTS_TOP"'
graph main { a = chan<i64>(1)
 b = chan<f64>(1)
 gen |> a
 genf |> b
 (a, b) |> merge |> sink("stdout") }' \
    'error: line 12: this part passes values on, so all its edges carry one type: merge'

dfvm_compile_error_test "dfvm_err_part_first_type" \
    "$PARTS_TOP"'
graph main { gen |> reduce(|v, r| v + r, 1.5) |> eat }' \
    'error: line 8: expected i64, and this is a float: an argument of a part of a graph'

dfvm_compile_error_test "dfvm_err_part_reduce_on_a_group" \
    "$PARTS_TOP"'
graph main { gen |> @far[]/reduce(add, 0) |> eat }' \
    'error: line 8: reduce keeps what it has from one value to the next, so it does not run on a group of hosts'

dfvm_compile_error_test "dfvm_err_part_source_on_a_group" \
    "$PARTS_TOP"'
graph main { @far[]/source("stdin") |> eat }' \
    'error: line 8: a node on a group of hosts reads one edge, whose values are the work that the hosts share: source'

dfvm_compile_error_test "dfvm_err_route_node_arguments" \
    "$PARTS_TOP"'
route pick { v if v > 1 => inc, _ => inc }
graph main { gen |> pick(3) |> eat }' \
    'error: line 9: a route as a node has no arguments: pick'

dfvm_compile_error_test "dfvm_err_route_node_edges" \
    "$PARTS_TOP"'
route pick { v if v > 1 => inc, _ => inc, v if v > 5 => inc }
graph main { a = chan<i64>(1)
 b = chan<i64>(1)
 gen |> pick |> (a, b)
 (a, b) |> merge |> eat }' \
    'error: line 11: a route as a node reads one edge, and writes one edge or one for each of its arms: pick'

dfvm_compile_error_test "dfvm_err_route_node_type" \
    "$PARTS_TOP"'
route pick { v if v > 1 => inc, _ => inc }
graph main { genf |> pick |> eat }' \
    'error: line 9: this node has another type for the values of an edge than the edge or its other end: pick'

dfvm_compile_error_test "dfvm_err_route_node_handler" \
    "$PARTS_TOP"'
fn say(x: i64) { println(x) }
route pick { v if v > 1 => say, _ => inc }
graph main { gen |> pick |> eat }' \
    'error: line 10: as a node a route sends on what its handlers give, and this handler does not give one value: say'

# structs and other types on edges: what stays on one host, and what a
# file takes
TYPES_TOP='import "lib/graph.al"
struct Point { x: i64, y: i64 }
struct Line { name: string, at: Point }
struct Deep { id: i64, line: Line }
coro points(out: chan<Point>) { __chan_send_b(out, Point { x: 1, y: 2 }) }
coro lines(out: chan<Line>) { __chan_send_b(out, Line { name: "a", at: Point { x: 1, y: 2 } }) }
fn name(p: Point) (r: Line) { mut r = Line { name: "n", at: p } }
fn deep(l: Line) (r: Deep) { mut r = Deep { id: 1, line: l } }
fn show(l: Line) { println(l.name) }
fn showd(d: Deep) { println(d.id) }
fn showp(p: Point) { println(p.x) }
fn tags(p: Point) (r: [i64]) { mut r = make([i64], 2) }
fn pick(k: i64) (r: i64) { mut r = k }'

dfvm_compile_error_test "dfvm_err_edge_types_hosts" \
    "$TYPES_TOP"'
graph main { points |> name |> @right/show }' \
    'error: line 14: this edge goes from one host to another, and what it carries cannot (numbers, bool, msg and structs of numbers can)'

dfvm_compile_error_test "dfvm_err_edge_types_hosts_why" \
    "$TYPES_TOP"'
graph main { points |> name |> @right/show }' \
    '  it carries Line, whose field name is of the type string'

dfvm_compile_error_test "dfvm_err_edge_types_hosts_where" \
    "$TYPES_TOP"'
graph main { points |> name |> @right/show }' \
    '  name is on the host of the program, and show is on the host right'

dfvm_compile_error_test "dfvm_err_edge_types_two_hosts" \
    "$TYPES_TOP"'
graph main { points |> @left/name |> @right/deep |> @right/showd }' \
    '  name is on the host left, and deep is on the host right'

dfvm_compile_error_test "dfvm_err_edge_types_group" \
    "$TYPES_TOP"'
graph main { points |> name |> deep |> @workers[]/showd }' \
    '  showd is on the group of hosts workers'

dfvm_compile_error_test "dfvm_err_edge_types_spawn_group" \
    "$TYPES_TOP"'
coro said(out: chan<i64>, l: Line) { __chan_send_b(out, l.at.x) }
graph main { points |> name |> @workers[]/spawn said |> sink("stdout") }' \
    '  said is on the group of hosts workers'

dfvm_compile_error_test "dfvm_err_edge_types_field_in_field" \
    "$TYPES_TOP"'
graph main { points |> name |> deep |> @workers[]/showd }' \
    '  it carries Deep, whose field line.name is of the type string'

dfvm_compile_error_test "dfvm_err_edge_types_graph_in_graph" \
    "$TYPES_TOP"'
graph inner(from: chan<Line>) { from |> @far/show }
graph main { l = chan<Line>(2)
 lines |> l
 l |> inner }' \
    '  lines is on the host of the program, and show is on the host far'

dfvm_compile_error_test "dfvm_err_edge_types_graph_in_graph_edge" \
    "$TYPES_TOP"'
graph inner(from: chan<Line>) { from |> @far/show }
graph main { l = chan<Line>(2)
 lines |> l
 l |> inner }' \
    'error: line 15: this edge goes from one host to another, and what it carries cannot (numbers, bool, msg and structs of numbers can): l'

dfvm_compile_error_test "dfvm_err_edge_types_slice_hosts" \
    "$TYPES_TOP"'
fn total(t: [i64]) { println(t[0]) }
graph main { points |> tags |> @far/total }' \
    '  it carries [i64]'

dfvm_compile_error_test "dfvm_err_edge_types_sink_stdout" \
    "$TYPES_TOP"'
graph main { points |> sink("stdout") }' \
    'error: line 14: a struct does not print: a function at the end of the chain can print its fields, and a file or a connection takes its bytes: Point'

dfvm_compile_error_test "dfvm_err_edge_types_source" \
    "$TYPES_TOP"'
graph main { source("stdin") |> show }' \
    'error: line 14: a source gives numbers, bool, msg and structs of numbers, which are the bytes of a file or a connection, or strings, its lines'

dfvm_compile_error_test "dfvm_err_edge_types_sink" \
    "$TYPES_TOP"'
graph main { points |> tags |> sink("file:x") }' \
    'error: line 14: a sink takes numbers, bool, string, msg and structs of numbers'

dfvm_compile_error_test "dfvm_err_edge_types_function" \
    "$TYPES_TOP"'
graph main { points |> map(pick(1)) |> showp }' \
    'error: line 14: with a struct or a slice on its edges, F is the name of a function or a closure: map(F)'

dfvm_compile_error_test "dfvm_err_edge_types_closure_gives" \
    "$TYPES_TOP"'
graph main { points |> map(|p| p.x + p.y) |> showp }' \
    'the closure gives i64, and the edge carries Point'

dfvm_compile_error_test "dfvm_err_memory_arguments" \
    'fn main() (r: i64) {
    println(__mem_load(1, 2))
    mut r = 0
}' \
    "error: line 2: wrong number of arguments: __mem_load"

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

dfvm_asm_error_test "asm_err_syscall_arguments" \
    '.func @main
    push_i64 1
    syscall 7
    ret
.endfunc' \
    ":3: error: a system call takes at most 6 arguments"

dfvm_asm_error_test "asm_err_offset_range" \
    '.func @main
    push_i64 1
    i64.load 4294967296
    ret
.endfunc' \
    ":3: error: the offset must fit in 32 bits"

# The bytes of the memory and system call instructions, and what the
# interpreter says to them.
TOTAL=$((TOTAL + 1))
printf '%s\n' '.func @main' '    push_str "abc"' '    i64.load8_u 9' \
    '    push_i64 1' '    push_i64 2' '    i64.store -8' \
    '    push_i64 3' '    syscall 0' '    ret' '.endfunc' > "$TMPDIR/mem_bytes.dfasm"
if ! "$DFVM_AS" "$TMPDIR/mem_bytes.dfasm" "$TMPDIR/mem_bytes.dfvm" --bytecode > "$TMPDIR/mem_bytes.log" 2>&1; then
    echo "FAIL: mem_instruction_bytes - the DFVM assembler failed"
    cat "$TMPDIR/mem_bytes.log"
    FAIL=$((FAIL + 1))
else
    mem_hex=$(hex_bytes "$TMPDIR/mem_bytes.dfvm")
    case "$mem_hex" in
        *460a09000000*4700f8ffffff*010300000000000000630054*)
            echo "PASS: mem_instruction_bytes"
            PASS=$((PASS + 1))
            ;;
        *)
            echo "FAIL: mem_instruction_bytes - unexpected bytecode $mem_hex"
            FAIL=$((FAIL + 1))
            ;;
    esac
fi

# The interpreter loads and stores only in memory that alloc gave (a
# string is an offset into its own buffer), and runs no system call.
TOTAL=$((TOTAL + 1))
$COMPILER "$TMPDIR/mem_bytes.dfvm" /dev/null --run-dfvm > "$TMPDIR/mem_run.log" 2>&1
mem_rc=$?
if [ $mem_rc -eq 1 ] && grep -qF "error: the interpreter loads and stores only in memory that alloc gave" "$TMPDIR/mem_run.log"; then
    echo "PASS: interpreter_refuses_memory_outside_alloc"
    PASS=$((PASS + 1))
else
    echo "FAIL: interpreter_refuses_memory_outside_alloc - exit status $mem_rc, output:"
    cat "$TMPDIR/mem_run.log"
    FAIL=$((FAIL + 1))
fi

# The output of the interpreter is the output of the program, byte by byte.
TOTAL=$((TOTAL + 1))
echo 'fn main() (r: i64) { println(5) println(-17) print(0) println(1234) println("x") mut r = 0 }' > "$TMPDIR/ip_bytes.al"
"$COMPILER" --dfvm "$TMPDIR/ip_bytes.al" "$TMPDIR/ip_bytes.dfvm" > "$TMPDIR/ip_bytes.log" 2>&1
"$COMPILER" --run-dfvm "$TMPDIR/ip_bytes.dfvm" > "$TMPDIR/ip_bytes.out" 2>> "$TMPDIR/ip_bytes.log"
printf '5\n-17\n01234\nx\n' > "$TMPDIR/ip_bytes.want"
if cmp -s "$TMPDIR/ip_bytes.out" "$TMPDIR/ip_bytes.want"; then
    echo "PASS: interpreter_output_bytes"
    PASS=$((PASS + 1))
else
    echo "FAIL: interpreter_output_bytes"
    od -c "$TMPDIR/ip_bytes.out"
    cat "$TMPDIR/ip_bytes.log"
    FAIL=$((FAIL + 1))
fi

TOTAL=$((TOTAL + 1))
printf '%s\n' '.func @main' '    push_i64 20' '    syscall 0' '    ret' '.endfunc' > "$TMPDIR/sys_only.dfasm"
"$DFVM_AS" "$TMPDIR/sys_only.dfasm" "$TMPDIR/sys_only.dfvm" --bytecode > /dev/null 2>&1
$COMPILER "$TMPDIR/sys_only.dfvm" /dev/null --run-dfvm > "$TMPDIR/sys_run.log" 2>&1
sys_rc=$?
if [ $sys_rc -eq 1 ] && grep -qF "error: the interpreter does not run system calls and the builtins of the machine" "$TMPDIR/sys_run.log"; then
    echo "PASS: interpreter_refuses_system_calls"
    PASS=$((PASS + 1))
else
    echo "FAIL: interpreter_refuses_system_calls - exit status $sys_rc, output:"
    cat "$TMPDIR/sys_run.log"
    FAIL=$((FAIL + 1))
fi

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

echo "--- Memory and system calls (native code only) ---"

if [ "${DFVM_NATIVE:-1}" = "0" ]; then
    echo "(left out: DFVM_NATIVE=0)"
else

dfvm_native_test "dfvm_mem_load" \
    'fn sum_bytes(s: string) (r: i64) {
    let i: i64 = 0
    let c: i64 = 0
    mut r = 0
    mut c = __byte_load(s, 0)
    while c != 0 {
        mut r = r + c
        mut i = i + 1
        mut c = __byte_load(s, i)
    }
}
fn main() (r: i64) {
    println(sum_bytes("abc"))
    println(__byte_load("0123456789", 7))
    println(__mem_load("ABCDEFGH"))
    println(__mem_load("0123456789ABCDEFGH" + 10))
    if __str_eq("same", "same") == 1 { println(1) } else { println(0) }
    if __str_eq("same", "sama") == 1 { println(1) } else { println(0) }
    if __str_eq("same", "sam") == 1 { println(1) } else { println(0) }
    mut r = 0
}' \
    "294 55 5208208757389214273 5208208757389214273 1 0 0"

dfvm_native_test "dfvm_alloc" \
    'fn main() (r: i64) {
    let p: i64 = 0
    let q: i64 = 0
    mut p = __malloc(4096)
    mut q = __malloc(100000)
    __mem_store(p, 123456789)
    __mem_store(q + 99992, 77)
    println(__mem_load(p) + __mem_load(q + 99992))
    println(__mem_load(q))
    if p == q { println(0) } else { println(1) }
    __byte_store(p, 8, 104)
    __byte_store(p, 9, 105)
    __print_str(p + 8)
    __print_str_ln(" there")
    mut r = 0
}' \
    "123456866 0 1 hi there"

# The memory written here is the argument vector of the program.  The
# value of a store is the value stored, and a function that ends in a
# store returns it.
dfvm_native_test "dfvm_mem_store" \
    'fn store_last(p: i64) (r: i64) {
    __mem_store(p, 4242)
}
fn main(args: [string]) (r: i64) {
    let argv: i64 = args.ptr
    let x: i64 = 0
    let keep: i64 = 0
    mut keep = __mem_load(argv)
    __mem_store(argv, 123456789012345)
    println(__mem_load(argv))
    mut x = __mem_store(argv, 77)
    println(x)
    println(__mem_load(argv))
    __byte_store(argv, 0, 65)
    __byte_store(argv, 1, 66)
    println(__byte_load(argv, 0) + __byte_load(argv, 1))
    println(__mem_load(argv))
    mut x = __byte_store(argv, 2, 300)
    println(x)
    println(__byte_load(argv, 2))
    println(store_last(argv))
    println(__mem_load(argv))
    __mem_store(argv, keep)
    mut r = 0
}' \
    "123456789012345 77 77 131 16961 300 44 4242 4242"

# Offsets, written by hand: the compiler always writes the offset 0.
dfvm_object_test "obj_mem_offsets" \
    '.func @main
    param argc: i64
    param argv: i64
    ret r: i64
    local p: i64
    push_str "ABCDEFGHijklmnop"
    pop_local p
    push_local p
    i64.load8_u 9
    call_builtin println_i64 1
    pop
    push_local p
    i64.load 8
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 16
    i64.add
    i64.load8_u -15
    call_builtin println_i64 1
    pop
    push_local argv
    push_i64 -2
    i64.store 8
    push_local argv
    push_i64 8
    i64.add
    i64.load
    call_builtin println_i64 1
    pop
    push_local argv
    push_i64 321
    i64.store8 9
    push_local argv
    i64.load8_u 9
    call_builtin println_i64 1
    pop
    push_local argv
    i64.load8_u 10
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "106 8101815670912281193 66 -2 65 255" 0

# The loads and stores of the other types: whole numbers of 4, 2 and 1
# bytes, with and without the sign, and the floats of 4 and 2 bytes (a
# bf16 store rounds to nearest even, a NaN stays a NaN).  Offsets in the
# instruction and added to the address before it.  f32_round rounds a
# double to the nearest float of 4 bytes.
dfvm_object_test "obj_mem_types" \
    '.func @main
    param argc: i64
    param argv: i64
    ret r: i64
    local p: i64
    push_i64 128
    call_builtin alloc 1
    pop_local p
    push_local p
    push_i64 -8676565436284608016
    i64.store
    push_local p
    push_i64 72623859790382856
    i64.store 8
    push_local p
    i64.load32_s
    call_builtin println_i64 1
    pop
    push_local p
    i64.load32_u
    call_builtin println_i64 1
    pop
    push_local p
    i64.load32_s 4
    call_builtin println_i64 1
    pop
    push_local p
    i64.load32_u 4
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_s 2
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_u 2
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 6
    i64.add
    i64.load16_s
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_u 4
    call_builtin println_i64 1
    pop
    push_local p
    i64.load8_s 1
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 3
    i64.add
    i64.load8_s
    call_builtin println_i64 1
    pop
    push_local p
    i64.load32_s 8
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_s 12
    call_builtin println_i64 1
    pop
    push_local p
    i64.load8_s 15
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 -2
    i64.store32 16
    push_local p
    i64.load 16
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 24
    i64.add
    push_i64 74565
    i64.store16
    push_local p
    i64.load 24
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 -1
    i64.store 32
    push_local p
    push_i64 0
    i64.store16 32
    push_local p
    i64.load 32
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 -1
    i64.store 40
    push_local p
    push_i64 40
    i64.add
    push_i64 0
    i64.store32
    push_local p
    i64.load 40
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 4607632778762754458
    f32.store 48
    push_local p
    i64.load32_u 48
    call_builtin println_i64 1
    pop
    push_local p
    f32.load 48
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 48
    i64.add
    f32.load
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 4607182418800017408
    bf16.store 56
    push_local p
    push_i64 4607200010986061824
    bf16.store 58
    push_local p
    push_i64 60
    i64.add
    push_i64 4607235195358150656
    bf16.store
    push_local p
    push_i64 4607200011522932736
    bf16.store 62
    push_local p
    push_i64 5183643170566569984
    bf16.store 64
    push_local p
    push_i64 -4616154434219540480
    bf16.store 66
    push_local p
    push_i64 9221120237041090560
    bf16.store 68
    push_local p
    push_i64 -2251799813685248
    bf16.store 70
    push_local p
    push_i64 9218868437227405312
    bf16.store 72
    push_local p
    push_i64 4607200010990256128
    bf16.store 74
    push_local p
    i64.load16_u 56
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_u 58
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_u 60
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_u 62
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_u 64
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_u 66
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_u 68
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_u 70
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_u 72
    call_builtin println_i64 1
    pop
    push_local p
    i64.load16_u 74
    call_builtin println_i64 1
    pop
    push_local p
    bf16.load 60
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 49152
    i64.store16 80
    push_local p
    push_i64 80
    i64.add
    bf16.load
    call_builtin println_i64 1
    pop
    push_i64 4591870180066957722
    call_builtin f32_round 1
    call_builtin println_i64 1
    pop
    push_i64 4591870180066957722
    call_builtin 141 1
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "-1009589776 3285377520 -2020170316 2274796980 -15406 50130 -30826 42420 -31 -61 84281096 772 1 4294967294 9029 -65536 -4294967296 1066192077 4607632778870128640 4607632778870128640 16256 16256 16258 16257 32640 49025 32704 65472 32640 16256 4607252787544195072 -4611686018427387904 4591870180174331904 4591870180174331904" 0

# The comparisons without the sign, also in the interpreter.
dfvm_asm_test "asm_unsigned_compare" \
    '.func @main
    ret r: i64
    push_i64 -1
    push_i64 5
    i64.lt_u
    call_builtin println_i64 1
    pop
    push_i64 5
    push_i64 -1
    i64.lt_u
    call_builtin println_i64 1
    pop
    push_i64 3
    push_i64 3
    i64.lt_u
    call_builtin println_i64 1
    pop
    push_i64 3
    push_i64 3
    i64.le_u
    call_builtin println_i64 1
    pop
    push_i64 -1
    push_i64 -1
    i64.le_u
    call_builtin println_i64 1
    pop
    push_i64 0
    push_i64 -1
    i64.le_u
    call_builtin println_i64 1
    pop
    push_i64 -1
    push_i64 0
    i64.le_u
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "0 1 0 1 1 1 0"

# Two results: ret2 returns two words, push_ret2 pushes the second after
# the call (the first is the result of the call as always).
dfvm_object_test "obj_two_results" \
    '.func @two
    param a: i64
    param b: i64
    ret r: i64
    push_local a
    push_i64 1
    i64.add
    push_local b
    push_i64 2
    i64.mul
    ret2
.endfunc
.func @main
    param argc: i64
    param argv: i64
    ret r: i64
    local x: i64
    local y: i64
    push_i64 10
    push_i64 20
    call @two 2
    push_ret2
    pop_local y
    pop_local x
    push_local x
    call_builtin println_i64 1
    pop
    push_local y
    call_builtin println_i64 1
    pop
    push_fn @two
    push_i64 7
    push_i64 8
    call_ptr 3
    push_ret2
    i64.sub
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "11 40 -8" 0

# Several results in the language: let (a, b) = f(...) takes them, two
# words with ret2 and push_ret2, 3 to 8 with retn N and push_retn K (a
# slice takes two words); _ drops one.
dfvm_test "dfvm_several_results" \
    'fn div_mod(a: i64, b: i64) (q: i64, rem: i64) { mut q = a / b mut rem = a % b }
fn three(a: i64) (x: i64, y: f64, z: i64) { mut x = a mut y = __i2f(a) * 1.5 mut z = a * 100 }
fn squares(n: i64) (s: [i64], total: i64) {
    mut s = make([i64], n)
    mut total = 0
    for i in 0..n { mut s[i] = i * i mut total += i * i }
}
fn eight(k: i64) (a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64) {
    mut a = k mut b = k + 1 mut c = k + 2 mut d = k + 3 mut e = k + 4 mut f = k + 5 mut g = k + 6
    mut h = k + 7
    if k > 100 { return }
    mut h = 0 - 1
}
fn main() (r: i64) {
    let (q, rem) = div_mod(17, 5)
    println(q * 10 + rem)
    let (x, y, z) = three(4)
    println(x + __f2i(y) + z)
    let (s, t) = squares(4)
    println(s.len * 1000 + s[3] * 10 + t)
    let (a, b, c, d, e, f, g, h) = eight(1)
    println(a + b + c + d + e + f + g + h)
    let (_, _, _, _, _, _, _, h2) = eight(200)
    println(h2)
    mut (q, _) = div_mod(100, 7)
    println(q)
    mut r = 0
}' \
    "32 410 4104 27 207 14"

# Three to eight words: retn N returns them, push_retn K pushes the word
# K after the call (after push_retn K - 1), after call or call_ptr.
dfvm_object_test "obj_several_results" \
    '.func @three
    param a: i64
    ret r: i64
    push_local a
    push_local a
    push_i64 10
    i64.mul
    push_local a
    push_i64 100
    i64.mul
    retn 3
.endfunc
.func @eight
    ret r: i64
    push_i64 1
    push_i64 2
    push_i64 3
    push_i64 4
    push_i64 5
    push_i64 6
    push_i64 7
    push_i64 8
    retn 8
.endfunc
.func @main
    param argc: i64
    param argv: i64
    ret r: i64
    local x: i64
    local y: i64
    local z: i64
    push_i64 7
    call @three 1
    push_retn 2
    push_retn 3
    pop_local z
    pop_local y
    pop_local x
    push_local x
    call_builtin println_i64 1
    pop
    push_local y
    call_builtin println_i64 1
    pop
    push_local z
    call_builtin println_i64 1
    pop
    call @eight 0
    push_retn 2
    push_retn 3
    push_retn 4
    push_retn 5
    push_retn 6
    push_retn 7
    push_retn 8
    i64.sub
    i64.add
    i64.add
    i64.add
    i64.add
    i64.add
    i64.add
    call_builtin println_i64 1
    pop
    push_fn @three
    push_i64 2
    call_ptr 2
    push_retn 2
    push_retn 3
    i64.sub
    i64.add
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "7 70 700 20 -178" 0

# bounds_fail: the message for an index outside a slice, on the standard
# error, and the exit status 101.
bounds_fail_test() {
    local name="$1"
    local text="$2"
    local expected="$3"
    TOTAL=$((TOTAL + 1))
    printf '%s\n' "$text" > "$TMPDIR/${name}.dfasm"
    if ! "$DFVM_AS" "$TMPDIR/${name}.dfasm" "$TMPDIR/${name}.o" --object $OBJ_FLAGS > "$TMPDIR/${name}.log" 2>&1 \
        || ! link_object "$TMPDIR/${name}.exe" "$TMPDIR/${name}.o" >> "$TMPDIR/${name}.log" 2>&1; then
        echo "FAIL: $name - could not assemble and link"
        cat "$TMPDIR/${name}.log"
        FAIL=$((FAIL + 1))
        return 1
    fi
    "${RUN_IN[@]}" "$TMPDIR/${name}.exe" > "$TMPDIR/${name}.out" 2> "$TMPDIR/${name}.err"
    local rc=$?
    if [ $rc -ne 101 ] || [ -s "$TMPDIR/${name}.out" ] \
        || [ "$(cat "$TMPDIR/${name}.err")" != "$expected" ]; then
        echo "FAIL: $name - expected status 101 and '$expected' on stderr, got $rc and '$(cat "$TMPDIR/${name}.err")'"
        FAIL=$((FAIL + 1))
        return 1
    fi
    if [ "${DFVM_RUN:-1}" != "0" ]; then
        "$DFVM_AS" "$TMPDIR/${name}.dfasm" --run > "$TMPDIR/${name}.out" 2> "$TMPDIR/${name}.err"
        rc=$?
        if [ $rc -ne 101 ] || [ "$(cat "$TMPDIR/${name}.err")" != "$expected" ]; then
            echo "FAIL: $name - run from memory: got $rc and '$(cat "$TMPDIR/${name}.err")'"
            FAIL=$((FAIL + 1))
            return 1
        fi
    fi
    echo "PASS: $name"
    PASS=$((PASS + 1))
}

bounds_fail_test "obj_bounds_fail" \
    '.func @main
    param argc: i64
    param argv: i64
    ret r: i64
    push_str "demo.al"
    push_i64 12
    push_i64 7
    push_i64 4
    call_builtin bounds_fail 4
    pop
    push_i64 0
    ret
.endfunc' \
    "demo.al:12: index 7 out of range for length 4"

bounds_fail_test "obj_bounds_fail_extremes" \
    '.func @main
    ret r: i64
    push_str "dir/x.al"
    push_i64 1
    push_i64 -9223372036854775808
    push_i64 0
    call_builtin bounds_fail 4
    pop
    push_i64 0
    ret
.endfunc' \
    "dir/x.al:1: index -9223372036854775808 out of range for length 0"

# kind 5: a contract that does not hold (1 requires to 4 assert)
bounds_fail_test "obj_bounds_fail_contract" \
    '.func @main
    ret r: i64
    push_str "demo.al"
    push_i64 21474836492
    push_i64 3
    push_i64 0
    call_builtin bounds_fail 4
    pop
    push_i64 0
    ret
.endfunc' \
    "demo.al:12: invariant does not hold"

# System call numbers of this machine.
case "$(uname -s)/$(uname -m)" in
    Darwin/*)      SYS_WRITE=4;  SYS_GETPID=20;  SYS_MMAP=197; SYS_MAP_FLAGS=4098; SYS_CLOSE=6 ;;
    Linux/x86_64)  SYS_WRITE=1;  SYS_GETPID=39;  SYS_MMAP=9;   SYS_MAP_FLAGS=34;   SYS_CLOSE=3 ;;
    Linux/aarch64) SYS_WRITE=64; SYS_GETPID=172; SYS_MMAP=222; SYS_MAP_FLAGS=34;   SYS_CLOSE=57 ;;
    FreeBSD/*)     SYS_WRITE=4;  SYS_GETPID=20;  SYS_MMAP=477; SYS_MAP_FLAGS=4098; SYS_CLOSE=6 ;;
    *)             SYS_WRITE="" ;;
esac

if [ -z "$SYS_WRITE" ]; then
    echo "(left out: no system call numbers for $(uname -s)/$(uname -m))"
else

dfvm_object_test "obj_syscall" \
    ".func @main
    local p: i64
    push_i64 $SYS_WRITE
    push_i64 1
    push_str \"hello\\n\"
    push_i64 6
    syscall 3
    call_builtin println_i64 1
    pop
    push_i64 $SYS_GETPID
    syscall 0
    push_i64 0
    i64.gt
    call_builtin println_i64 1
    pop
    push_i64 $SYS_MMAP
    push_i64 0
    push_i64 8192
    push_i64 3
    push_i64 $SYS_MAP_FLAGS
    push_i64 -1
    push_i64 0
    syscall 6
    pop_local p
    push_local p
    push_i64 123456789012345
    i64.store 4096
    push_local p
    push_i64 4096
    i64.add
    i64.load
    call_builtin println_i64 1
    pop
    push_i64 7
    push_i64 $SYS_WRITE
    push_i64 1
    push_str \"x\\n\"
    push_i64 2
    syscall 3
    i64.add
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc" \
    "hello 6 1 123456789012345 x 9" 0

dfvm_host_test "dfvm_syscall" \
    "fn main() (r: i64) {
    let p: i64 = 0
    let n: i64 = 0
    mut n = __syscall($SYS_WRITE, 1, \"written by a system call\", 24)
    println(n)
    mut p = __syscall($SYS_MMAP, 0, 8192, 3, $SYS_MAP_FLAGS, 0 - 1, 0)
    __mem_store(p + 4096, 31337)
    println(__mem_load(p + 4096))
    if __syscall($SYS_GETPID) > 0 { println(1) } else { println(0) }
    mut r = 0
}" \
    "written by a system call 24 31337 1" 0

# A failed system call has a negative result on every system: closing a
# descriptor that is not open gives -9 (EBADF).  On macOS the kernel
# returns 9 with the carry flag set, and the machine code negates it.
dfvm_host_test "dfvm_syscall_error_is_negative" \
    "fn main() (r: i64) {
    println(__syscall($SYS_CLOSE, 99))
    if __syscall($SYS_CLOSE, 0 - 1) < 0 { println(1) } else { println(0) }
    mut r = 0
}" \
    "-9 1" 0

# os_map_file maps a file read-only: write a file, map it, read it
# through the mapping, unmap it.  A descriptor that is not open gives a
# negative result.  clock_ns counts nanoseconds forward.
dfvm_host_test "dfvm_map_file_and_clock" \
    "fn main() (r: i64) {
    let path = \"$TMPDIR/dfvm_map_file.bin\"
    let buf = __malloc(20000)
    let i = 0
    while i < 20000 {
        __byte_store(buf, i, i % 251)
        mut i = i + 1
    }
    let fd = __os_create(path, 420)
    let n = __os_write(fd, buf, 20000)
    let x = __os_close(fd)
    mut fd = __os_open(path, 0)
    let size = __os_seek(fd, 0, 2)
    let t0 = __clock_ns()
    let p = __os_map_file(fd, size)
    let sum = 0
    let bad = 0
    mut i = 0
    while i < size {
        if __byte_load(p, i) != i % 251 { mut bad = bad + 1 }
        mut sum = sum + __byte_load(p, i)
        mut i = i + 1
    }
    let t1 = __clock_ns()
    println(size)
    println(sum)
    println(bad)
    mut x = __os_release(p, size)
    println(x)
    mut x = __os_close(fd)
    mut x = __os_unlink(path)
    if __os_map_file(99, 4096) < 0 { println(1) } else { println(0) }
    if t0 > 0 { println(1) } else { println(0) }
    if t1 >= t0 { println(1) } else { println(0) }
    if t1 - t0 < 10000000000 { println(1) } else { println(0) }
    mut r = 0
}" \
    "20000 2493160 0 0 1 1 1 1" 0

# The time of day, random bytes, a file to the disk and cut short, and the
# most memory held: __time_ns is within a minute of date(1); 300 random
# bytes (two calls of the kernel) are not all 0 and not the same twice;
# os_sync of a closed descriptor fails; 50 MB more memory shows in
# __mem_peak.  Native, as an executable and as a WebAssembly module.
DFVM_NOW=$(date +%s)
dfvm_host_test "dfvm_time_random_sync" \
    "fn main() (r: i64) {
    let t = __time_ns() / 1000000000 - $DFVM_NOW
    println(t > 0 - 60 && t < 60)
    let a = __malloc(300)
    let b = __malloc(300)
    println(__random(a, 300))
    println(__random(b, 300))
    println(__random(b, 0))
    let zeros = 0
    let same = 0
    for i in 0..300 {
        if __byte_load(a, i) == 0 { mut zeros += 1 }
        if __byte_load(a, i) == __byte_load(b, i) { mut same += 1 }
    }
    println(zeros < 20 && same < 20)
    let path = \"$TMPDIR/dfvm_sync.bin\"
    let fd = __os_create(path, 420)
    println(__os_write(fd, a, 300))
    println(__os_sync(fd))
    println(__os_truncate(fd, 10))
    println(__os_seek(fd, 0, 2))
    println(__os_truncate(fd, 20))
    println(__os_seek(fd, 0, 2))
    println(__os_close(fd))
    println(__os_sync(fd))
    mut fd = __os_open(path, 0)
    let c = __malloc(32)
    println(__os_read(fd, c, 32))
    println(__byte_load(c, 9) == __byte_load(a, 9) && __byte_load(c, 10) == 0)
    __os_close(fd)
    __os_unlink(path)
    let m = __mem_peak()
    println(m > 100000 && m < 1000000000)
    let q = __malloc(50000000)
    for i in 0..50000000 / 4096 { __byte_store(q, i * 4096, 1) }
    println(__mem_peak() - m > 40000000)
    mut r = 0
}" \
    "true 0 0 0 true 300 0 0 10 0 20 0 -9 20 true true true" 0

# Processes by name: os_fork, then in the new process os_dup2 of a file
# to the output and os_exec of /bin/sh, which writes a line to the file
# and ends with 7; the old one waits with os_wait (the status of the
# kernel: the end status in bits 8 to 15).  os_exec of a program that is
# not there fails (-2, ENOENT), and the new process ends with 127.  The
# web has no processes: os_fork gives -38 there (run_web_tests.sh).
dfvm_host_test "dfvm_processes" \
    "fn spawn(path: string, arg: string, out: i64) (r: i64) {
    let argv = __malloc(32)
    __mem_store(argv, path + 0)
    __mem_store(argv + 8, \"-c\" + 0)
    __mem_store(argv + 16, arg + 0)
    __mem_store(argv + 24, 0)
    let envp = __malloc(8)
    __mem_store(envp, 0)
    let pid = __os_fork()
    if pid == 0 {
        __os_dup2(out, 1)
        __os_exec(path, argv, envp)
        __os_exit(127)
    }
    let st = __malloc(8)
    __mem_store(st, 0)
    let w = __os_wait(pid, st)
    if w != pid { mut r = 0 - 1000 } else { mut r = (__mem_load(st) >> 8) & 255 }
}

fn main() (r: i64) {
    let path = \"$TMPDIR/dfvm_processes.txt\"
    let fd = __os_create(path, 420)
    println(spawn(\"/bin/sh\", \"echo from the child; exit 7\", fd))
    println(spawn(\"/no/such/program\", \"\", fd))
    __os_close(fd)
    let buf = __malloc(64)
    mut fd = __os_open(path, 0)
    let n = __os_read(fd, buf, 64)
    __os_close(fd)
    __os_unlink(path)
    println(n)
    println(__byte_load(buf, 0) == 102 && __byte_load(buf, 13) == 100)
    let argv = __malloc(8)
    __mem_store(argv, 0)
    println(__os_exec(\"/no/such/program\", argv, argv))
    println(__os_wait(0 - 1, argv))
    mut r = 0
}" \
    "7 127 15 true -2 -10" 0

# The system calls by name 201 to 217, whose numbers the assembler
# writes for each system: the user and the group, a working folder of its
# own (os_chdir), a second name of a file (os_link) and what os_fstat says
# of it (its size, at a place of the layout of each system), a limit
# (os_getrlimit, RLIMIT_NOFILE: 8 on macOS and FreeBSD, 7 on Linux),
# os_fcntl (F_GETFD), socket_shutdown (the other side reads the end), a
# new process that os_wait_try finds running, os_kill ends and os_wait
# waits for, the mask of signals (os_sigmask with SIG_BLOCK and no set:
# 1 on macOS and FreeBSD, 0 on Linux), os_setsid of a process that leads
# no group, and os_unmount of what is no mount.
dfvm_host_test "dfvm_named_calls" \
    "fn main() (r: i64) {
    println(__os_getuid() >= 0 && __os_getgid() >= 0)
    let dir = \"$TMPDIR/dfvm_named_calls\"
    let e = __os_mkdir(dir, 448)
    println(__os_chdir(dir))
    let fd = __os_create(\"a\", 420)
    println(__os_write(fd, \"hello\", 5))
    println(__os_link(\"a\", \"b\"))
    let st = __malloc(256)
    println(__os_fstat(fd, st))
    let at = 96
    if __target_os() == 1 { mut at = 48 }
    if __target_os() == 2 { mut at = 72 }
    println(__mem_load(st + at))
    __os_close(fd)
    let lim = __malloc(16)
    let which = 8
    if __target_os() == 1 { mut which = 7 }
    println(__os_getrlimit(which, lim) == 0 && __mem_load(lim) > 0)
    println(__os_fcntl(1, 1, 0) >= 0)
    let p = __malloc(8)
    println(__socket_pair(1, 1, 0, p))
    let a = __mem_load(p) & 4294967295
    let b = (__mem_load(p) >> 32) & 4294967295
    println(__socket_shutdown(a, 1))
    let buf = __malloc(8)
    println(__socket_recv(b, buf, 8, 0))
    let pid = __os_fork()
    if pid == 0 {
        __poll(0, 0, 10000)
        __os_exit(0)
    }
    let ws = __malloc(8)
    println(__os_wait_try(pid, ws))
    println(__os_kill(pid, 9))
    println(__os_wait(pid, ws) == pid && (__mem_load(ws) & 127) == 9)
    let old = __malloc(16)
    let how = 1
    if __target_os() == 1 { mut how = 0 }
    println(__os_sigmask(how, 0, old))
    println(__os_setsid() != 0)
    __os_unlink(\"a\")
    __os_unlink(\"b\")
    __os_chdir(\"..\")
    __os_rmdir(dir)
    println(__os_unmount(\"/no/such/mount\", 0) < 0)
    mut r = 0
}" \
    "true 0 5 0 0 5 true true 0 0 0 0 0 true 0 true true" 0

# Directories by name: os_mkdir (twice: -17, EEXIST), os_create_new (twice:
# -17), os_flock alone and without waiting, os_rename into the new
# directory, os_readdir of it (its entries in the format of the system,
# where the name of the file is found), os_rmdir of a directory that is
# not empty (an error whose number differs between the systems) and of
# one that is.
dfvm_host_test "dfvm_directories" \
    "fn has(p: i64, n: i64, w: string) (r: bool) {
    mut r = false
    let k = __str_len(w)
    for i in 0..n - k + 1 {
        let same = true
        for j in 0..k {
            if __byte_load(p, i + j) != __byte_load(w, j) { mut same = false }
        }
        if same { mut r = true }
    }
}

fn main() (r: i64) {
    let dir = \"$TMPDIR/dfvm_dir\"
    let file = \"$TMPDIR/dfvm_dir_file\"
    let moved = \"$TMPDIR/dfvm_dir/moved_file\"
    println(__os_mkdir(dir, 493))
    println(__os_mkdir(dir, 493))
    let fd = __os_create_new(file, 420)
    println(fd > 2)
    println(__os_create_new(file, 420))
    println(__os_flock(fd, 2 + 4))
    println(__os_flock(fd, 8))
    __os_close(fd)
    println(__os_rename(file, moved))
    println(__os_open(file, 0))
    let d = __os_open(dir, 0)
    let buf = __malloc(8192)
    let place = __malloc(8)
    let n = __os_readdir(d, buf, 8192, place)
    println(n > 0 && has(buf, n, \"moved_file\"))
    let more = __os_readdir(d, buf, 8192, place)
    println(more)
    __os_close(d)
    println(__os_rmdir(dir) < 0)
    println(__os_unlink(moved))
    println(__os_rmdir(dir))
    println(__os_rmdir(dir))
    mut r = 0
}" \
    "0 -17 true -17 0 0 0 -2 true 0 true 0 0 -2" 0

# The same with the C library (macOS: --object --libc), where each of
# these calls is a function of C behind a small routine that the
# assembler writes (os_stub).  The routines of the calls with the highest
# numbers were not written once, and such a call went to the start of the
# program.
if [ "$(uname -s)" = Darwin ] && [ -z "$OBJ_FLAGS" ] && [ "${DFVM_NATIVE:-1}" != "0" ] \
    && [ -f "$TMPDIR/dfvm_directories.dfasm" ]; then
    TOTAL=$((TOTAL + 1))
    if "$DFVM_AS" "$TMPDIR/dfvm_directories.dfasm" "$TMPDIR/dfvm_directories_libc.o" --object --libc \
            > "$TMPDIR/dfvm_directories_libc.log" 2>&1 \
        && link_object "$TMPDIR/dfvm_directories_libc" "$TMPDIR/dfvm_directories_libc.o" \
            >> "$TMPDIR/dfvm_directories_libc.log" 2>&1 \
        && [ "$(within 10 "$TMPDIR/dfvm_directories_libc" | head -20 | tr '\n' ' ')" = "0 -17 true -17 0 0 0 -2 true 0 true 0 0 -2 " ]; then
        echo "PASS: dfvm_directories_libc"
        PASS=$((PASS + 1))
    else
        echo "FAIL: dfvm_directories_libc - the directories with the C library (--object --libc)"
        cat "$TMPDIR/dfvm_directories_libc.log"
        FAIL=$((FAIL + 1))
    fi
fi

# The clock writes nothing but its 16 bytes: the system call gettimeofday
# of macOS writes mach_absolute_time to its third argument when that is
# not 0, and before the fix the register held what a call before left
# there (the address of a buffer here, of a struct Buf in lib/tls.al).
dfvm_host_test "dfvm_time_no_stray_write" \
    "fn touch(a: i64, b: i64, c: i64) (r: i64) { mut r = a + b + c }

fn main() (r: i64) {
    let guard = __malloc(32)
    for i in 0..4 { __mem_store(guard + 8 * i, 0) }
    let t = 0
    for i in 0..1000 {
        let x = touch(1, 2, guard + 8)
        mut t = __time_ns()
    }
    let bad = 0
    for i in 0..4 { mut bad += __mem_load(guard + 8 * i) }
    println(bad)
    mut r = 0
}" \
    "0" 0

dfvm_compile_error_test "dfvm_err_random_arguments" \
    'fn main() (r: i64) { println(__random(1)) mut r = 0 }' \
    "wrong number of arguments"

# The socket builtins, __poll and __fcntl_set_nonblock are system calls by
# name: the assembler writes them for its target.  A pair of connected
# sockets (made with the socketpair call of this machine, which has no
# name): nothing to read at first, 8 bytes after the send, and no waiting
# once the socket is set not to block.
case "$(uname -s)/$(uname -m)" in
    Darwin/*)      SYS_SOCKETPAIR=135 ;;
    Linux/x86_64)  SYS_SOCKETPAIR=53 ;;
    Linux/aarch64) SYS_SOCKETPAIR=199 ;;
    FreeBSD/*)     SYS_SOCKETPAIR=135 ;;
    *)             SYS_SOCKETPAIR="" ;;
esac
if [ -z "$SYS_SOCKETPAIR" ]; then
    echo "(left out: dfvm_socket_builtins on $(uname -s)/$(uname -m))"
else
dfvm_host_test "dfvm_socket_builtins" \
    "fn main() (r: i64) {
    let sv = __malloc(16)
    let rc = __syscall($SYS_SOCKETPAIR, 1, 1, 0, sv)
    let fds = __mem_load(sv)
    let a = fds & 4294967295
    let b = fds >> 32
    let buf = __malloc(16)
    let buf2 = __malloc(16)
    let pf = __malloc(16)
    __mem_store(pf, b + (1 << 32))
    println(rc)
    println(__poll(pf, 1, 0))
    __mem_store(buf, 12345)
    println(__socket_send(a, buf, 8, 0))
    println(__poll(pf, 1, 0))
    println(__socket_recv(b, buf2, 8, 0))
    println(__mem_load(buf2))
    println(__fcntl_set_nonblock(b))
    if __socket_recv(b, buf2, 8, 0) == 8 { println(1) } else { println(0) }
    println(__socket_close(a))
    println(__socket_close(b))
    mut r = 0
}" \
    "0 0 8 1 8 12345 0 0 0 0" 0
fi

# for over a channel: several coroutines share the values, each value goes
# to one of them, also with break and continue; the loops end when the
# channel is closed and empty.  A channel of another type of values.
dfvm_native_test "dfvm_for_chan" \
    'coro give(c: chan<i64>, d: chan<f64>, n: i64) {
    for i in 0..n { let e: i64 = __chan_send_b(c, i) }
    let e: i64 = __chan_close(c)
    for i in 0..4 { mut e = __chan_send_b(d, __i2f(i) * 1.5) }
    mut e = __chan_close(d)
}
coro one(c: chan<i64>, sum: i64, most: i64) {
    let n: i64 = 0
    for v in c {
        if v % 2 == 1 { continue }
        let e: i64 = __atomic_add(sum, v)
        mut n = n + 1
        if n == most { break }
    }
    let e: i64 = __atomic_add(sum + 8, 1)
}
coro halves(d: chan<f64>) {
    let s: f64 = 0.0
    for x in d {
        for i in 0..2 { mut s = s + x }
    }
    println(__f2i(s * 10.0))
}
fn main() (r: i64) {
    let q: i64 = __sched_create()
    let c: i64 = __chan_create(3)
    let d: i64 = __chan_create(1)
    let sum: i64 = __malloc(16)
    __sched_spawn(q, __coro_create(give, c, d, 1000))
    for i in 0..5 { __sched_spawn(q, __coro_create(one, c, sum, 1000 - i * 990 / 4)) }
    __sched_spawn(q, __coro_create(halves, d))
    __sched_run(q)
    println(__mem_load(sum))
    println(__mem_load(sum + 8))
    println(__chan_len(c))
    mut r = 0
}' \
    "180 249500 5 0"

# __chan_take gives 0 for an empty channel; the value that it takes is in
# the frame of the coroutine.
dfvm_native_test "dfvm_chan_take" \
    'coro f(c: chan<i64>) {
    println(__chan_take(c))
    println(__chan_send(c, 7))
    println(__chan_send(c, 0 - 8))
    println(__chan_len(c))
    println(__chan_take(c))
    println(__mem_load(__coro_self() + 40))
    println(__chan_take(c))
    println(__mem_load(__coro_self() + 40))
    println(__chan_take(c))
    println(__chan_len(c))
}
fn main() (r: i64) {
    let q: i64 = __sched_create()
    __sched_spawn(q, __coro_create(f, __chan_create(2)))
    __sched_run(q)
    mut r = 0
}' \
    "0 1 1 2 1 7 1 -8 0 0"

# __chan_send_n and __chan_recv_n move several values under one lock: as
# many as fit, or as there are.
dfvm_native_test "dfvm_chan_send_recv_n" \
    'fn main() (r: i64) {
    let c: i64 = __chan_create(4)
    let p: i64 = __malloc(64)
    let o: i64 = __malloc(64)
    for i in 0..6 { __mem_store(p + i * 8, 10 + i) }
    println(__chan_recv_n(c, o, 4))
    println(__chan_send_n(c, p, 6))
    println(__chan_send_n(c, p, 6))
    println(__chan_len(c))
    println(__chan_recv(c))
    println(__chan_send_n(c, p + 32, 2))
    println(__chan_recv_n(c, o, 3))
    println(__mem_load(o) + __mem_load(o + 8) * 100 + __mem_load(o + 16) * 10000)
    println(__chan_recv_n(c, o, 8))
    println(__mem_load(o))
    __chan_close(c)
    println(__chan_send_n(c, p, 1))
    println(__chan_recv_n(c, o, 1))
    mut r = 0
}' \
    "0 4 0 4 10 1 3 131211 1 14 -1 0"

# A coroutine that waits for several values takes them with one call.
dfvm_native_test "dfvm_chan_n_coroutines" \
    'coro give(c: chan<i64>, n: i64) (r: stream<i64>) {
    let p: i64 = __malloc(64)
    let i: i64 = 0
    while i < n {
        let k: i64 = 0
        while k < 8 && i + k < n { __mem_store(p + k * 8, i + k)  mut k = k + 1 }
        let sent: i64 = 0
        while sent < k {
            let m: i64 = __chan_send_n(c, p + sent * 8, k - sent)
            if m > 0 { mut sent = sent + m } else {
                let me: i64 = __coro_self()
                __mem_store(me + 40, c)
                __mem_store(me + 32, 1)
                yield 0
                __mem_store(me + 32, 0)
            }
        }
        mut i = i + k
    }
    __chan_close(c)
}
coro sum(c: chan<i64>) {
    let p: i64 = __malloc(64)
    let s: i64 = 0
    while __chan_wait_recv(c) == 1 {
        let m: i64 = __chan_recv_n(c, p, 8)
        for i in 0..m { mut s = s + __mem_load(p + i * 8) }
    }
    println(s)
}
fn run(w: i64) (r: i64) {
    let q: i64 = __sched_create()
    let c: i64 = __chan_create(5)
    __sched_spawn(q, __coro_create(sum, c))
    __sched_spawn(q, __coro_create(give, c, 10000))
    __sched_set_workers(q, w)
    mut r = __sched_run(q)
}
fn main() (r: i64) {
    println(run(1))
    println(run(4))
    mut r = 0
}' \
    "49995000 0 49995000 0"

# A scheduler whose word +88 is 1 ends its run when every coroutine waits
# for a channel and no worker can let one go on: sched_run gives how many
# have not finished, and +96 is 1.  The coroutines that can finish do.
dfvm_native_test "dfvm_sched_every_coroutine_waits" \
    'coro a(x: chan<i64>, y: chan<i64>) { let v: i64 = __chan_recv_b(x)  let e: i64 = __chan_send_b(y, v) }
coro b(x: chan<i64>, y: chan<i64>) { let v: i64 = __chan_recv_b(y)  let e: i64 = __chan_send_b(x, v) }
coro give(x: chan<i64>, n: i64) { for i in 0..n { let e: i64 = __chan_send_b(x, i) }  let e: i64 = __chan_close(x) }
coro sum(x: chan<i64>) { let s: i64 = 0  for v in x { mut s = s + v }  println(s) }
fn run(w: i64, both: i64) (r: i64) {
    let q: i64 = __sched_create()
    let x: chan<i64> = __chan_create(4)
    let y: chan<i64> = __chan_create(4)
    let z: chan<i64> = __chan_create(4)
    __sched_spawn(q, __coro_create(a, x, y))
    if both == 1 { __sched_spawn(q, __coro_create(b, x, y)) }
    __sched_spawn(q, __coro_create(give, z, 1000))
    __sched_spawn(q, __coro_create(sum, z))
    __mem_store(q + 88, 1)
    __sched_set_workers(q, w)
    println(__sched_run(q))
    println(__mem_load(q + 96))
    mut r = 0
}
fn fine(w: i64) (r: i64) {
    let q: i64 = __sched_create()
    let z: chan<i64> = __chan_create(4)
    __sched_spawn(q, __coro_create(give, z, 1000))
    __sched_spawn(q, __coro_create(sum, z))
    __mem_store(q + 88, 1)
    __sched_set_workers(q, w)
    println(__sched_run(q))
    println(__mem_load(q + 96))
    mut r = 0
}
fn main() (r: i64) {
    mut r = run(1, 1)
    mut r = run(2, 1)
    mut r = run(8, 0)
    mut r = fine(1)
    mut r = fine(3)
    mut r = 0
}' \
    "499500 2 1 499500 2 1 499500 1 1 499500 0 0 499500 0 0"

# A coroutine that a channel lets go on waits in the queue of the worker
# that did it.  When that worker is in a long computation, another worker
# takes the coroutine from its queue.
dfvm_native_test "dfvm_sched_worker_behind" \
    'coro long(c: chan<i64>, flag: i64) {
    let e: i64 = __chan_send_b(c, 1)
    let t: i64 = __clock_ns()
    while __atomic_load(flag) == 0 && __clock_ns() - t < 20000000000 { mut e = e + 1 }
    println(__atomic_load(flag) + 1)
}
coro other(c: chan<i64>, flag: i64) {
    let v: i64 = __chan_recv_b(c)
    println(v)
    __atomic_store(flag, 1)
}
fn main() (r: i64) {
    let q: i64 = __sched_create()
    let c: chan<i64> = __chan_create(1)
    let flag: i64 = __malloc(8)
    if __cpu_count() < 2 {
        println(1)
        println(2)
        println(0)
    } else {
        __sched_spawn(q, __coro_create(other, c, flag))
        __sched_spawn(q, __coro_create(long, c, flag))
        __sched_set_workers(q, 2)
        println(__sched_run(q))
    }
    mut r = 0
}' \
    "1 2 0"

# The parts of lib/graph.al: a source that reads 8-byte values from a
# file, a function, closures that filter and map, and a sink that prints.
# The source and the sink of a file are system calls by name (os_open,
# os_create, os_read, os_write).
printf '\001\0\0\0\0\0\0\0\002\0\0\0\0\0\0\0\003\0\0\0\0\0\0\0\004\0\0\0\0\0\0\0\005\0\0\0\0\0\0\0\006\0\0\0\0\0\0\0' \
    > "$TMPDIR/graph_in.bin"

dfvm_host_test "dfvm_graph_stages" \
    "import \"lib/graph.al\"
fn inc(x: i64) (r: i64) { mut r = x + 1 }
graph main { source(\"file:$TMPDIR/graph_in.bin\") |> inc |> filter(|x| x != 4) |> map(|x| x * 10) |> sink(\"stdout\") }" \
    "20 30 50 60 70" 0

# A coroutine between the parts, and a function behind it.
dfvm_host_test "dfvm_graph_coroutine_and_parts" \
    "import \"lib/graph.al\"
fn inc(x: i64) (r: i64) { mut r = x + 1 }
coro tens(from: chan<i64>, to: chan<i64>) { for v in from { let e: i64 = __chan_send_b(to, v * 10) } }
graph main { source(\"file:$TMPDIR/graph_in.bin\") |> tens |> inc |> sink(\"stdout\") }" \
    "11 21 31 41 51 61" 0

# reduce gives one value when its edge ends; a file as sink, which the
# next program reads without any node between source and sink; a function
# that filters and a function that reduces.
dfvm_host_test "dfvm_graph_reduce_to_a_file" \
    "import \"lib/graph.al\"
graph main { source(\"file:$TMPDIR/graph_in.bin\") |> reduce(|x, acc| x + acc, 100) |> sink(\"file:$TMPDIR/graph_out.bin\") }" \
    "" 0
dfvm_host_test "dfvm_graph_source_to_sink" \
    "import \"lib/graph.al\"
graph main { source(\"file:$TMPDIR/graph_out.bin\") |> sink(\"stdout\") }" \
    "121" 0
dfvm_host_test "dfvm_graph_reduce_and_functions" \
    "import \"lib/graph.al\"
fn odd(x: i64) (r: i64) { mut r = x & 1 }
fn add(x: i64, acc: i64) (r: i64) { mut r = x + acc }
graph main { source(\"file:$TMPDIR/graph_in.bin\") |> filter(odd) |> reduce(add, 7) |> sink(\"stdout\") }" \
    "16" 0
# A source whose file is not there stops the graph.
dfvm_host_test "dfvm_graph_no_file" \
    "import \"lib/graph.al\"
graph main { source(\"file:$TMPDIR/graph_missing.bin\") |> sink(\"stdout\") }" \
    "" 1

# More values than one batch: the parts take up to 64 values from an edge
# at a time, and the nodes run on workers of their own.  1000 values (0 to
# 999) through a map, a filter and a reduce; then the last nine in order.
gk_i=0
: > "$TMPDIR/graph_k.bin"
while [ $gk_i -lt 1000 ]; do
    printf "\\$(printf %03o $((gk_i % 256)))\\$(printf %03o $((gk_i / 256)))\\000\\000\\000\\000\\000\\000" >> "$TMPDIR/graph_k.bin"
    gk_i=$((gk_i + 1))
done
dfvm_host_test "dfvm_graph_batches" \
    "import \"lib/graph.al\"
graph main { source(\"file:$TMPDIR/graph_k.bin\") |> map(|x| x * 2) |> filter(|x| x % 3 != 0) |> reduce(|x, acc| x + acc, 0) |> sink(\"stdout\") }" \
    "665334" 0
dfvm_host_test "dfvm_graph_batches_in_order" \
    "import \"lib/graph.al\"
graph main { source(\"file:$TMPDIR/graph_k.bin\") |> filter(|x| x > 990) |> sink(\"stdout\") }" \
    "991 992 993 994 995 996 997 998 999" 0

fi
fi

echo "--- String builtins (the runtime written in alang) ---"

# The string builtins of machine code (and the channels, the coroutines
# and the scheduler) are written in alang, in selfhost/dfvm_rt.al.  The assembler carries the DFVM assembly of that
# file (rt_text in dfvm_as.al), which must be what the file compiles to.
TOTAL=$((TOTAL + 1))
if ALANG_COMPILER="$COMPILER" "$ROOT/selfhost/dfvm_rt_embed.sh" --check \
    > "$TMPDIR/rt_embed.log" 2>&1; then
    echo "PASS: dfvm_runtime_text_is_current"
    PASS=$((PASS + 1))
else
    echo "FAIL: dfvm_runtime_text_is_current"
    cat "$TMPDIR/rt_embed.log"
    FAIL=$((FAIL + 1))
fi

# The interpreter has these builtins itself; machine code calls the
# runtime.  Both must print the same.
dfvm_test "dfvm_str_builtins" \
    'fn show(s: string) (r: i64) {
    __print_str(s)
    __print_str(" ")
    mut r = 0
}
fn main() (r: i64) {
    let a: string = 0
    let b: string = 0
    let c: string = 0
    mut a = "hello"
    mut b = ", world"
    mut c = __str_cat(a, b)
    __print_str_ln(c)
    println(__str_len(c))
    println(__str_len(""))
    println(__str_at(c, 4))
    println(__str_cmp("abc", "abd"))
    println(__str_cmp("abd", "abc"))
    println(__str_cmp("abc", "abc"))
    println(__str_cmp("ab", "abc"))
    println(__str_cmp("abc", "ab"))
    mut r = show(__str_fmt_int(0))
    mut r = show(__str_fmt_int(7))
    mut r = show(__str_fmt_int(1234567890123))
    mut r = show(__str_fmt_int(0 - 42))
    mut r = show(__str_fmt_int(9223372036854775807))
    __print_str_ln(__str_cat(__str_fmt_int(12), __str_cat(" + ", __str_fmt_int(0 - 5))))
    println(__str_len(__str_cat("", "")))
    println(__str_len(a) + __str_len(b))
    mut r = 0
}' \
    "hello, world 12 0 111 -1 1 0 -1 1 0 7 1234567890123 -42 9223372036854775807 12 + -5 0 12"

if [ "${DFVM_NATIVE:-1}" = "0" ]; then
    echo "(left out: DFVM_NATIVE=0)"
else

# The smallest number has no positive counterpart.  Bytes above 127
# compare as numbers from 0 to 255.
dfvm_native_test "dfvm_str_runtime_edges" \
    'fn main() (r: i64) {
    let p: i64 = 0
    let q: i64 = 0
    __print_str_ln(__str_fmt_int(0 - 9223372036854775807 - 1))
    __print_str_ln(__str_fmt_int(0 - 9223372036854775807))
    mut p = __malloc(16)
    mut q = __malloc(16)
    __byte_store(p, 0, 200)
    __byte_store(q, 0, 100)
    println(__str_cmp(p, q))
    println(__str_cmp(q, p))
    println(__str_at(p, 0))
    println(__str_len(p))
    mut r = 0
}' \
    "-9223372036854775808 -9223372036854775807 1 -1 200 1"

# Two object files that both use the runtime: each has its own copy,
# which the other file does not see.
TOTAL=$((TOTAL + 1))
cat > "$TMPDIR/obj_str_main.dfasm" <<'DFASM'
.func @main
    ret r: i64
    push_str "ab"
    push_str "cd"
    call_builtin str_cat 2
    call_builtin println_str 1
    pop
    push_i64 7
    call @describe 1
    call_builtin println_str 1
    pop
    push_i64 0
    ret
.endfunc
DFASM
cat > "$TMPDIR/obj_str_lib.dfasm" <<'DFASM'
.func @describe
    param n: i64
    ret r: i64
    push_str "n = "
    push_local n
    call_builtin str_fmt_int 1
    call_builtin str_cat 2
    ret
.endfunc
DFASM
object_run_check "obj_two_files_with_runtime" "abcd n = 7" 0 \
    "$TMPDIR/obj_str_main.dfasm" "$TMPDIR/obj_str_lib.dfasm" --

fi

dfvm_asm_error_test "obj_err_runtime_builtin_arguments" \
    '.func @main
    push_str "a"
    call_builtin str_len 2
    ret
.endfunc' \
    ":3: error: this builtin takes 1 argument" \
    --object

# A system call by name takes the arguments its name says, on every
# system.
dfvm_asm_error_test "obj_err_os_builtin_arguments" \
    '.func @main
    push_i64 1
    call_builtin os_close 2
    ret
.endfunc' \
    ":3: error: this builtin takes 1 argument" \
    "--object --target=freebsd --x86-64"

dfvm_asm_error_test "obj_err_target_os_arguments" \
    '.func @main
    push_i64 1
    call_builtin target_os 1
    ret
.endfunc' \
    ":3: error: this builtin takes no arguments" \
    "--object --target=linux --aarch64"

dfvm_asm_error_test "asm_err_runtime_name" \
    '.func @rt.str_len
    push_i64 0
    ret
.endfunc
.func @main
    push_i64 0
    ret
.endfunc' \
    ":1: error: names that start with rt. belong to the runtime of the assembler"

echo "--- Coroutines in machine code ---"

# In machine code a coroutine is stackless: a .coro keeps its slots and
# its operand stack in a frame on the heap across a yield, and a resume
# is a call of its code.  coro_create, coro_resume, coro_done and the
# scheduler are functions of the runtime written in alang (dfvm_rt.al);
# yield, coro_ret, coro_switch and the blocking channel builtins are
# machine code of the assembler.  The coroutine tests further up run
# this way too.

# What every way of running a program agrees on: the result of a
# coroutine is what its last resume gives, and after that it gives 0.
dfvm_test "dfvm_coro_result_and_done" \
    'coro gen() (r: i64) { yield 5; mut r = 77 }
fn main() (r: i64) {
    let s = __coro_create(gen)
    println(__coro_resume(s))
    println(__coro_done(s))
    println(__coro_resume(s))
    println(__coro_done(s))
    println(__coro_resume(s))
    mut r = 0
}' \
    "5 0 77 1 0"

# Outside of a coroutine nobody can make room in a full channel or fill
# an empty one: the blocking builtins give 0 instead of waiting.
dfvm_test "dfvm_chan_blocking_outside_coroutine" \
    'fn main() (r: i64) {
    let ch = __chan_create(1)
    println(__chan_send_b(ch, 7))
    println(__chan_send_b(ch, 8))
    println(__chan_recv_b(ch))
    println(__chan_recv_b(ch))
    mut r = 0
}' \
    "1 0 7 0"

# await outside of a coroutine resumes once.  In a coroutine it resumes
# until the other coroutine is done, hands every value on to its own
# caller, and gives the result of the other coroutine.
dfvm_test "dfvm_await" \
    'coro producer() (r: i64) { yield 10; yield 20; yield 30; mut r = 7 }
coro consumer() (r: i64) {
    let s = __coro_create(producer)
    let v = await s
    yield v + 100
    mut r = 0
}
fn main() (r: i64) {
    let g = __coro_create(producer)
    let v = await g
    println(v)
    let c = __coro_create(consumer)
    println(__coro_resume(c))
    println(__coro_resume(c))
    println(__coro_resume(c))
    println(__coro_resume(c))
    println(__coro_done(c))
    mut r = 0
}' \
    "10 10 20 30 107 0"

# A function named as a value is a string in bytecode and an address in
# machine code.
dfvm_asm_test "asm_push_fn_name" \
    '.coro @gen
    param n: i64
    ret r: i64
    push_local n
    push_i64 1
    i64.add
    yield
    push_i64 0
    coro_ret
.endfunc
.func @main
    local s: i64
    push_fn_name @gen
    push_i64 41
    call_builtin coro_create 2
    pop_local s
    push_local s
    call_builtin coro_resume 1
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "42"

if [ "${DFVM_NATIVE:-1}" = "0" ]; then
    echo "(left out: DFVM_NATIVE=0)"
else

dfvm_native_test "dfvm_coro_five_arguments" \
    'coro gen(a: i64, b: i64, c: i64, d: i64, e: i64) (r: i64) { yield a; yield b + c; yield d * e }
fn main() (r: i64) {
    let s = __coro_create(gen, 1, 2, 3, 4, 5)
    println(__coro_resume(s))
    println(__coro_resume(s))
    println(__coro_resume(s))
    mut r = 0
}' \
    "1 5 20"

# The calls a coroutine makes use the stack of the side that resumed it;
# its slots are still there after a yield.
dfvm_native_test "dfvm_coro_calls_on_its_stack" \
    'fn depth(n: i64) (r: i64) { if n == 0 { mut r = 0 } else { mut r = 1 + depth(n - 1) } }
coro gen(n: i64) (r: i64) {
    let a = depth(n)
    yield a
    let b = depth(n * 2)
    yield a + b
}
fn main() (r: i64) {
    let s = __coro_create(gen, 300)
    println(depth(50))
    println(__coro_resume(s))
    println(depth(60))
    println(__coro_resume(s))
    mut r = 0
}' \
    "50 300 60 900"

# A coroutine that resumes another coroutine.
dfvm_native_test "dfvm_coro_resumes_coroutine" \
    'coro inner(k: i64) (r: i64) { yield k + 1; yield k + 2 }
coro outer() (r: i64) {
    let s = __coro_create(inner, 100)
    yield 10 + __coro_resume(s)
    yield 20 + __coro_resume(s)
}
fn main() (r: i64) {
    let o = __coro_create(outer)
    println(__coro_resume(o))
    println(__coro_resume(o))
    println(__coro_done(o))
    println(__coro_resume(o))
    println(__coro_done(o))
    mut r = 0
}' \
    "111 122 0 0 1"

# The scheduler resumes two coroutines in turn; a full or an empty
# channel makes a coroutine wait for the other one.
dfvm_native_test "dfvm_sched_blocking_channels" \
    'coro producer(ch: i64) (r: i64) {
    let i = 1
    while i <= 6 {
        let s = __chan_send_b(ch, i * i)
        mut i = i + 1
    }
}
coro consumer(ch: i64) (r: i64) {
    let i = 0
    while i < 6 {
        let v = __chan_recv_b(ch)
        println(v)
        mut i = i + 1
    }
}
fn main() (r: i64) {
    let ch = __chan_create(2)
    let q = __sched_create()
    let c = __coro_create(consumer, ch)
    let p = __coro_create(producer, ch)
    __sched_spawn(q, c)
    __sched_spawn(q, p)
    __sched_run(q)
    println(__coro_done(c) + __coro_done(p))
    mut r = 0
}' \
    "1 4 9 16 25 36 2"

# __yield_to names the port a value belongs to, and __coro_port gives the
# port of the last one.
dfvm_native_test "dfvm_yield_to_port" \
    'coro gen(n: i64) (r: i64) { __yield_to(0, n); __yield_to(3, n + 1); __yield_to(1, n + 2); mut r = 0 }
fn main() (r: i64) {
    let s = __coro_create(gen, 100)
    println(__coro_port(s))
    println(__coro_resume(s))
    println(__coro_port(s))
    println(__coro_resume(s))
    println(__coro_port(s))
    println(__coro_resume(s))
    println(__coro_port(s))
    println(__coro_resume(s))
    println(__coro_done(s))
    mut r = 0
}' \
    "0 100 0 101 3 102 1 0 1"

# Values on the operand stack of a coroutine stay there across a wait
# for a channel: the first argument of add3 is pushed before the
# coroutine waits, and the second after it.
dfvm_native_test "dfvm_coro_stack_across_wait" \
    'fn add3(a: i64, b: i64, c: i64) (r: i64) { mut r = a * 100 + b * 10 + c }
coro worker(ch: i64, k: i64) (r: i64) {
    yield add3(k, __chan_recv_b(ch), k + 1)
    yield add3(__chan_recv_b(ch), k, __chan_recv_b(ch))
    mut r = 0 - 1
}
fn main() (r: i64) {
    let ch = __chan_create(4)
    let w = __coro_create(worker, ch, 3)
    println(__coro_resume(w))
    let s = __chan_send(ch, 5)
    println(__coro_resume(w))
    let t = __chan_send(ch, 7)
    println(__coro_resume(w))
    let u = __chan_send(ch, 8)
    println(__coro_resume(w))
    println(__coro_resume(w))
    println(__coro_done(w))
    mut r = 0
}' \
    "0 354 0 738 -1 1"

# A coroutine costs a frame on the heap and no stack: many of them can
# wait at the same time.
dfvm_native_test "dfvm_coro_many" \
    'coro counter(k: i64) (r: i64) { yield k; yield k * 2; mut r = k * 3 }
fn main() (r: i64) {
    let n = 20000
    let arr = __malloc(n * 8)
    let i = 0
    while i < n {
        __mem_store(arr + i * 8, __coro_create(counter, i))
        mut i = i + 1
    }
    let sum = 0
    let round = 0
    while round < 3 {
        mut i = 0
        while i < n {
            mut sum = sum + __coro_resume(__mem_load(arr + i * 8))
            mut i = i + 1
        }
        mut round = round + 1
    }
    println(sum)
    println(__coro_done(__mem_load(arr + 8 * (n - 1))))
    mut r = 0
}' \
    "1199940000 1"

# coro_create gives 0 for a function that is not a coroutine, and the
# coroutine builtins take 0 as one that has finished.
dfvm_object_test "obj_coro_create_of_a_function" \
    '.func @plain
    param n: i64
    ret r: i64
    push_local n
    ret
.endfunc
.func @main
    local s: i64
    push_fn_name @plain
    push_i64 1
    call_builtin coro_create 2
    pop_local s
    push_local s
    call_builtin println_i64 1
    pop
    push_local s
    call_builtin coro_resume 1
    call_builtin println_i64 1
    pop
    push_local s
    call_builtin coro_done 1
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "0 0 1" 0

# A coroutine is made with coro_create and run with coro_resume, never
# called; and it has no stack for alloca.
dfvm_asm_error_test "coro_err_called" \
    '.coro @gen
    push_i64 1
    yield
    push_i64 0
    coro_ret
.endfunc
.func @main
    call @gen 0
    ret
.endfunc' \
    ":8: error: a coroutine is not called: coro_create makes one and coro_resume runs it" \
    --object

dfvm_asm_error_test "coro_err_alloca" \
    '.coro @gen
    push_i64 16
    call_builtin alloca 1
    yield
    push_i64 0
    coro_ret
.endfunc' \
    ":3: error: alloca cannot be used in a coroutine" \
    --object

# __alloca gives memory on the stack of the function, at an address that
# 16 divides; a second call gives other memory, and a function call in
# between leaves both alone.
dfvm_native_test "dfvm_alloca_two_buffers" \
    'fn add3(a: i64, b: i64, c: i64) (r: i64) { mut r = a + b + c }
fn two(n: i64) (r: i64) {
    let a: i64 = 0
    let b: i64 = 0
    let s: i64 = 0
    mut a = __alloca(64)
    mut b = __alloca(24)
    __mem_store(a, n)
    __mem_store(b, n + 1)
    __byte_store(a, 63, 7)
    __byte_store(b, 23, 9)
    mut s = add3(__mem_load(a), __mem_load(b), __byte_load(a, 63) + __byte_load(b, 23))
    if a == b { mut s = 0 - 1 }
    if ((a | b) & 15) != 0 { mut s = 0 - 2 }
    mut r = s
}
fn main() (r: i64) { println(two(100)) println(two(200)) mut r = 0 }' \
    "217 417"

# yield outside of a coroutine has nobody to hand its value to.
dfvm_object_test "obj_yield_outside_coroutine" \
    '.func @main
    push_i64 1
    yield
    push_i64 7
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "7" 0

# In a function (.func, not .coro) yield drops its value and coro_ret
# returns like ret.
dfvm_object_test "obj_coroutine_called_as_function" \
    '.func @gen
    ret r: i64
    push_i64 5
    yield
    push_i64 9
    coro_ret
.endfunc
.func @main
    call @gen 0
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "9" 0

# A coroutine made in one object file and resumed in another: each file
# has its own copy of the runtime and its own data.
TOTAL=$((TOTAL + 1))
cat > "$TMPDIR/obj_coro_main.dfasm" <<'DFASM'
.global @base: i64 = 1000
.func @main
    ret r: i64
    local s: i64
    push_i64 5
    call @make 1
    pop_local s
    push_local s
    call_builtin coro_resume 1
    push_global @base
    i64.add
    call_builtin println_i64 1
    pop
    push_local s
    call_builtin coro_resume 1
    push_global @base
    i64.add
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc
DFASM
cat > "$TMPDIR/obj_coro_lib.dfasm" <<'DFASM'
.global @step: i64 = 10
.coro @gen
    param n: i64
    ret r: i64
    push_local n
    push_global @step
    i64.add
    yield
    push_local n
    push_global @step
    i64.mul
    yield
    push_i64 0
    coro_ret
.endfunc
.func @make
    param n: i64
    ret r: i64
    push_fn_name @gen
    push_local n
    call_builtin coro_create 2
    ret
.endfunc
DFASM
object_run_check "obj_two_files_with_coroutines" "1015 1050" 0 \
    "$TMPDIR/obj_coro_main.dfasm" "$TMPDIR/obj_coro_lib.dfasm" --

fi

echo "--- Floats ---"

# A float is the 64 bits of a double.  In machine code the float builtins
# are instructions of the processor; the interpreter in parser.al computes
# the same bits with whole numbers (parser.al, "Floats of the
# interpreter").  Each program runs in both.
dfvm_test "dfvm_float_builtins" \
    'fn main() (r: i64) {
    let x: f64 = 3.14
    let y: f64 = 2.86
    println(__f2i(__fadd(x, y)))
    println(__f2i(__fsub(10.0, 3.0)))
    println(__f2i(__fmul(__i2f(6), 1.5)))
    println(__f2i(__fdiv(20.0, 4.0)))
    println(__f2i(__fmul(0.125, 1000.0)))
    println(__f2i(__fsub(0.0, 7.9)))
    __fprint(42.75)
    mut r = 0
}' \
    "6 7 9 5 125 -7 42"

# + - * / with a float on one side are float operations, and < > <= >=
# compare floats, negative ones too.  A parameter declared f64 and a
# local that starts with a float are floats.
dfvm_test "dfvm_float_operators" \
    'fn area(w: f64, h: f64) (r: f64) { mut r = w * h }
fn less(a: f64, b: f64) (r: i64) { if a < b { mut r = 1 } else { mut r = 0 } }
fn main() (r: i64) {
    let x: f64 = 42.75
    let y: f64 = 1.5
    println(__f2i(x * y))
    println(__f2i(x / y))
    println(__f2i(x - y))
    println(__f2i(y - x))
    println(__f2i(x + y + 0.25))
    let z = x * y
    println(__f2i(z * 2.0))
    println(__f2i(area(3.5, 4.0)))
    let a = 0.0 - 1.0
    let b = 0.0 - 2.0
    println(less(a, b))
    println(less(b, a))
    if b <= a { println(1) } else { println(0) }
    if b >= a { println(1) } else { println(0) }
    if x > y { println(1) } else { println(0) }
    let n = 7
    println(n * 3)
    mut r = 0
}' \
    "64 28 41 -41 44 128 14 0 1 1 0 1 21"

# The bits of results that need care: rounding to nearest even, results
# below the smallest normal double (also halfway between two of them),
# infinity, -0, a whole number that a double cannot hold, the square
# root, and f32 arithmetic.  The expected numbers are Python's.
dfvm_test "dfvm_float_ieee_bits" \
    'fn main() (r: i64) {
    let ys: [f64] = make([f64], 2)
    let fs: [f32] = make([f32], 2)
    let x: f64 = 0.1
    let y: f64 = 0.2
    mut ys[0] = x + y
    println(__mem_load(ys.ptr))
    mut ys[0] = 1.0 / 3.0
    println(__mem_load(ys.ptr))
    mut ys[0] = __fsqrt(2.0)
    println(__mem_load(ys.ptr))
    __mem_store(ys.ptr + 8, 9214871658872686752)
    let big: f64 = ys[1]
    mut ys[0] = big * 10.0
    println(__mem_load(ys.ptr))
    __mem_store(ys.ptr + 8, 1)
    let tiny: f64 = ys[1]
    mut ys[0] = tiny / 2.0
    println(__mem_load(ys.ptr))
    mut ys[0] = tiny * 1.5
    println(__mem_load(ys.ptr))
    mut ys[0] = 0.0 * (0.0 - 1.0)
    println(__mem_load(ys.ptr))
    mut ys[0] = __i2f((1 << 53) + 1)
    println(__mem_load(ys.ptr))
    mut ys[0] = 1.0000000000000002 - 1.0
    println(__mem_load(ys.ptr))
    mut ys[0] = __fsqrt(tiny)
    println(__mem_load(ys.ptr))
    println(__f2i(0.0 - 7.9))
    println(__f2i(1000000000000000000.0))
    __mem_store(ys.ptr + 8, (1 << 63) | (1 << 52))
    let m: f64 = ys[1]
    mut ys[0] = m / 3.0
    println(__mem_load(ys.ptr))
    let p: f32 = 0.1
    let q: f32 = 3.0
    mut fs[0] = p * q + p
    println(__mem_load(fs.ptr) & 4294967295)
    mut r = 0
}' \
    "4599075939470750516 4599676419421066581 4609047870845172685 9218868437227405312 0 2 -9223372036854775808 4845873199050653696 4372995238176751616 2188749418902061056 -7 1000000000000000000 -9221870836978985643 1053609165"

# The float of a literal is made at run time from its digits (make_f64),
# fprint writes the whole part, fsqrt is the square root, and the float
# memory builtins work in the memory of alloc.
dfvm_asm_test "dfvm_make_f64_fsqrt_mem" \
    '.func @main
    local p: i64
    push_i64 3
    push_i64 25
    push_i64 2
    call_builtin make_f64 3
    push_i64 100
    call_builtin i2f 1
    call_builtin fmul 2
    call_builtin f2i 1
    call_builtin println_i64 1
    pop
    push_i64 42
    push_i64 75
    push_i64 2
    call_builtin make_f64 3
    call_builtin fprint 1
    pop
    push_i64 2
    call_builtin i2f 1
    call_builtin fsqrt 1
    call_builtin println_i64 1
    pop
    push_i64 8
    call_builtin alloc 1
    pop_local p
    push_local p
    push_i64 0
    push_i64 1
    push_i64 1
    call_builtin make_f64 3
    call_builtin mem_store_f32 2
    pop
    push_local p
    call_builtin mem_load_f32 1
    call_builtin println_i64 1
    pop
    push_local p
    push_i64 2
    i64.add
    call_builtin mem_load_bf16 1
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "325 42 4609047870845172685 4591870180174331904 4591842032569286656"

if [ "${DFVM_NATIVE:-1}" = "0" ]; then
    echo "(left out: DFVM_NATIVE=0)"
else

# The float of a literal is made at run time from its digits.
dfvm_object_test "obj_make_f64" \
    '.func @main
    push_i64 3
    push_i64 25
    push_i64 2
    call_builtin make_f64 3
    push_i64 100
    call_builtin i2f 1
    call_builtin fmul 2
    call_builtin f2i 1
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc' \
    "325" 0

fi

echo "--- Threads and atomic memory (native code only) ---"

# Threads run at the same time on several processors.  The interpreter
# has no threads, so these programs run as machine code only: in object
# files, from memory and as executable files.
if [ "${DFVM_NATIVE:-1}" = "0" ]; then
    echo "(left out: DFVM_NATIVE=0)"
else

dfvm_native_test "dfvm_threads_atomic_add" \
    '// Threads: four threads add to one counter with atomic_add.
fn worker(p: i64) (r: i64)
{
    let i: i64 = 0
    let x: i64 = 0
    mut i = 0
    while i < 100000 {
        mut x = __atomic_add(p, 1)
        mut i = i + 1
    }
    mut x = __atomic_add(p + 8, 1)
    mut x = __thread_wake(p + 8, 1)
    mut r = 0
}

fn main() (r: i64)
{
    let p: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    mut p = __malloc(4096)
    if __cpu_count() > 0 {
        println(1)
    }
    mut i = 0
    while i < 4 {
        mut n = __thread_spawn(worker, p)
        if n != 1 {
            println(n)
        }
        mut i = i + 1
    }
    while __atomic_load(p + 8) < 4 {
        mut n = __atomic_load(p + 8)
        mut n = __thread_wait(p + 8, n)
    }
    println(__atomic_load(p))
    println(__atomic_cas(p, 400000, 7))
    println(__atomic_cas(p, 400000, 9))
    println(__atomic_swap(p, 5))
    __atomic_store(p, 11)
    println(__atomic_load(p))
    mut n = __fence()
    mut n = __thread_yield()
    mut r = 0
}' \
    "1 400000 400000 7 7 11"

dfvm_native_test "dfvm_threads_reused" \
    '// Threads: 1000 jobs one after another reuse the idle thread.
fn job(p: i64) (r: i64)
{
    let x: i64 = 0
    mut x = __atomic_add(p, 1)
    __atomic_store(p + 8, 1)
    mut x = __thread_wake(p + 8, 1)
    mut r = 0
}

fn main() (r: i64)
{
    let p: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    mut p = __malloc(4096)
    mut i = 0
    while i < 1000 {
        __atomic_store(p + 8, 0)
        mut n = __thread_spawn(job, p)
        while __atomic_load(p + 8) == 0 {
            mut n = __thread_wait(p + 8, 0)
        }
        mut i = i + 1
    }
    println(__atomic_load(p))
    mut r = 0
}' \
    "1000"

# A closure that took a variable over runs on a thread: __thread_spawn
# takes any function value.
dfvm_native_test "dfvm_threads_closure" \
    'fn main() (r: i64) {
    let p: i64 = 0
    let n: i64 = 0
    mut p = __malloc(4096)
    let k = 40
    let f = |q: i64| __atomic_add(q, k + 2)
    mut n = __thread_spawn(f, p)
    while __atomic_load(p) == 0 {
        mut n = __thread_yield()
    }
    println(__atomic_load(p))
    mut r = 0
}' \
    "42"

# Atomic memory without threads.  Nobody waits on p, and thread_wait
# returns at once because p does not hold 2.
dfvm_native_test "dfvm_atomic_builtins" \
    'fn main() (r: i64) {
    let p: i64 = 0
    let n: i64 = 0
    mut p = __malloc(4096)
    println(__atomic_add(p, 5))
    println(__atomic_add(p, 0 - 2))
    println(__atomic_load(p))
    println(__atomic_swap(p, 9))
    println(__atomic_cas(p, 8, 1))
    println(__atomic_cas(p, 9, 1))
    println(__atomic_load(p))
    mut n = __thread_wake(p, 1)
    mut n = __thread_wait(p, 2)
    println(__cpu_count() >= 1)
    mut r = 0
}' \
    "0 5 3 3 9 9 1 true"

# The parallel loop: every number of 0 .. n in exactly one part, as many
# parts as workers, and __par_set_workers.
dfvm_native_test "dfvm_par_for" \
    '// par_for: sum of squares 0..n-1 in parts, each part adds its sum to one
// atomic total; every element of an array is written by one part.
fn part(s: i64, e: i64, ctx: i64) (r: i64)
{
    let i: i64 = 0
    let sum: i64 = 0
    let x: i64 = 0
    mut i = s
    mut sum = 0
    while i < e {
        mut sum = sum + i * i
        __mem_store(__mem_load(ctx + 8) + i * 8, i + 1)
        mut i = i + 1
    }
    mut x = __atomic_add(ctx, sum)
    mut x = __atomic_add(ctx + 16, 1)
    mut r = 0
}

fn main() (r: i64)
{
    let ctx: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let bad: i64 = 0
    let x: i64 = 0
    mut ctx = __malloc(4096)
    mut n = 100000
    __mem_store(ctx + 8, __malloc(n * 8))
    mut x = __par_for(n, part, ctx)
    println(__atomic_load(ctx))
    mut i = 0
    mut bad = 0
    while i < n {
        if __mem_load(__mem_load(ctx + 8) + i * 8) != i + 1 {
            mut bad = bad + 1
        }
        mut i = i + 1
    }
    println(bad)
    if __atomic_load(ctx + 16) == __par_workers() { println(1) } else { println(__atomic_load(ctx + 16)) }
    mut x = __par_set_workers(3)
    __atomic_store(ctx, 0)
    __atomic_store(ctx + 16, 0)
    mut x = __par_for(10, part, ctx)
    println(__atomic_load(ctx))
    println(__atomic_load(ctx + 16))
    mut x = __par_set_workers(1)
    mut x = __par_for(10, part, ctx)
    println(__atomic_load(ctx + 16))
    mut x = __par_set_workers(0)
    mut x = __par_for(0, part, ctx)
    println(__atomic_load(ctx + 16))
    mut r = 0
}' \
    "333328333350000 0 1 285 3 4 4"

# Many parallel loops one after the other, and some with a pause in
# between that is longer than the time an idle thread waits before it
# sleeps: every part must run once, whether its thread was looking for
# work or asleep.
dfvm_native_test "dfvm_par_for_back_to_back" \
    'fn part(s: i64, e: i64, ctx: i64) (r: i64)
{
    let x: i64 = 0
    mut x = __atomic_add(ctx, e - s)
    mut x = __atomic_add(ctx + 8, 1)
    mut r = 0
}

fn main() (r: i64)
{
    let ctx: i64 = 0
    let k: i64 = 0
    let j: i64 = 0
    let x: i64 = 0
    let calls: i64 = 0
    mut ctx = __malloc(4096)
    mut x = __par_set_workers(4)
    mut k = 0
    while k < 3000 {
        mut x = __par_for(1000, part, ctx)
        mut k = k + 1
    }
    println(__atomic_load(ctx))
    println(__atomic_load(ctx + 8))
    mut k = 0
    while k < 5 {
        mut j = 0
        while j < 3000000 {
            mut j = j + 1
        }
        mut x = __par_for(7, part, ctx)
        mut k = k + 1
    }
    println(__atomic_load(ctx))
    println(__atomic_load(ctx + 8))
    mut r = 0
}' \
    "3000000 12000 3000035 12020"

dfvm_native_test "dfvm_par_for_closures_println" \
    '// Closures made on several threads at once, and println from threads.
fn part(s: i64, e: i64, ctx: i64) (r: i64)
{
    let i: i64 = 0
    let x: i64 = 0
    mut i = s
    while i < e {
        let k = i
        let f = |a: i64| a + k
        mut x = __atomic_add(ctx, f(1))
        mut i = i + 1
    }
    println(77)
    mut r = 0
}

fn main() (r: i64)
{
    let ctx: i64 = 0
    let x: i64 = 0
    mut ctx = __malloc(4096)
    mut x = __par_set_workers(4)
    mut x = __par_for(20000, part, ctx)
    println(__atomic_load(ctx))
    mut r = 0
}' \
    "77 77 77 77 200010000"

# Vector kernels on several threads: par_for splits the 64 rows of a
# matrix of floats, and every part takes the dot products of its rows with
# a vector.  The program has the data of the runtime (rt_data) and, on
# x86-64 with --simd=auto, the word of the processor check behind it; the
# threads may ask the processor at the same time.  Every result must equal
# the one main computes afterwards on its own, and the global and the
# string must stay as they were.
dfvm_native_test "dfvm_par_for_vec_kernels" \
    'let G: i64 = 0
fn part(s: i64, e: i64, ctx: i64) (r: i64)
{
    let i: i64 = 0
    let m: i64 = 0
    let x: i64 = 0
    let out: i64 = 0
    let d: f64 = 0.0
    mut m = __mem_load(ctx)
    mut x = __mem_load(ctx + 8)
    mut out = __mem_load(ctx + 16)
    mut i = s
    while i < e {
        mut d = __vec_dot_f32(m + i * 400, x, 100)
        __mem_store_f32(out + i * 4, d)
        mut i = i + 1
    }
    mut r = 0
}

fn main() (r: i64)
{
    let ctx: i64 = 0
    let m: i64 = 0
    let x: i64 = 0
    let out: i64 = 0
    let i: i64 = 0
    let bad: i64 = 0
    let n: i64 = 0
    let a: f64 = 0.0
    let b: f64 = 0.0
    mut G = 4242
    mut ctx = __malloc(64)
    mut m = __malloc(64 * 400)
    mut x = __malloc(400)
    mut out = __malloc(256)
    mut i = 0
    while i < 6400 {
        __mem_store_f32(m + i * 4, (i * 37) % 101 - 50)
        mut i = i + 1
    }
    mut i = 0
    while i < 100 {
        __mem_store_f32(x + i * 4, (i % 7) - 3)
        mut i = i + 1
    }
    __mem_store(ctx, m)
    __mem_store(ctx + 8, x)
    __mem_store(ctx + 16, out)
    mut n = __par_set_workers(4)
    mut n = __par_for(64, part, ctx)
    mut bad = 0
    mut i = 0
    while i < 64 {
        mut a = __mem_load_f32(out + i * 4)
        mut b = __vec_dot_f32(m + i * 400, x, 100)
        if a != b {
            mut bad = bad + 1
        }
        mut i = i + 1
    }
    println(bad)
    println(__f2i(__vec_sum_f32(out, 64)))
    __print_str_ln("rows")
    println(G)
    mut r = 0
}' \
    "0 -47 rows 4242"

dfvm_compile_error_test "dfvm_err_atomic_add_arguments" \
    'fn main() (r: i64) { println(__atomic_add(8)) mut r = 0 }' \
    "wrong number of arguments"

# Channels across threads: a producer thread sends 100000 values through
# a channel of 64 and closes it; main waits with chan_wait_recv until the
# close.  A send after the close fails (-1).
dfvm_native_test "dfvm_chan_threads_close" \
    '// Channels across threads: a producer thread sends 1 .. 100000 into a
// channel of 64 values and closes it; main receives with chan_wait_recv
// until the close.
fn producer(c: i64) (r: i64)
{
    let i: i64 = 1
    let k: i64 = 0
    while i <= 100000 {
        mut k = __chan_send(c, i)
        if k == 1 {
            mut i = i + 1
        } else {
            mut k = __thread_yield()
        }
    }
    mut k = __chan_close(c)
    mut r = 0
}

fn main() (r: i64)
{
    let c = __chan_create(64)
    let sum: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    mut k = __thread_spawn(producer, c)
    while __chan_wait_recv(c) == 1 {
        mut sum = sum + __chan_recv(c)
        mut n = n + 1
    }
    println(n)
    println(sum)
    println(__chan_can_recv(c))
    println(__chan_send(c, 5))
    println(__chan_wait_recv(c))
    mut r = 0
}' \
    "100000 5000050000 0 -1 0"

# Four threads send into one small channel at once: every value arrives
# exactly once, and the last sender closes the channel.
dfvm_native_test "dfvm_chan_four_senders" \
    '// Four producer threads, one consumer: every value arrives once.
fn producer(c: i64) (r: i64)
{
    let i: i64 = 1
    let k: i64 = 0
    let d: i64 = 0
    mut d = __mem_load(c + 8)
    mut c = __mem_load(c)
    while i <= 50000 {
        mut k = __chan_send(c, i)
        if k == 1 {
            mut i = i + 1
        } else {
            mut k = __thread_yield()
        }
    }
    mut k = __atomic_add(d, 1)
    if k == 3 {
        mut k = __chan_close(c)
    }
    mut r = 0
}

fn main() (r: i64)
{
    let c = __chan_create(16)
    let args = __malloc(64)
    let sum: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    let i: i64 = 0
    __mem_store(args, c)
    __mem_store(args + 8, args + 16)
    while i < 4 {
        mut k = __thread_spawn(producer, args)
        mut i = i + 1
    }
    while __chan_wait_recv(c) == 1 {
        mut sum = sum + __chan_recv(c)
        mut n = n + 1
    }
    println(n)
    println(sum)
    println(__chan_can_recv(c))
    mut r = 0
}' \
    "200000 5000100000 0"

# Close in coroutines: chan_wait_recv ends at the close, chan_recv_b on a
# closed, empty channel gives 0, and chan_can_recv tells the three states.
dfvm_native_test "dfvm_chan_close_coroutines" \
    '// Close in coroutines: the producer closes the channel, the consumer
// stops at the close with chan_wait_recv; chan_recv_b on a closed and
// empty channel gives 0 instead of waiting.
coro producer(ch: i64) (r: i64) {
    let i = 1
    while i <= 6 {
        let s = __chan_send_b(ch, i * i)
        mut i = i + 1
    }
    let k = __chan_close(ch)
    let s = __chan_send_b(ch, 1)
    println(s)
}
coro consumer(ch: i64) (r: i64) {
    let n = 0
    while __chan_wait_recv(ch) == 1 {
        let v = __chan_recv_b(ch)
        println(v)
        mut n = n + 1
    }
    println(n)
    println(__chan_recv_b(ch))
}
fn main() (r: i64) {
    let ch = __chan_create(2)
    let q = __sched_create()
    let c = __coro_create(consumer, ch)
    let p = __coro_create(producer, ch)
    __sched_spawn(q, c)
    __sched_spawn(q, p)
    __sched_run(q)
    println(__coro_done(c) + __coro_done(p))
    println(__chan_can_recv(ch))
    let e = __chan_create(1)
    println(__chan_can_recv(e))
    println(__chan_send(e, 9))
    println(__chan_send(e, 8))
    println(__chan_can_recv(e))
    let k = __chan_close(e)
    println(__chan_can_recv(e))
    println(__chan_recv(e))
    println(__chan_can_recv(e))
    mut r = 0
}' \
    "1 4 9 16 -1 25 36 6 0 2 0 -1 1 0 1 1 9 0"

# chan_free gives the memory of a channel back: the next channel of the
# same size takes it again, so 100000 channels made and freed one after
# the other take the memory of one.  The web runs it too.
dfvm_native_test "dfvm_chan_free" \
    'fn main() (r: i64) {
    let c: chan<i64> = __chan_create(4)
    let first = i64(c)
    println(__chan_send(c, 7))
    __chan_close(c)
    println(__chan_free(c))
    let same = 0
    for i in 0..100000 {
        let d: chan<i64> = __chan_create(4)
        if i64(d) == first { mut same += 1 }
        __chan_send(d, i)
        __chan_close(d)
        __chan_free(d)
    }
    println(same)
    println(__chan_free(0))
    mut r = 0
}' \
    "1 0 100000 0"

# chan_free gives -1 and keeps the channel while a thread waits on it (the
# word +56 of a channel counts the threads in chan_wait_recv).
dfvm_native_test "dfvm_chan_free_waiting" \
    'fn wait_on(p: i64) (r: i64) {
    let k = __chan_wait_recv(__mem_load(p))
    __atomic_store(p + 8, 1)
    mut r = 0
}
fn main() (r: i64) {
    let e: chan<i64> = __chan_create(1)
    let p = __malloc(16)
    __mem_store(p, i64(e))
    __thread_spawn(wait_on, p)
    while __atomic_load(i64(e) + 56) == 0 { __thread_yield() }
    println(__chan_free(e))
    __chan_send(e, 5)
    while __atomic_load(p + 8) == 0 { __thread_yield() }
    println(__chan_recv(e))
    __chan_close(e)
    println(__chan_free(e))
    mut r = 0
}' \
    "-1 5 0"

dfvm_compile_error_test "dfvm_err_chan_free_arguments" \
    'fn main() (r: i64) { println(__chan_free()) mut r = 0 }' \
    "wrong number of arguments"

dfvm_compile_error_test "dfvm_err_chan_close_arguments" \
    'fn main() (r: i64) { println(__chan_close()) mut r = 0 }' \
    "wrong number of arguments"

# The scheduler on one worker per processor: 1000 coroutines pass a token
# around a ring of channels 20 times.  A coroutine that waits for a
# channel sleeps on the channel's list until a value or the close comes.
dfvm_native_test "dfvm_sched_workers_ring" \
    '// The scheduler on several workers: 1000 coroutines pass a token around
// a ring of channels 20 times; the last one counts.
coro node(cin: i64, cout: i64) (r: i64) {
    let k = 0
    while __chan_wait_recv(cin) == 1 {
        let v = __chan_recv_b(cin)
        let s = __chan_send_b(cout, v + 1)
    }
    let c = __chan_close(cout)
}
coro first(cin: i64, cout: i64, rounds: i64) (r: i64) {
    let i = 0
    let v = 0
    while i < rounds {
        let s = __chan_send_b(cout, v)
        mut v = __chan_recv_b(cin)
        mut i = i + 1
    }
    let c = __chan_close(cout)
    println(v)
}
fn main() (r: i64) {
    let n = 1000
    let q = __sched_create()
    let w = __sched_set_workers(q, 0)
    let c0 = __chan_create(1)
    let prev = c0
    let i = 1
    while i < n {
        let nc = __chan_create(1)
        __sched_spawn(q, __coro_create(node, prev, nc))
        mut prev = nc
        mut i = i + 1
    }
    __sched_spawn(q, __coro_create(first, prev, c0, 20))
    __sched_run(q)
    println(1)
    mut r = 0
}' \
    "19980 1"

# 64 coroutines that compute, yield and send on all workers.
dfvm_native_test "dfvm_sched_workers_heavy" \
    '// Heavy coroutines on all workers: 64 coroutines each compute, yield
// now and then, and send the result to one channel; main sums.
coro work(k: i64, out: i64) (r: i64) {
    let i = 0
    let acc = k
    while i < 200000 {
        mut acc = (acc * 1103515245 + 12345) % 2147483648
        if i % 50000 == 0 {
            yield 0
        }
        mut i = i + 1
    }
    let s = __chan_send_b(out, acc % 1000)
}
fn main(args: [string]) (r: i64) {
    let q = __sched_create()
    let out = __chan_create(64)
    let sum = 0
    let k = 0
    if args.len == 1 {
        let w = __sched_set_workers(q, 0)
    }
    while k < 64 {
        __sched_spawn(q, __coro_create(work, k, out))
        mut k = k + 1
    }
    __sched_run(q)
    while __chan_can_recv(out) == 1 {
        mut sum = sum + __chan_recv(out)
    }
    println(sum)
    mut r = 0
}' \
    "33128"

dfvm_compile_error_test "dfvm_err_sched_set_workers_arguments" \
    'fn main() (r: i64) { let q = __sched_create() println(__sched_set_workers(q)) mut r = 0 }' \
    "wrong number of arguments"

fi

echo "--- DFVM object file errors ---"

dfvm_asm_error_test "obj_err_make_f64_arguments" \
    '.func @main
    push_i64 1
    push_i64 2
    call_builtin make_f64 2
    ret
.endfunc' \
    ":4: error: this builtin takes 3 arguments" \
    --object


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
    call_builtin unknown 2
    ret
.endfunc' \
    ":4: error: this builtin is not supported in object files yet" \
    --object

dfvm_asm_error_test "obj_err_coro_create_without_function" \
    '.func @main
    call_builtin coro_create 0
    ret
.endfunc' \
    ":2: error: coro_create takes the function of the coroutine and its arguments" \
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

echo "--- Crash reports ---"

# crash_check NAME HOW EXPECTED_STDERR EXPECTED_STATUS LIKE COMMAND...
# Runs COMMAND, a program that crashes, and checks what it prints on the
# standard error and its exit status.  HOW names the form of the program
# in a failure.  With LIKE 1 the line of the first place, the address
# after "address " and the counts before " times" are left out of the
# comparison (they depend on the machine and its stack), the calls are
# taken as one line, and "trap" (aarch64) and "illegal instruction"
# (x86-64) count as the same.
crash_check() {
    local name="$1" how="$2" expected="$3" status="$4" like="$5"
    shift 5
    within 20 "$@" > "$TMPDIR/${name}.out" 2> "$TMPDIR/${name}.raw"
    local rc=$?
    local got want
    # The program ends by the signal: the shell (its line about the
    # signal goes where the standard error of within goes) and qemu say
    # so as well.
    grep -v -E -e '^qemu: uncaught target signal' \
        -e ': line [0-9]+: +[0-9]+ (Segmentation fault|Bus error|Illegal instruction|Trace/breakpoint trap|Trace/BPT trap|Floating point exception)' \
        "$TMPDIR/${name}.raw" > "$TMPDIR/${name}.err"
    if [ "$like" = "1" ]; then
        got=$(sed -E -e '1s/^([^ ]*):[0-9]+: /\1:LINE: /' -e 's/address 0x[0-9a-f]+/address ADDR/' \
            -e 's/[0-9]+ times/N times/' -e 's/(trap|illegal instruction) in/stop in/' \
            "$TMPDIR/${name}.err" | sed -e ':a' -e 'N' -e '$!ba' -e 's/,\n    /, /g')
        if [ "$rc" = "132" ] || [ "$rc" = "133" ]; then rc=STOP; fi
    else
        got=$(cat "$TMPDIR/${name}.err")
    fi
    want=$(printf '%s\n' "$expected")
    if [ "$rc" != "$status" ] || [ "$got" != "$want" ]; then
        echo "FAIL: $name - $how: expected status $status and on the standard error:"
        printf '%s\n' "$want"
        echo "got status $rc and:"
        printf '%s\n' "$got"
        return 1
    fi
    return 0
}

# crash_test NAME SOURCE EXPECTED_STDERR EXPECTED_STATUS [LIKE]
# SOURCE, alang or (when it starts with ".") DFVM assembly, crashes: the
# handler that the assembler puts into a program with main must print
# EXPECTED_STDERR (the place, what happened, the calls) and end it with
# EXPECTED_STATUS, as an executable file (--exec), from an object file,
# from memory (--run) and, with DFVM_CROSS_AARCH64=1, as aarch64 Linux
# code under qemu-aarch64.  The source is NAME.al in TMPDIR, compiled
# from there, so that the report names NAME.al.
crash_test() {
    local name="$1" src="$2" expected="$3" status="$4" like="${5:-0}"
    local asm="$TMPDIR/${name}.dfasm" exe="$TMPDIR/${name}.exe"
    local log="$TMPDIR/${name}.log"
    TOTAL=$((TOTAL + 1))
    case "$src" in
        .*) printf '%s\n' "$src" > "$asm" ;;
        *)
            printf '%s\n' "$src" > "$TMPDIR/${name}.al"
            if ! (cd "$TMPDIR" && within 60 "$COMPILER" "${name}.al" "${name}.dfasm") > "$log" 2>&1; then
                echo "FAIL: $name - the compiler failed"
                cat "$log"
                FAIL=$((FAIL + 1))
                return 1
            fi
            ;;
    esac
    if [ "${DFVM_EXEC:-1}" != "0" ]; then
        if ! "$DFVM_AS" "$asm" "$exe.x" --exec > "$log" 2>&1; then
            echo "FAIL: $name - the DFVM assembler could not write an executable file (--exec)"
            cat "$log"
            FAIL=$((FAIL + 1))
            return 1
        fi
        crash_check "$name" "as an executable file" "$expected" "$status" "$like" "$exe.x" \
            || { FAIL=$((FAIL + 1)); return 1; }
    fi
    if ! "$DFVM_AS" "$asm" "$exe.o" --object > "$log" 2>&1 \
        || ! link_object "$exe" "$exe.o" > "$log" 2>&1; then
        echo "FAIL: $name - could not assemble and link an object file"
        cat "$log"
        FAIL=$((FAIL + 1))
        return 1
    fi
    crash_check "$name" "from an object file" "$expected" "$status" "$like" "$exe" \
        || { FAIL=$((FAIL + 1)); return 1; }
    if [ "${DFVM_RUN:-1}" != "0" ]; then
        crash_check "$name" "from memory (--run)" "$expected" "$status" "$like" "$DFVM_AS" "$asm" --run \
            || { FAIL=$((FAIL + 1)); return 1; }
    fi
    if [ "${DFVM_CROSS_AARCH64:-0}" = "1" ]; then
        if ! "$DFVM_AS" "$asm" "$exe.a64" --exec --target=linux --aarch64 > "$log" 2>&1; then
            echo "FAIL: $name - no aarch64 Linux executable file (--exec)"
            cat "$log"
            FAIL=$((FAIL + 1))
            return 1
        fi
        crash_check "$name" "as aarch64 Linux code" "$expected" "$status" "$like" qemu-aarch64 "$exe.a64" \
            || { FAIL=$((FAIL + 1)); return 1; }
    fi
    echo "PASS: $name"
    PASS=$((PASS + 1))
}

# The .file and .line lines: what they take.
dfvm_asm_error_test "line_err_number" \
    '.func @main
.line seven
    push_i64 0
    ret
.endfunc' \
    ":2: error: expected a number: seven" \
    --exec

dfvm_asm_error_test "line_err_negative" \
    '.line -1
.func @main
    push_i64 0
    ret
.endfunc' \
    ":1: error: a line number is 0 or more"

dfvm_asm_error_test "file_err_quotes" \
    '.file main.al
.func @main
    push_i64 0
    ret
.endfunc' \
    ":1: error: expected a string in double quotes" \
    --exec

dfvm_asm_error_test "file_err_open" \
    '.file "main.al
.func @main
    push_i64 0
    ret
.endfunc' \
    ":1: error: string without closing quote" \
    --exec

dfvm_asm_error_test "file_err_zero_byte" \
    '.file "ma\x00in.al"
.func @main
    push_i64 0
    ret
.endfunc' \
    ":1: error: the name of a file holds no zero byte" \
    --exec

# The bytecode and a WebAssembly module have no line table: the lines
# change nothing there.
dfvm_asm_test "line_bytecode" \
    '.file "a.al"
.line 3
.func @main
.line 4
    push_i64 7
    call_builtin println_i64 1
    pop
.file "b \"x\" \\ c.al"
.line 0
    push_i64 0
    ret
.endfunc' \
    "7"

if [ "${DFVM_NATIVE:-1}" = "0" ] || [ -n "$OBJ_FLAGS" ]; then
    echo "(left out: DFVM_NATIVE=0, or code through the C library, which has no line table)"
else

# A null pointer two calls down, after a closure ran (its .func lies
# inside main's).
crash_test "crash_null" \
'fn read_at(p: i64, i: i64) (r: i64) {
    let q: i64 = p + i * 8
    mut r = __mem_load(q)
}

fn walk(n: i64) (r: i64) {
    let total: i64 = 0
    let i: i64 = 0
    while i < n {
        mut total = total + read_at(0, i)
        mut i = i + 1
    }
    mut r = total
}

fn main() (r: i64) {
    let f = |x: i64| (y: i64) {
        mut y = x + 1
    }
    let v: i64 = f(1)
    mut r = walk(v)
}' \
"crash_null.al:3: segmentation fault in read_at, address 0x0
  called from walk (crash_null.al:10), main (crash_null.al:21)" 139

# In a closure: its name is that of the compiler (__cl_N).
crash_test "crash_closure" \
'fn main() (r: i64) {
    let f = |p: i64| (y: i64) {
        mut y = __mem_load(p + 16)
    }
    mut r = f(0)
}' \
"crash_closure.al:3: segmentation fault in __cl_0, address 0x10
  called from main (crash_closure.al:5)" 139

# Recursion without end: the stack overflows; the handler has a stack of
# its own, and the calls of one place come once with their number.
crash_test "crash_stack_overflow" \
'fn down(n: i64) (r: i64) {
    let pad: i64 = n + 1
    mut r = down(pad) + 1
}

fn main() (r: i64) {
    mut r = down(0)
}' \
"crash_stack_overflow.al:LINE: stack overflow in down, address ADDR
  called from down (crash_stack_overflow.al:3) N times, main (crash_stack_overflow.al:7)" 139 1

# Many calls: the first 20 and the last 4 are named, the lines are broken
# before 79 bytes.
crash_test "crash_many_calls" \
'fn ping(n: i64) (r: i64) {
    if n == 0 {
        mut r = __mem_load(0)
    } else {
        mut r = pong(n - 1) + 1
    }
}

fn pong(n: i64) (r: i64) {
    mut r = ping(n - 1) + 1
}

fn main() (r: i64) {
    mut r = ping(30)
}' \
"crash_many_calls.al:3: segmentation fault in ping, address 0x0
  called from pong (crash_many_calls.al:10), ping (crash_many_calls.al:5),
    pong (crash_many_calls.al:10), ping (crash_many_calls.al:5),
    pong (crash_many_calls.al:10), ping (crash_many_calls.al:5),
    pong (crash_many_calls.al:10), ping (crash_many_calls.al:5),
    pong (crash_many_calls.al:10), ping (crash_many_calls.al:5),
    pong (crash_many_calls.al:10), ping (crash_many_calls.al:5),
    pong (crash_many_calls.al:10), ping (crash_many_calls.al:5),
    pong (crash_many_calls.al:10), ping (crash_many_calls.al:5),
    pong (crash_many_calls.al:10), ping (crash_many_calls.al:5),
    pong (crash_many_calls.al:10), ping (crash_many_calls.al:5),
    ... 7 more calls ..., ping (crash_many_calls.al:5),
    pong (crash_many_calls.al:10), ping (crash_many_calls.al:5),
    main (crash_many_calls.al:14)" 139

# In a coroutine, which runs on the stack of the one that resumes it.
crash_test "crash_coroutine" \
'coro gen(p: i64) (r: i64)
{
    yield 1
    yield __mem_load(p)
}

fn main() (r: i64)
{
    let c = coro_new(gen, 0)
    let a: i64 = coro_resume(c)
    mut r = coro_resume(c) + a
}' \
"crash_coroutine.al:4: segmentation fault in gen, address 0x0
  called from rt.coro_resume, main (crash_coroutine.al:11)" 139

# In another thread: its calls end where the thread started.
crash_test "crash_thread" \
'fn worker(p: i64) (r: i64) {
    mut r = __mem_load(p + 8)
}

fn main() (r: i64) {
    let ok: i64 = __thread_spawn(worker, 0)
    while ok == 1 {
        mut ok = 1
    }
    mut r = ok
}' \
"crash_thread.al:2: segmentation fault in worker, address 0x8
  called from rt.thread_main" 139

# In a routine of the assembler (printing a string that is no string):
# the place is that of the call, and the files and lines are those of the
# .file and .line lines, which the functions keep.
crash_test "crash_in_routine" \
'.file "show.al"
.line 3
.func @show
    param s: i64
    ret r: i64
.line 4
    push_local s
    call_builtin println_str 1
    pop
    push_i64 0
    ret
.endfunc
.file "main.al"
.line 8
.func @main
    ret r: i64
.line 9
    push_i64 8
    call @show 1
    ret
.endfunc' \
"show.al:4: segmentation fault in rt.print_str, address 0x8
  called from show (show.al:4), main (main.al:9)" 139

# A function that ends without ret stops there (brk on aarch64, SIGTRAP;
# ud2 on x86-64, SIGILL).  Line 0 is no line: the place is that of the
# call.
crash_test "crash_no_ret" \
'.file "noret.al"
.line 2
.func @fall
.line 0
    push_i64 1
    pop
.endfunc
.line 6
.func @main
    ret r: i64
.line 7
    call @fall 0
    ret
.endfunc' \
"noret.al:LINE: stop in fall
  called from main (noret.al:7)" STOP 1

# --strip: no table and no handler, the bytes of the code alone; the
# signal ends the program.
TOTAL=$((TOTAL + 1))
if ! "$DFVM_AS" "$TMPDIR/crash_null.dfasm" "$TMPDIR/crash_strip.x" --exec --strip > "$TMPDIR/crash_strip.log" 2>&1; then
    echo "FAIL: crash_strip - the DFVM assembler failed"
    cat "$TMPDIR/crash_strip.log"
    FAIL=$((FAIL + 1))
else
    (within 20 "$TMPDIR/crash_strip.x") > /dev/null 2> "$TMPDIR/crash_strip.err"
    rc=$?
    if [ $rc -ne 139 ] || grep -q 'called from' "$TMPDIR/crash_strip.err"; then
        echo "FAIL: crash_strip - expected status 139 and no report, got $rc and:"
        cat "$TMPDIR/crash_strip.err"
        FAIL=$((FAIL + 1))
    else
        echo "PASS: crash_strip"
        PASS=$((PASS + 1))
    fi
fi

# After the report the program ends by the signal, as it did without the
# handler: a process that waits for it sees SIGSEGV, not a status of 139
# (which a shell shows for both).
if command -v python3 > /dev/null 2>&1; then
    TOTAL=$((TOTAL + 1))
    rc=$(python3 -c 'import subprocess, sys
print(subprocess.run([sys.argv[1]], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=20).returncode)' \
        "$TMPDIR/crash_null.exe" 2>&1)
    if [ "$rc" != "-11" ]; then
        echo "FAIL: crash_signal - expected the end by SIGSEGV (-11), got $rc"
        FAIL=$((FAIL + 1))
    else
        echo "PASS: crash_signal"
        PASS=$((PASS + 1))
    fi
fi

fi

# --strip is not for bytecode
TOTAL=$((TOTAL + 1))
printf '.func @main\n    push_i64 0\n    ret\n.endfunc\n' > "$TMPDIR/strip_bytecode.dfasm"
"$DFVM_AS" "$TMPDIR/strip_bytecode.dfasm" "$TMPDIR/strip_bytecode.dfvm" --bytecode --strip > "$TMPDIR/strip_bytecode.log" 2>&1
rc=$?
if [ $rc -eq 0 ] || [ -e "$TMPDIR/strip_bytecode.dfvm" ] || ! grep -q '^usage: dfvm-as' "$TMPDIR/strip_bytecode.log"; then
    echo "FAIL: strip_err_bytecode - expected the usage and no output, got $rc and:"
    cat "$TMPDIR/strip_bytecode.log"
    FAIL=$((FAIL + 1))
else
    echo "PASS: strip_err_bytecode"
    PASS=$((PASS + 1))
fi

echo "--- Profiles ---"

# profile_test NAME SOURCE STATUS OUT FIRST [KILL]
# SOURCE, alang, built with --exec --profile: the program prints OUT and
# ends with STATUS as it does without --profile, and says on the standard
# error where its time went: "profile: N samples in S s of processor
# time", then FIRST as the first function of "time by function", and
# under "time by line" a line of the source in it.  With KILL the program
# never ends by itself: it gets SIGINT after a second, and must report
# and end with 130.
profile_test() {
    local name="$1" src="$2" status="$3" out="$4" first="$5" kill="${6:-}"
    local asm="$TMPDIR/${name}.dfasm" exe="$TMPDIR/${name}.exe"
    local log="$TMPDIR/${name}.log"
    local rc got
    TOTAL=$((TOTAL + 1))
    if [ "${DFVM_EXEC:-1}" = "0" ]; then
        echo "SKIP: $name (no executable files here)"
        TOTAL=$((TOTAL - 1))
        return 0
    fi
    printf '%s\n' "$src" > "$TMPDIR/${name}.al"
    if ! (cd "$TMPDIR" && within 60 "$COMPILER" "${name}.al" "${name}.dfasm") > "$log" 2>&1 \
        || ! "$DFVM_AS" "$asm" "$exe" --exec --profile >> "$log" 2>&1; then
        echo "FAIL: $name - no program with --profile"
        cat "$log"
        FAIL=$((FAIL + 1))
        return 1
    fi
    if [ -n "$kill" ]; then
        "$exe" > "$TMPDIR/${name}.out" 2> "$TMPDIR/${name}.err" &
        local pid=$!
        sleep 1
        kill -INT "$pid" 2> /dev/null
        wait "$pid"
        rc=$?
    else
        within 60 "$exe" > "$TMPDIR/${name}.out" 2> "$TMPDIR/${name}.err"
        rc=$?
    fi
    got=$(cat "$TMPDIR/${name}.out")
    if [ "$rc" != "$status" ] || [ "$got" != "$out" ]; then
        echo "FAIL: $name - expected status $status and '$out', got status $rc and '$got'"
        head -5 "$TMPDIR/${name}.err"
        FAIL=$((FAIL + 1))
        return 1
    fi
    if ! sed -n 1p "$TMPDIR/${name}.err" | grep -q -E '^profile: [0-9]+ samples in [0-9]+\.[0-9][0-9] s of processor time$' \
        || [ "$(sed -n 2p "$TMPDIR/${name}.err")" != "  time by function" ] \
        || ! sed -n 3p "$TMPDIR/${name}.err" | grep -q -E "^    *([5-9][0-9]|100)\.[0-9]%  $first\$" \
        || ! grep -q -x "  time by line" "$TMPDIR/${name}.err" \
        || ! grep -q -E "^ +[0-9]+\.[0-9]%  ${name}\.al:[0-9]+ in $first\$" "$TMPDIR/${name}.err"; then
        echo "FAIL: $name - the report of the profile:"
        head -12 "$TMPDIR/${name}.err"
        FAIL=$((FAIL + 1))
        return 1
    fi
    echo "PASS: $name"
    PASS=$((PASS + 1))
}

# Most of the time in one function of two; main returns its status.
profile_test "profile_two_functions" \
'fn spin(n: i64) (r: i64) {
    let s: i64 = 0
    for i in 0..n {
        mut s = s + (i ^ (i >> 3))
    }
    mut r = s
}

fn cold(n: i64) (r: i64) {
    let s: i64 = 0
    for i in 0..n {
        mut s = s + i * 3
    }
    mut r = s
}

fn main() (r: i64) {
    let a = spin(1800000000)
    let b = cold(200000000)
    println((a + b) % 1000)
    mut r = 3
}' 3 "528" "spin"

# --profile=instructions: a third part, the samples by their instruction
# (the function, the offset in its code, the line).
TOTAL=$((TOTAL + 1))
if [ "${DFVM_EXEC:-1}" = "0" ]; then
    TOTAL=$((TOTAL - 1))
elif "$DFVM_AS" "$TMPDIR/profile_two_functions.dfasm" "$TMPDIR/profile_ins.exe" --exec --profile=instructions > "$TMPDIR/profile_ins.log" 2>&1 \
    && within 60 "$TMPDIR/profile_ins.exe" > "$TMPDIR/profile_ins.out" 2> "$TMPDIR/profile_ins.err"; [ $? -eq 3 ] \
    && grep -q -x "  time by instruction" "$TMPDIR/profile_ins.err" \
    && sed -n '/^  time by instruction$/,$p' "$TMPDIR/profile_ins.err" | grep -q -E '^ +[0-9]+\.[0-9]%  spin\+0x[0-9a-f]+, profile_two_functions\.al:[0-9]+$' \
    && grep -q -x "  time by line" "$TMPDIR/profile_ins.err"; then
    echo "PASS: profile_instructions"
    PASS=$((PASS + 1))
else
    echo "FAIL: profile_instructions - the report of --profile=instructions:"
    tail -8 "$TMPDIR/profile_ins.err"
    FAIL=$((FAIL + 1))
fi

# The program ends with os_exit in a function: it reports all the same.
profile_test "profile_os_exit" \
'fn spin(n: i64) (r: i64) {
    let s: i64 = 0
    for i in 0..n {
        mut s = s + (i ^ (i >> 3))
    }
    println(s % 1000)
    __os_exit(5)
    mut r = s
}

fn main() (r: i64) {
    let a = spin(1500000000)
    println("not reached")
    mut r = 0
}' 5 "24" "spin"

# A kernel function, called very often.
profile_test "profile_kernel" \
'kernel fn sum(a: [u64]) (r: u64) {
    let i: i64 = 0
    let s: u64 = 0
    while i < a.len {
        mut s = s + (a[i] ^ (s >> 5))
        mut i = i + 1
    }
    mut r = s
}

fn main() (r: i64) {
    let a: [u64] = make([u64], 4096)
    for i in 0..4096 {
        mut a[i] = i * 2654435761
    }
    let t: u64 = 0
    for rep in 0..200000 {
        mut t = t + sum(a)
    }
    println(t % 1000)
    mut r = 0
}' 0 "200" "sum"

# A program that never ends is interrupted: the report, and 128 + SIGINT.
profile_test "profile_interrupted" \
'fn spin() (r: i64) {
    let s: i64 = 0
    let i: i64 = 1
    while i != 0 {
        mut s = s + (i ^ (i >> 3))
        mut i = i + 1
    }
    mut r = s
}

fn main() (r: i64) {
    mut r = spin()
}' 130 "" "spin" kill

# --profile is for executable files with their line table.
dfvm_asm_error_test "profile_err_object" \
    '.func @main
    push_i64 0
    ret
.endfunc' \
    "dfvm-as: --profile goes with --exec for macOS and Linux, without --strip" \
    "--object --profile"

dfvm_asm_error_test "profile_err_strip" \
    '.func @main
    push_i64 0
    ret
.endfunc' \
    "dfvm-as: --profile goes with --exec for macOS and Linux, without --strip" \
    "--exec --strip --profile"

dfvm_asm_error_test "profile_err_no_main" \
    '.func @f
    push_i64 0
    ret
.endfunc' \
    "error: --profile is for a program with a function main" \
    "--exec --profile"

echo "--- DWARF lines in object files ---"

# An object file holds the rows as DWARF: the tables must be valid, name
# the functions with their files and lines (a function with a closure in
# pieces), and with --strip not be there; for every system and processor,
# since a reader of DWARF reads them all.  The reader is llvm-dwarfdump
# (also with its version behind the name) or, on macOS, dwarfdump, which
# is the same program.  Then gdb (where there is one) and, with
# DFVM_LLDB=1, lldb show the lines of a crash in a program linked from
# such an object file.
DWARFDUMP="$(command -v llvm-dwarfdump 2> /dev/null)"
if [ -z "$DWARFDUMP" ]; then
    DWARFDUMP="$(ls /usr/bin/llvm-dwarfdump-[0-9]* /usr/local/bin/llvm-dwarfdump[0-9]* 2> /dev/null | tail -1)"
fi
if [ -z "$DWARFDUMP" ] && [ "$(uname -s)" = "Darwin" ]; then
    DWARFDUMP="$(command -v dwarfdump 2> /dev/null)"
fi
cat > "$TMPDIR/dw_walk.al" <<'ALANG'
fn read_at(p: i64, i: i64) (r: i64) {
    mut r = __mem_load(p + i * 8)
}

fn walk(p: i64, n: i64) (r: i64) {
    let total: i64 = 0
    let add = |i: i64| (y: i64) {
        mut y = read_at(p, i)
    }
    for i in 0..n {
        mut total = total + add(i)
    }
    mut r = total
}

fn main() (r: i64) {
    let table: i64 = 0
    mut r = walk(table, 3)
}
ALANG
if ! (cd "$TMPDIR" && within 60 "$COMPILER" dw_walk.al dw_walk.dfasm) > "$TMPDIR/dw_walk.log" 2>&1; then
    TOTAL=$((TOTAL + 1))
    echo "FAIL: dwarf - the compiler failed"
    cat "$TMPDIR/dw_walk.log"
    FAIL=$((FAIL + 1))
elif [ -z "$DWARFDUMP" ]; then
    echo "(left out: no llvm-dwarfdump)"
else
    # dwarf_check NAME ASSEMBLER_OPTIONS...
    dwarf_check() {
        local name="$1" obj="$TMPDIR/dw_$1.o" out="$TMPDIR/dw_$1.txt" why=""
        shift
        TOTAL=$((TOTAL + 1))
        if ! "$DFVM_AS" "$TMPDIR/dw_walk.dfasm" "$obj" --object "$@" > "$out" 2>&1; then
            why="the DFVM assembler failed"
        elif ! "$DWARFDUMP" --verify "$obj" > "$out" 2>&1 || ! grep -q "No errors" "$out"; then
            why="the DWARF is not valid"
        else
            "$DWARFDUMP" --name=read_at --name=walk --name=__cl_0 "$obj" > "$out" 2>&1
            "$DWARFDUMP" --debug-line "$obj" >> "$out" 2>&1
            if ! grep -q 'DW_AT_name.*"read_at"' "$out" || ! grep -qE 'DW_AT_decl_line[[:space:]]+\(1\)' "$out" \
                || ! grep -qE 'DW_AT_decl_line[[:space:]]+\(7\)' "$out" || ! grep -q 'DW_AT_ranges' "$out" \
                || ! grep -q 'dw_walk.al' "$out" || ! grep -qE '^0x[0-9a-f]+ +8 ' "$out" \
                || ! grep -qE '^0x[0-9a-f]+ +11 ' "$out" || ! grep -q 'end_sequence' "$out"; then
                why="the functions or the lines are not there"
            fi
        fi
        if [ -n "$why" ]; then
            echo "FAIL: dwarf_$name - $why:"
            head -40 "$out"
            FAIL=$((FAIL + 1))
        else
            echo "PASS: dwarf_$name"
            PASS=$((PASS + 1))
        fi
    }
    dwarf_check linux_x86_64 --target=linux --x86-64
    dwarf_check linux_aarch64 --target=linux --aarch64
    dwarf_check freebsd_x86_64 --target=freebsd --x86-64
    dwarf_check freebsd_aarch64 --target=freebsd --aarch64
    dwarf_check macos --target=macos --aarch64

    TOTAL=$((TOTAL + 1))
    "$DFVM_AS" "$TMPDIR/dw_walk.dfasm" "$TMPDIR/dw_strip.o" --object --strip > /dev/null 2>&1
    if "$DWARFDUMP" --debug-info "$TMPDIR/dw_strip.o" 2> /dev/null | grep -q DW_TAG_compile_unit; then
        echo "FAIL: dwarf_strip - --strip left DWARF in the object file"
        FAIL=$((FAIL + 1))
    else
        echo "PASS: dwarf_strip"
        PASS=$((PASS + 1))
    fi
fi

# dwarf_debugger NAME COMMAND... : the debugger runs the program to its
# crash and shows the calls with their lines.
dwarf_debugger() {
    local name="$1"
    shift
    TOTAL=$((TOTAL + 1))
    (cd "$TMPDIR" && within 60 "$@") < /dev/null > "$TMPDIR/dw_$name.txt" 2>&1
    if grep -qE 'read_at.* at .*dw_walk.al:2' "$TMPDIR/dw_$name.txt" \
        && grep -qE '__cl_0.* at .*dw_walk.al:8' "$TMPDIR/dw_$name.txt" \
        && grep -qE 'walk.* at .*dw_walk.al:11' "$TMPDIR/dw_$name.txt" \
        && grep -qE 'main.* at .*dw_walk.al:18' "$TMPDIR/dw_$name.txt"; then
        echo "PASS: dwarf_$name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: dwarf_$name - expected the calls with their lines:"
        cat "$TMPDIR/dw_$name.txt"
        FAIL=$((FAIL + 1))
    fi
}
if [ "${DFVM_NATIVE:-1}" != "0" ] && [ -z "$OBJ_FLAGS" ] && [ -s "$TMPDIR/dw_walk.dfasm" ]; then
    if "$DFVM_AS" "$TMPDIR/dw_walk.dfasm" "$TMPDIR/dw_walk.o" --object > /dev/null 2>&1 \
        && link_object "$TMPDIR/dw_walk" "$TMPDIR/dw_walk.o" > /dev/null 2>&1; then
        if command -v gdb > /dev/null 2>&1; then
            dwarf_debugger gdb gdb -nx -batch -ex run -ex bt ./dw_walk
        fi
        if [ "${DFVM_LLDB:-0}" = "1" ]; then
            # -k: the commands after a crash, which ends the batch
            dwarf_debugger lldb lldb --no-lldbinit -b -o run -k bt -k quit ./dw_walk
        fi
    else
        TOTAL=$((TOTAL + 1))
        echo "FAIL: dwarf - could not assemble and link dw_walk"
        FAIL=$((FAIL + 1))
    fi
fi


echo "--- Run from memory (--run) ---"

# dfvm_run_test NAME ASSEMBLY EXPECTED_OUTPUT EXPECTED_STATUS [ARG...]
# Runs hand-written DFVM assembly from memory with the ARGs and checks
# what it prints and its exit status.
dfvm_run_test() {
    local name="$1"
    local text="$2"
    local expected="$3"
    local status="$4"
    shift 4
    TOTAL=$((TOTAL + 1))

    printf '%s\n' "$text" > "$TMPDIR/${name}.dfasm"
    local got
    got=$("$DFVM_AS" "$TMPDIR/${name}.dfasm" --run "$@" 2>/dev/null; echo "[$?]")
    got=$(printf '%s\n' "$got" | clean_text)
    local want
    want=$(printf '%s\n' "$expected[$status]" | tr -d ' \n')
    if [ "$got" = "$want" ]; then
        echo "PASS: $name"
        PASS=$((PASS + 1))
        MEMORY_RUN=$((MEMORY_RUN + 1))
    else
        echo "FAIL: $name - expected '$want' (output and [exit status]), got '$got'"
        FAIL=$((FAIL + 1))
    fi
}

# dfvm_run_error_test NAME ASSEMBLY EXPECTED_MESSAGE
# The assembler must refuse to run ASSEMBLY: exit status 1, an error that
# contains EXPECTED_MESSAGE, and nothing on standard output.
dfvm_run_error_test() {
    local name="$1"
    local text="$2"
    local expected="$3"
    TOTAL=$((TOTAL + 1))

    printf '%s\n' "$text" > "$TMPDIR/${name}.dfasm"
    "$DFVM_AS" "$TMPDIR/${name}.dfasm" --run > "$TMPDIR/${name}.out" 2> "$TMPDIR/${name}.err"
    local rc=$?
    if [ $rc -ne 1 ]; then
        echo "FAIL: $name - expected exit status 1, got $rc"
        FAIL=$((FAIL + 1))
    elif [ -s "$TMPDIR/${name}.out" ]; then
        echo "FAIL: $name - the program ran although the assembler found an error"
        FAIL=$((FAIL + 1))
    elif ! grep -qF -- "$expected" "$TMPDIR/${name}.err"; then
        echo "FAIL: $name - expected an error with '$expected', got:"
        cat "$TMPDIR/${name}.err"
        FAIL=$((FAIL + 1))
    else
        echo "PASS: $name"
        PASS=$((PASS + 1))
    fi
}

if [ "${DFVM_NATIVE:-1}" = "0" ] || [ "${DFVM_RUN:-1}" = "0" ]; then
    echo "(left out: DFVM_NATIVE=0 or DFVM_RUN=0)"
else

# main gets the input path and what follows --run; words that look like
# options of the assembler belong to the program too.
dfvm_run_test "run_arguments" \
    '.func @main
    param argc: i64
    param argv: i64
    push_local argc
    call_builtin println_i64 1
    pop
    push_local argv
    i64.load 8
    i64.load8_u
    call_builtin println_i64 1
    pop
    push_local argv
    i64.load 24
    i64.load8_u
    call_builtin println_i64 1
    pop
    push_local argv
    push_local argc
    push_i64 8
    i64.mul
    i64.add
    i64.load
    call_builtin println_i64 1
    pop
    push_local argc
    push_i64 10
    i64.add
    ret
.endfunc' \
    "4 97 122 0" 14 alpha --object zeta

dfvm_run_test "run_input_path_is_first_argument" \
    '.func @main
    param argc: i64
    param argv: i64
    push_local argv
    i64.load
    call_builtin println_str 1
    pop
    push_local argc
    ret
.endfunc' \
    "$TMPDIR/run_input_path_is_first_argument.dfasm" 1

dfvm_run_test "run_globals_and_strings" \
    '.global @a: i64 = 40
.global @b: i64 = -3
.func @add
    param x: i64
    ret r: i64
    push_global @a
    push_local x
    i64.add
    pop_global @a
    push_global @a
    ret
.endfunc
.func @main
    push_str "sum"
    call_builtin println_str 1
    pop
    push_global @b
    call @add 1
    call_builtin println_i64 1
    pop
    push_global @a
    push_global @b
    i64.sub
    ret
.endfunc' \
    "sum 37" 40

dfvm_run_test "run_halt" \
    '.func @stop
    push_str "stopping"
    call_builtin println_str 1
    pop
    halt
.endfunc
.func @main
    call @stop 0
    pop
    push_i64 9
    ret
.endfunc' \
    "stopping" 0

dfvm_run_error_test "run_err_unknown_function" \
    '.func @main
    push_str "must not print"
    call_builtin println_str 1
    pop
    call @missing 0
    ret
.endfunc' \
    ":5: error: unknown function"

dfvm_run_error_test "run_err_no_main" \
    '.func @f
    push_i64 1
    ret
.endfunc' \
    "error: no function named main"

dfvm_run_error_test "run_err_function_name_unknown" \
    '.func @main
    push_fn_name @nowhere
    call_builtin coro_create 1
    ret
.endfunc' \
    ":2: error: unknown function"

dfvm_run_error_test "run_err_main_parameters" \
    '.func @main
    param a: i64
    param b: i64
    param c: i64
    push_i64 1
    ret
.endfunc' \
    ": error: main takes at most 2 parameters (argc and argv) when run from memory"

# --run takes one input file and no output file.
TOTAL=$((TOTAL + 1))
printf '.func @main\n    push_i64 0\n    ret\n.endfunc\n' > "$TMPDIR/run_usage.dfasm"
"$DFVM_AS" "$TMPDIR/run_usage.dfasm" "$TMPDIR/run_usage.out" --run > /dev/null 2> "$TMPDIR/run_usage.err"
rc_two=$?
"$DFVM_AS" --run "$TMPDIR/run_usage.dfasm" > /dev/null 2>> "$TMPDIR/run_usage.err"
rc_none=$?
if [ $rc_two -eq 2 ] && [ $rc_none -eq 2 ] && [ "$(grep -c '^usage:' "$TMPDIR/run_usage.err")" = "2" ] \
    && [ ! -e "$TMPDIR/run_usage.out" ]; then
    echo "PASS: run_usage"
    PASS=$((PASS + 1))
else
    echo "FAIL: run_usage - expected the usage text and exit status 2 twice, got $rc_two and $rc_none"
    FAIL=$((FAIL + 1))
fi

fi

echo "--- Executable files (--exec) ---"

if [ "${DFVM_NATIVE:-1}" = "0" ] || [ "${DFVM_EXEC:-1}" = "0" ]; then
    echo "(left out: DFVM_NATIVE=0 or DFVM_EXEC=0)"
else

# Every program above that ran from an object file also ran as an
# executable file that the assembler wrote itself, with no linker (see
# native_check and object_run_check).  Here: what only --exec shows.

# The file replaces what was there and can be run, whatever the mode of
# the old file; the same input gives the same bytes.  On macOS the
# signature must be valid.
TOTAL=$((TOTAL + 1))
printf '.global @n: i64 = 40\n.func @main\n    param argc: i64\n    push_global @n\n    push_local argc\n    i64.add\n    ret\n.endfunc\n' \
    > "$TMPDIR/exec_file.dfasm"
echo "not a program" > "$TMPDIR/exec_file.x"
chmod 644 "$TMPDIR/exec_file.x"
exec_ok=1
"$DFVM_AS" "$TMPDIR/exec_file.dfasm" "$TMPDIR/exec_file.x" --exec > "$TMPDIR/exec_file.log" 2>&1 || exec_ok=0
[ -x "$TMPDIR/exec_file.x" ] || exec_ok=0
"$TMPDIR/exec_file.x" one > /dev/null 2>&1
exec_rc=$?
"$DFVM_AS" "$TMPDIR/exec_file.dfasm" "$TMPDIR/exec_file2.x" --exec >> "$TMPDIR/exec_file.log" 2>&1 || exec_ok=0
cmp -s "$TMPDIR/exec_file.x" "$TMPDIR/exec_file2.x" || exec_ok=0
if [ "$(uname -s)" = "Darwin" ] && command -v codesign > /dev/null 2>&1; then
    codesign --verify --strict "$TMPDIR/exec_file.x" >> "$TMPDIR/exec_file.log" 2>&1 || exec_ok=0
fi
if [ $exec_ok -eq 1 ] && [ $exec_rc -eq 42 ]; then
    echo "PASS: exec_file_is_new_and_runs"
    PASS=$((PASS + 1))
else
    echo "FAIL: exec_file_is_new_and_runs - exit status $exec_rc (expected 42)"
    cat "$TMPDIR/exec_file.log"
    FAIL=$((FAIL + 1))
fi

# The five kinds of executable file can be written on every machine.
TOTAL=$((TOTAL + 1))
exec_ok=1
"$DFVM_AS" "$TMPDIR/exec_file.dfasm" "$TMPDIR/exec_macos.x" --exec --target=macos --aarch64 > "$TMPDIR/exec_cross.log" 2>&1 || exec_ok=0
"$DFVM_AS" "$TMPDIR/exec_file.dfasm" "$TMPDIR/exec_linux_a64.x" --exec --target=linux --aarch64 >> "$TMPDIR/exec_cross.log" 2>&1 || exec_ok=0
"$DFVM_AS" "$TMPDIR/exec_file.dfasm" "$TMPDIR/exec_linux_x64.x" --exec --target=linux --x86-64 >> "$TMPDIR/exec_cross.log" 2>&1 || exec_ok=0
"$DFVM_AS" "$TMPDIR/exec_file.dfasm" "$TMPDIR/exec_freebsd_a64.x" --exec --target=freebsd --aarch64 >> "$TMPDIR/exec_cross.log" 2>&1 || exec_ok=0
"$DFVM_AS" "$TMPDIR/exec_file.dfasm" "$TMPDIR/exec_freebsd_x64.x" --exec --target=freebsd --x86-64 >> "$TMPDIR/exec_cross.log" 2>&1 || exec_ok=0
exec_magic=""
exec_machine=""
for exec_kind in macos linux_a64 linux_x64 freebsd_a64 freebsd_x64; do
    exec_magic="$exec_magic $(hex_bytes "$TMPDIR/exec_$exec_kind.x" 0 4)"
    [ "$exec_kind" = "macos" ] && continue
    exec_machine="$exec_machine $(hex_bytes "$TMPDIR/exec_$exec_kind.x" 18 2)"
done
if [ $exec_ok -eq 1 ] && [ "$exec_magic" = " cffaedfe 7f454c46 7f454c46 7f454c46 7f454c46" ] \
    && [ "$exec_machine" = " b700 3e00 b700 3e00" ]; then
    echo "PASS: exec_for_other_systems"
    PASS=$((PASS + 1))
else
    echo "FAIL: exec_for_other_systems - got '$exec_magic' and '$exec_machine'"
    cat "$TMPDIR/exec_cross.log"
    FAIL=$((FAIL + 1))
fi

# A file for FreeBSD says so twice: in byte 7 of the file (9, where a file
# for Linux has 0) and in a note of 24 bytes, which the kernel of FreeBSD
# looks for: the sizes 8 and 4, the kind 1, the name "FreeBSD" and the
# version 1400097 of the system.  A program has 4 program headers (a
# program for Linux has 3); the last one points at the note, which lies
# behind it, 288 bytes into the file.  An object file has the note as its
# section .note.tag.
TOTAL=$((TOTAL + 1))
freebsd_note="0800000004000000010000004672656542534400215d1500"
freebsd_ok=1
freebsd_got=""
for freebsd_cpu in aarch64 x86-64; do
    "$DFVM_AS" "$TMPDIR/exec_file.dfasm" "$TMPDIR/freebsd_$freebsd_cpu.x" --exec --target=freebsd --$freebsd_cpu > "$TMPDIR/freebsd.log" 2>&1 || freebsd_ok=0
    "$DFVM_AS" "$TMPDIR/exec_file.dfasm" "$TMPDIR/freebsd_$freebsd_cpu.o" --object --target=freebsd --$freebsd_cpu >> "$TMPDIR/freebsd.log" 2>&1 || freebsd_ok=0
    "$DFVM_AS" "$TMPDIR/exec_file.dfasm" "$TMPDIR/linux_$freebsd_cpu.x" --exec --target=linux --$freebsd_cpu >> "$TMPDIR/freebsd.log" 2>&1 || freebsd_ok=0
    "$DFVM_AS" "$TMPDIR/exec_file.dfasm" "$TMPDIR/linux_$freebsd_cpu.o" --object --target=linux --$freebsd_cpu >> "$TMPDIR/freebsd.log" 2>&1 || freebsd_ok=0
    # byte 7 of the four files, the number of program headers of the two
    # programs, and the note of the program for FreeBSD
    freebsd_got="$freebsd_got $(hex_bytes "$TMPDIR/freebsd_$freebsd_cpu.x" 7 1)"
    freebsd_got="$freebsd_got $(hex_bytes "$TMPDIR/freebsd_$freebsd_cpu.o" 7 1)"
    freebsd_got="$freebsd_got $(hex_bytes "$TMPDIR/linux_$freebsd_cpu.x" 7 1)"
    freebsd_got="$freebsd_got $(hex_bytes "$TMPDIR/linux_$freebsd_cpu.o" 7 1)"
    freebsd_got="$freebsd_got $(hex_bytes "$TMPDIR/freebsd_$freebsd_cpu.x" 56 2)"
    freebsd_got="$freebsd_got $(hex_bytes "$TMPDIR/linux_$freebsd_cpu.x" 56 2)"
    [ "$(hex_bytes "$TMPDIR/freebsd_$freebsd_cpu.x" 288 24)" = "$freebsd_note" ] || freebsd_ok=0
    # the object file for FreeBSD holds the note and its name, the files
    # for Linux hold neither
    hex_bytes "$TMPDIR/freebsd_$freebsd_cpu.o" | grep -q "$freebsd_note" || freebsd_ok=0
    grep -q '\.note\.tag' "$TMPDIR/freebsd_$freebsd_cpu.o" || freebsd_ok=0
    grep -q 'FreeBSD' "$TMPDIR/linux_$freebsd_cpu.x" && freebsd_ok=0
    grep -q 'FreeBSD' "$TMPDIR/linux_$freebsd_cpu.o" && freebsd_ok=0
done
if [ $freebsd_ok -eq 1 ] && [ "$freebsd_got" = " 09 09 00 00 0400 0300 09 09 00 00 0400 0300" ]; then
    echo "PASS: files_for_freebsd_are_marked"
    PASS=$((PASS + 1))
else
    echo "FAIL: files_for_freebsd_are_marked - got '$freebsd_got'"
    cat "$TMPDIR/freebsd.log"
    FAIL=$((FAIL + 1))
fi

# An executable file is one whole program: every function it calls must
# be in the file, and it needs a main.
dfvm_asm_error_test "exec_err_unknown_function" \
    '.func @main
    push_i64 1
    call @helper 1
    ret
.endfunc' \
    ":3: error: unknown function" \
    --exec

dfvm_asm_error_test "exec_err_no_main" \
    '.func @f
    push_i64 1
    ret
.endfunc' \
    "error: no function named main" \
    --exec

dfvm_asm_error_test "exec_err_main_parameters" \
    '.func @main
    param a: i64
    param b: i64
    param c: i64
    push_i64 1
    ret
.endfunc' \
    ": error: main takes at most 2 parameters (argc and argv) in an executable file" \
    --exec

# push_ret2 takes the second result of the call just made, so it must
# follow call or call_ptr; a coroutine has one result.
dfvm_asm_error_test "asm_err_push_ret2_without_call" \
    '.func @main
    ret r: i64
    push_i64 1
    push_ret2
    ret
.endfunc' \
    ":4: error: push_ret2 must come right after call or call_ptr"

dfvm_asm_error_test "asm_err_push_ret2_after_label" \
    '.func @f
    ret r: i64
    push_i64 1
    push_i64 2
    ret2
.endfunc
.func @main
    ret r: i64
    call @f 0
L1:
    push_ret2
    ret
.endfunc' \
    ":11: error: push_ret2 must come right after call or call_ptr"

# push_retn K takes the word K of the results of the call just made:
# push_retn 2 right after the call, then 3, 4, ... in order.  retn
# returns 3 to 8 words (ret2 two), and not from a coroutine.
dfvm_asm_error_test "asm_err_push_retn_without_call" \
    '.func @main
    ret r: i64
    push_i64 1
    push_retn 2
    ret
.endfunc' \
    ":4: error: push_retn must come right after call or call_ptr"

dfvm_asm_error_test "asm_err_push_retn_first_word" \
    '.func @f
    ret r: i64
    push_i64 1
    push_i64 2
    push_i64 3
    retn 3
.endfunc
.func @main
    ret r: i64
    call @f 0
    push_retn 3
    ret
.endfunc' \
    ":11: error: push_retn 2 comes first after the call"

dfvm_asm_error_test "asm_err_push_retn_order" \
    '.func @f
    ret r: i64
    push_i64 1
    push_i64 2
    push_i64 3
    push_i64 4
    retn 4
.endfunc
.func @main
    ret r: i64
    call @f 0
    push_retn 2
    push_retn 4
    ret
.endfunc' \
    ":13: error: push_retn takes the words in order: 2, 3, ..."

dfvm_asm_error_test "asm_err_push_retn_word" \
    '.func @main
    ret r: i64
    call @main 0
    push_retn 9
    ret
.endfunc' \
    ":4: error: push_retn takes the word 2 to 8 of the results"

dfvm_asm_error_test "asm_err_retn_count" \
    '.func @main
    ret r: i64
    push_i64 1
    push_i64 2
    retn 2
.endfunc' \
    ":5: error: retn returns 3 to 8 words (ret2 two)"

dfvm_asm_error_test "asm_err_retn_in_coroutine" \
    '.coro @c
    ret r: i64
    push_i64 1
    push_i64 2
    push_i64 3
    retn 3
.endfunc
.func @main
    push_i64 0
    ret
.endfunc' \
    ":6: error: a coroutine has one result: retn is for a .func" \
    --object

dfvm_asm_error_test "asm_err_ret2_in_coroutine" \
    '.coro @c
    ret r: i64
    push_i64 1
    push_i64 2
    ret2
.endfunc
.func @main
    push_i64 0
    ret
.endfunc' \
    ":5: error: a coroutine has one result: ret2 is for a .func" \
    --object

fi

echo ""
echo "============================================"
echo "  Results: $PASS/$TOTAL passed, $FAIL failed ($KNOWN_FAIL known failures)"
if [ "${DFVM_NATIVE:-1}" != "0" ]; then
    echo "  As native code too: $NATIVE_RUN programs ($NATIVE_SKIP use what object files"
    echo "  cannot hold yet)"
    if [ "${DFVM_RUN:-1}" != "0" ]; then
        echo "  Run from memory too (--run): $MEMORY_RUN programs"
    fi
    if [ "${DFVM_EXEC:-1}" != "0" ]; then
        echo "  As executable files too (--exec): $EXEC_RUN programs"
    fi
    if [ "${DFVM_WEB:-1}" != "0" ]; then
        echo "  As WebAssembly modules too (--target=web): $WEB_RUN programs"
        echo "  ($WEB_SKIP are not for the web)"
    fi
fi
echo "============================================"
if [ $FAIL -eq 0 ]; then
    echo "All DFVM tests passed!"
    exit 0
else
    echo "$FAIL test(s) failed."
    exit 1
fi
