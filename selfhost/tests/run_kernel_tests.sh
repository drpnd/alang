#!/bin/bash
# Kernel functions (.kernel in DFVM assembly, `kernel fn` in alang;
# dfvm/ASSEMBLY.md and SYNTAX.md, "Kernel functions"):
#   - every vector instruction on fixed data, against the bits that
#     selfhost/tests/kernel_tests.py computes (kernel_tests.py ops);
#   - random functions written both as .func and as .kernel give the same
#     results and leave the same memory (kernel_tests.py random, for every
#     seed of KERNEL_SEEDS);
#   - random loops of vector instructions, with and without the .loop and
#     .bound lines that make counted loops of them, give the same results
#     and the same memory with --pipeline=1 and --pipeline=2, and enough
#     of them are counted loops (kernel_tests.py loops and counted);
#   - the vector loops of lib/kernels.al are counted loops;
#   - wrong .loop and .bound lines are refused;
#   - loops whose turns are independent (dfvm/ASSEMBLY.md, "Turns that
#     wait for memory"): the loops of selfhost/tests/turns.al and random
#     ones in alang (kernel_tests.py turns) print the same with
#     --pipeline=0, 1 and 2 and with 4, 16 and 64 turns at once, a check
#     that fails in a turn ends the program with the same message, and
#     the loops are interleaved; wrong .turns lines and wrong uses of
#     frame_new and of locals of bytes are refused;
#   - divisions, remainders and masks by powers of two, which the code
#     writers make shifts of, against real divisions (kernel_tests.py
#     pow2);
#   - the kernels of lib/kernels.al, written in alang, give the bits
#     of the assembler's kernels (examples/lang/compiler/kernels_check.al);
#   - with deno, the same programs of vector instructions, random
#     functions and loops as WebAssembly modules (--target=web): the same
#     bits, pairs and output as the machine code;
#   - register functions (dfvm/ASSEMBLY.md, "Register functions"): random
#     functions print the same with their values in registers
#     (--registers=1) and on the machine stack (--registers=0), every
#     function that can be one is a register function (--functions), and
#     the random .func and .kernel pairs agree with --registers=0 too,
#     where the .func is written value by value on the machine stack
#     (kernel_tests.py regs).
#   - the places of the locals (dfvm/ASSEMBLY.md, "Places of the locals"):
#     a program of many short-lived locals prints the same with shared
#     registers and with --places=0, --popcount=vector and --registers=0;
#     --locals reports fewer locals in memory with shared registers; a
#     local that is read before it is set is 0 in a frame that held other
#     numbers; wrong values of the options are refused.
# Every program is built for the machine the script runs on, as an
# executable file (--exec) and run from memory (--run); on x86-64 with
# --simd=auto, --simd=sse2 and --simd=avx2 (left out on a processor
# without AVX2).
#
# Environment:
#   ALANG_COMPILER, DFVM_AS   see common.sh
#   KERNEL_SEEDS="1 2 3"      the seeds of the random functions
#   DFVM_RUN=0                leave out the runs from memory (--run)

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0
SKIP=0

. "$ROOT/selfhost/tests/common.sh"

if ! command -v python3 > /dev/null 2>&1; then
    echo "SKIP: python3 not found (the tests are written by kernel_tests.py)"
    exit 0
fi
if ! use_compiler; then
    echo "FAIL: could not build the compiler (L1) with the seed"
    exit 1
fi
cd "$ROOT"
if ! use_dfvm_as "$TMPDIR"; then
    echo "FAIL: could not build the DFVM assembler (selfhost/dfvm_as.al)"
    exit 1
fi

echo "============================================"
echo "  Kernel functions"
echo "============================================"
echo ""

PY="$ROOT/selfhost/tests/kernel_tests.py"
python3 "$PY" ops "$TMPDIR" || exit 1
SEEDS="${KERNEL_SEEDS:-1 2 3}"
for seed in $SEEDS; do
    mkdir -p "$TMPDIR/r$seed"
    python3 "$PY" random "$seed" "$TMPDIR/r$seed" || exit 1
    python3 "$PY" loops "$seed" "$TMPDIR/r$seed" || exit 1
    python3 "$PY" regs "$seed" "$TMPDIR/r$seed" || exit 1
    python3 "$PY" turns "$seed" "$TMPDIR/r$seed" || exit 1
    if ! compile_asm "$TMPDIR/r$seed/turns.al" "$TMPDIR/r$seed/turns.dfasm" "$TMPDIR/compile.log"; then
        echo "FAIL: the random loops of independent turns, seed $seed, were not compiled"
        tail -5 "$TMPDIR/compile.log"
        FAIL=$((FAIL + 1))
    fi
done
if ! compile_asm "$ROOT/selfhost/tests/turns.al" "$TMPDIR/turns.dfasm" "$TMPDIR/compile.log"; then
    echo "FAIL: selfhost/tests/turns.al was not compiled"
    tail -5 "$TMPDIR/compile.log"
    FAIL=$((FAIL + 1))
fi
python3 "$PY" pow2 "$TMPDIR" || exit 1
if ! compile_asm "$TMPDIR/pow2.al" "$TMPDIR/pow2.dfasm" "$TMPDIR/compile.log"; then
    echo "FAIL: the divisions by powers of two (kernel_tests.py pow2) were not compiled"
    tail -5 "$TMPDIR/compile.log"
    FAIL=$((FAIL + 1))
fi
if ! compile_asm "$ROOT/examples/lang/compiler/kernels_check.al" "$TMPDIR/kernels_check.dfasm" "$TMPDIR/compile.log"; then
    echo "FAIL: examples/lang/compiler/kernels_check.al was not compiled"
    tail -5 "$TMPDIR/compile.log"
    FAIL=$((FAIL + 1))
fi

# verdict NAME KIND OUT: KIND ops (OUT against ops.expect), pairs (the
# results of the random functions) or check
# (examples/lang/compiler/kernels_check.al)
verdict() {
    local ok=1
    case "$2" in
        ops) cmp -s "$3" "$TMPDIR/ops.expect" || ok=0 ;;
        pairs) python3 "$PY" pairs "$3" || ok=0 ;;
        check) grep -q "every kernel gives the bits of its builtin" "$3" || ok=0 ;;
    esac
    if [ $ok -eq 1 ]; then
        echo "PASS: $1"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $1"
        tail -3 "$3"
        FAIL=$((FAIL + 1))
    fi
}

# run_all LABEL SIMD_OPTION
run_all() {
    run_files "$1" "$2" "$TMPDIR/ops.dfasm" "$TMPDIR"/r*/random.dfasm
    run_files "$1 --registers=0" "$2 --registers=0" "$TMPDIR"/r*/random.dfasm
    local level
    for level in 0 1 2; do
        run_files "$1 --pipeline=$level" "$2 --pipeline=$level" "$TMPDIR/kernels_check.dfasm"
    done
    for level in 1 2; do
        run_files "$1 --pipeline=$level" "$2 --pipeline=$level" "$TMPDIR"/r*/loops.dfasm
        case "$2" in
            *sse2*) ;;      # no counted loops
            *) count_loops "$1 --pipeline=$level" "$2" $level ;;
        esac
    done
    run_turns "$1" "$2"
    run_pow2 "$1" "$2"
}

# run_pow2 LABEL SIMD_OPTION: divisions, remainders and masks by powers of
# two, which the code writers make shifts of, give what a real division
# gives, in kernel functions and in register functions
run_pow2() {
    local out="$TMPDIR/pow2.out"
    if "$DFVM_AS" "$TMPDIR/pow2.dfasm" "$TMPDIR/pow2.x" --exec $TARGET_FLAGS $2 > "$out" 2>&1 \
        && "$TMPDIR/pow2.x" >> "$out" 2>&1 \
        && grep -q -x "numbers: 988" "$out" && grep -q -x "wrong: 0" "$out"; then
        echo "PASS: shifts for divisions by powers of two, $1"
        PASS=$((PASS + 1))
    else
        echo "FAIL: shifts for divisions by powers of two, $1"
        tail -3 "$out"
        FAIL=$((FAIL + 1))
    fi
}

# run_turns LABEL SIMD_OPTION: the loops of independent turns print the
# same as they are written (--pipeline=0), when the program measures
# which way is faster (1) and interleaved (2), with 4, 16 and 64 turns at
# once; the check that fails in turn 100 of turns.al ends the program
# with the same message; and the loops of turns.al are interleaved
run_turns() {
    local asm name ref level w opts ok n
    for asm in "$TMPDIR/turns.dfasm" "$TMPDIR"/r*/turns.dfasm; do
        [ -f "$asm" ] || continue
        case "$asm" in
            */r*/turns.dfasm) name="random loops of independent turns, seed ${asm#$TMPDIR/r}"; name="${name%/turns.dfasm}" ;;
            *) name="loops of independent turns" ;;
        esac
        ref="$asm.ref"
        if ! "$DFVM_AS" "$asm" "$ref" --exec $TARGET_FLAGS $2 --pipeline=0 > "$ref.log" 2>&1; then
            echo "FAIL: $name, $1 --pipeline=0 - not assembled"
            tail -3 "$ref.log"
            FAIL=$((FAIL + 1))
            continue
        fi
        "$ref" > "$ref.out" 2>&1
        "$ref" fail > "$ref.fail" 2>&1
        for level in 1 2; do
            for w in 4 16 64; do
                # the random loops: three of the six
                case "$asm" in
                    */r*/turns.dfasm) case "$level$w" in 14 | 164 | 216) continue ;; esac ;;
                esac
                opts="--pipeline=$level --turns=$w"
                ok=1
                "$DFVM_AS" "$asm" "$asm.x" --exec $TARGET_FLAGS $2 $opts > "$asm.log" 2>&1 || ok=0
                if [ $ok -eq 1 ]; then
                    "$asm.x" > "$asm.out" 2>&1
                    cmp -s "$ref.out" "$asm.out" || ok=0
                    "$asm.x" fail > "$asm.fail" 2>&1
                    cmp -s "$ref.fail" "$asm.fail" || ok=0
                fi
                if [ $ok -eq 1 ] && [ -s "$ref.out" ]; then
                    echo "PASS: $name, $1 $opts"
                    PASS=$((PASS + 1))
                else
                    echo "FAIL: $name, $1 $opts prints other values than --pipeline=0"
                    tail -2 "$asm.log"
                    FAIL=$((FAIL + 1))
                fi
            done
        done
    done
    if grep -q "turns.al:[0-9]*: index 1024 out of range for length 1024" "$TMPDIR/turns.dfasm.ref.fail"; then
        echo "PASS: a check that fails in a turn has its message, $1"
        PASS=$((PASS + 1))
    else
        echo "FAIL: a check that fails in a turn has its message, $1"
        head -2 "$TMPDIR/turns.dfasm.ref.fail"
        FAIL=$((FAIL + 1))
    fi
    n=$("$DFVM_AS" "$TMPDIR/turns.dfasm" "$TMPDIR/turns.x" --exec $TARGET_FLAGS $2 --pipeline=2 --loops 2>&1 | grep -c "turns interleaved, 16 at once")
    case "$2" in
        *auto*) n=$((n / 2)) ;;     # both bodies report
    esac
    if [ "$n" -eq 11 ]; then
        echo "PASS: the loops of turns.al are interleaved, $1"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $n of the 11 loops of independent turns of turns.al are interleaved, $1"
        FAIL=$((FAIL + 1))
    fi
    if [ "${DFVM_RUN:-1}" != 0 ]; then
        "$DFVM_AS" "$TMPDIR/turns.dfasm" $2 --pipeline=2 --run > "$TMPDIR/turns.run" 2>&1
        if cmp -s "$TMPDIR/turns.run" "$TMPDIR/turns.dfasm.ref.out"; then
            echo "PASS: loops of independent turns, run from memory, $1"
            PASS=$((PASS + 1))
        else
            echo "FAIL: loops of independent turns, run from memory, $1"
            FAIL=$((FAIL + 1))
        fi
    fi
}

# count_loops LABEL SIMD_OPTION LEVEL: enough of the random loops are
# counted loops
count_loops() {
    local log="$TMPDIR/loops.log" asm
    : > "$log"
    for asm in "$TMPDIR"/r*/loops.dfasm; do
        "$DFVM_AS" "$asm" "$log.x" --exec $TARGET_FLAGS $2 --pipeline=$3 --loops >> "$log" 2>&1
    done
    if python3 "$PY" counted "$log" "$3"; then
        echo "PASS: random loops become counted loops, $1"
        PASS=$((PASS + 1))
    else
        echo "FAIL: random loops become counted loops, $1"
        FAIL=$((FAIL + 1))
    fi
    # the compiler writes .loop and .bound for the 13 vector loops
    local n
    n=$("$DFVM_AS" "$TMPDIR/kernels_check.dfasm" "$log.x" --exec $TARGET_FLAGS $2 --pipeline=$3 --loops 2>&1 | grep -c "counted loop")
    if [ "$n" = 13 ]; then
        echo "PASS: the vector loops of lib/kernels.al are counted loops, $1"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $n of the 13 vector loops of lib/kernels.al are counted loops, $1"
        FAIL=$((FAIL + 1))
    fi
}

# run_files LABEL OPTIONS FILE...
run_files() {
    local label="$1" opt="$2" asm kind name exe
    shift 2
    for asm in "$@"; do
        [ -s "$asm" ] || continue
        case "$asm" in
            */ops.dfasm) kind=ops; name="vector instructions" ;;
            */random.dfasm) kind=pairs; name="random functions, seed ${asm#$TMPDIR/r}"; name="${name%/random.dfasm}" ;;
            */loops.dfasm) kind=pairs; name="random loops, seed ${asm#$TMPDIR/r}"; name="${name%/loops.dfasm}" ;;
            *) kind=check; name="lib/kernels.al" ;;
        esac
        exe="${asm%.dfasm}.x"
        rm -f "$exe"
        if "$DFVM_AS" "$asm" "$exe" --exec $TARGET_FLAGS $opt > "$exe.log" 2>&1 && [ -x "$exe" ]; then
            "$exe" > "$exe.out" 2>&1
            verdict "$name, $label (--exec)" $kind "$exe.out"
        else
            echo "FAIL: $name, $label - dfvm-as --exec did not write the program"
            tail -3 "$exe.log"
            FAIL=$((FAIL + 1))
        fi
        if [ "${DFVM_RUN:-1}" != "0" ]; then
            "$DFVM_AS" "$asm" $opt --run > "$exe.run" 2>&1
            verdict "$name, $label (--run)" $kind "$exe.run"
        fi
    done
}

# run_regs LABEL: regs.dfasm of every seed prints the same with
# --registers=1 (as an executable file and run from memory) and with
# --registers=0, and --functions counts the register functions that
# regs.expect names
run_regs() {
    local asm dir name ok
    for asm in "$TMPDIR"/r*/regs.dfasm; do
        dir="${asm%/regs.dfasm}"
        name="register functions, seed ${dir#$TMPDIR/r}, $1"
        ok=1
        "$DFVM_AS" "$asm" "$dir/regs1.x" --exec $TARGET_FLAGS --functions > "$dir/regs1.log" 2>&1 || ok=0
        "$DFVM_AS" "$asm" "$dir/regs0.x" --exec $TARGET_FLAGS --registers=0 > "$dir/regs0.log" 2>&1 || ok=0
        if [ $ok -eq 1 ]; then
            "$dir/regs1.x" > "$dir/regs1.out" 2>&1 || ok=0
            "$dir/regs0.x" > "$dir/regs0.out" 2>&1 || ok=0
        fi
        if [ $ok -eq 1 ] && [ -s "$dir/regs1.out" ] && cmp -s "$dir/regs1.out" "$dir/regs0.out"; then
            echo "PASS: $name: the same in registers and on the machine stack (--exec)"
            PASS=$((PASS + 1))
        else
            echo "FAIL: $name: not the same in registers and on the machine stack (--exec)"
            tail -2 "$dir/regs1.log" "$dir/regs0.log"
            cmp "$dir/regs1.out" "$dir/regs0.out"
            FAIL=$((FAIL + 1))
        fi
        if tail -1 "$dir/regs1.log" | sed 's/^.*dfasm: //' | cmp -s - "$dir/regs.expect" &&
            grep -q ": outer has its values on the machine stack: it holds another function" "$dir/regs1.log" &&
            grep -q ": drop has its values on the machine stack: yield, coro_ret, halt or an unknown instruction" "$dir/regs1.log"; then
            echo "PASS: $name: every function that can be one is a register function"
            PASS=$((PASS + 1))
        else
            echo "FAIL: $name: --functions does not end with: $(cat "$dir/regs.expect")"
            tail -3 "$dir/regs1.log"
            FAIL=$((FAIL + 1))
        fi
        if [ "${DFVM_RUN:-1}" != "0" ]; then
            "$DFVM_AS" "$asm" --run > "$dir/regs1.run" 2>&1
            if cmp -s "$dir/regs1.run" "$dir/regs0.out"; then
                echo "PASS: $name: the same in registers and on the machine stack (--run)"
                PASS=$((PASS + 1))
            else
                echo "FAIL: $name: not the same in registers and on the machine stack (--run)"
                tail -2 "$dir/regs1.run"
                FAIL=$((FAIL + 1))
            fi
        fi
    done
}

# check_error NAME MESSAGE: the program on standard input is refused with
# the message
check_error() {
    cat > "$TMPDIR/error.dfasm"
    if "$DFVM_AS" "$TMPDIR/error.dfasm" "$TMPDIR/error.x" --exec $TARGET_FLAGS > "$TMPDIR/error.log" 2>&1; then
        echo "FAIL: $1 is not refused"
        FAIL=$((FAIL + 1))
    elif grep -q "$2" "$TMPDIR/error.log"; then
        echo "PASS: $1 is refused"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $1 is refused with another message"
        tail -3 "$TMPDIR/error.log"
        FAIL=$((FAIL + 1))
    fi
}

check_error ".loop outside of a kernel" "dfasm:3: error: .loop belongs in a .kernel" << 'END'
.func @main
    ret r: i64
    .loop L1
L1:
    push_i64 0
    ret
.endfunc
END
check_error ".bound with an unknown local" "dfasm:5: error: unknown local: m" << 'END'
.kernel @k
    param n: i64
    ret r: i64
    .loop L1
    .bound n 0 lt m
L1:
    push_i64 0
    ret
.endfunc
END
check_error ".bound without le or lt" "dfasm:5: error: expected le or lt" << 'END'
.kernel @k
    param n: i64
    ret r: i64
    .loop L1
    .bound n 0 ge n
L1:
    push_i64 0
    ret
.endfunc
END

check_error ".turns outside of a kernel" "dfasm:3: error: .turns belongs in a .kernel" << 'END'
.func @main
    ret r: i64
    .turns r 1 r
    push_i64 0
    ret
.endfunc
END
check_error ".turns with an unknown local" "dfasm:6: error: unknown local: flag" << 'END'
.kernel @k
    param n: i64
    ret r: i64
    .loop L1
    .bound r 0 lt n
    .turns r 1 flag
L1:
    push_i64 0
    ret
.endfunc
END
check_error "frame_new outside of a kernel" "dfasm:4: error: frame_new belongs in a .kernel" << 'END'
.func @main
    ret r: i64
    local b: i64
    frame_new b
    ret
.endfunc
END
check_error "bytes that are no local of a kernel" "dfasm:3: error: bytes are a local of a .kernel only" << 'END'
.func @main
    ret r: i64
    local b: bytes 64
    push_i64 0
    ret
.endfunc
END
check_error "frame_new of a local that is no bytes" "dfasm:4: error: frame_new takes a local of bytes" << 'END'
.kernel @k
    ret r: i64
    local b: i64
    frame_new b
    ret
.endfunc
END
check_error "a local of bytes as a value" "dfasm:4: error: a local of bytes is used with frame_new only" << 'END'
.kernel @k
    ret r: i64
    local b: bytes 64
    push_local b
    ret
.endfunc
END
check_error "a local of too many bytes" "dfasm:3: error: a local has 1 to 4096 bytes" << 'END'
.kernel @k
    ret r: i64
    local b: bytes 5000
    push_i64 0
    ret
.endfunc
END

case "$(uname -m)" in
    x86_64 | amd64)
        run_all "x86-64 --simd=auto" "--simd=auto"
        run_all "x86-64 --simd=sse2" "--simd=sse2"
        if [ -r /proc/cpuinfo ] && ! grep -q -w avx2 /proc/cpuinfo; then
            echo "SKIP: x86-64 --simd=avx2 (this processor has no AVX2)"
            SKIP=$((SKIP + 1))
        else
            run_all "x86-64 --simd=avx2" "--simd=avx2"
        fi
        ;;
    *)
        run_all "aarch64" ""
        ;;
esac
run_regs "$(uname -m)"

# run_web: the vector instructions, the random functions and loops as
# WebAssembly modules (--target=web), run with deno: the bits of
# ops.expect, the same pairs, and the same output as the machine code
run_web() {
    local asm kind name wasm out
    for asm in "$TMPDIR/ops.dfasm" "$TMPDIR"/r*/random.dfasm "$TMPDIR"/r*/loops.dfasm; do
        case "$asm" in
            */ops.dfasm) kind=ops; name="vector instructions" ;;
            */random.dfasm) kind=pairs; name="random functions, seed ${asm#$TMPDIR/r}"; name="${name%/random.dfasm}" ;;
            *) kind=pairs; name="random loops, seed ${asm#$TMPDIR/r}"; name="${name%/loops.dfasm}" ;;
        esac
        wasm="${asm%.dfasm}.wasm"
        out="${asm%.dfasm}.web"
        if "$DFVM_AS" "$asm" "$wasm" --exec --target=web > "$wasm.log" 2>&1; then
            perl -e 'alarm 120; exec @ARGV' deno run -A "$ROOT/selfhost/tests/web_run.js" "$wasm" < /dev/null > "$out" 2>&1
            verdict "$name, the web" $kind "$out"
            if [ $kind = pairs ]; then
                "$DFVM_AS" "$asm" "$asm.native" --exec > /dev/null 2>&1 && "$asm.native" > "$out.native" 2>&1
                if cmp -s "$out" "$out.native"; then
                    echo "PASS: $name, the web prints what the machine code prints"
                    PASS=$((PASS + 1))
                else
                    echo "FAIL: $name, the web prints other values than the machine code"
                    FAIL=$((FAIL + 1))
                fi
            fi
        else
            echo "FAIL: $name, the web - dfvm-as --target=web did not write the module"
            tail -3 "$wasm.log"
            FAIL=$((FAIL + 1))
        fi
    done
}
# run_web_turns: turns.al as a WebAssembly module prints what the
# machine code prints (the web runs the loops as they are written, with
# the bit counts and the memory of frame_new)
run_web_turns() {
    local wasm="$TMPDIR/turns.wasm"
    if "$DFVM_AS" "$TMPDIR/turns.dfasm" "$wasm" --exec --target=web > "$wasm.log" 2>&1; then
        perl -e 'alarm 120; exec @ARGV' deno run -A "$ROOT/selfhost/tests/web_run.js" "$wasm" < /dev/null > "$wasm.out" 2>&1
        if cmp -s "$wasm.out" "$TMPDIR/turns.dfasm.ref.out"; then
            echo "PASS: loops of independent turns, the web prints what the machine code prints"
            PASS=$((PASS + 1))
        else
            echo "FAIL: loops of independent turns, the web prints other values than the machine code"
            head -3 "$wasm.out"
            FAIL=$((FAIL + 1))
        fi
    else
        echo "FAIL: loops of independent turns, the web - dfvm-as --target=web did not write the module"
        tail -3 "$wasm.log"
        FAIL=$((FAIL + 1))
    fi
}
if command -v deno > /dev/null 2>&1; then
    run_web
    run_web_turns
else
    echo "SKIP: kernel functions on the web (no deno)"
    SKIP=$((SKIP + 1))
fi

# check_report NAME MESSAGE STATUS: --functions says of the program on
# standard input what MESSAGE says, and the program ends with STATUS
check_report() {
    cat > "$TMPDIR/report.dfasm"
    rm -f "$TMPDIR/report.x"
    "$DFVM_AS" "$TMPDIR/report.dfasm" "$TMPDIR/report.x" --exec $TARGET_FLAGS --functions > "$TMPDIR/report.log" 2>&1
    local st=-1
    if [ -x "$TMPDIR/report.x" ]; then
        "$TMPDIR/report.x" > /dev/null 2>&1
        st=$?
    fi
    if grep -q "$2" "$TMPDIR/report.log" && [ "$st" = "$3" ]; then
        echo "PASS: $1"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $1 (status $st)"
        tail -3 "$TMPDIR/report.log"
        FAIL=$((FAIL + 1))
    fi
}

check_report "a label reached with two depths: values on the machine stack" \
    "dfasm:6: main has its values on the machine stack: a label is reached with two depths of the operand stack" 3 << 'END'
.func @main
    ret r: i64
    push_i64 0
    br_if L1
    push_i64 7
L1:
    push_i64 3
    ret
.endfunc
END
check_report "a value taken from an empty stack: values on the machine stack" \
    "dfasm:3: f has its values on the machine stack: a value is taken from an empty operand stack" 4 << 'END'
.func @f
    ret r: i64
    pop
    push_i64 1
    ret
.endfunc
.func @main
    ret r: i64
    push_i64 4
    ret
.endfunc
END
check_report "a register function: nothing to report" \
    "dfasm: 2 of 2 functions have their values in registers" 9 << 'END'
.func @sq
    param a: i64
    ret r: i64
    push_local a
    push_local a
    i64.mul
    ret
.endfunc
.func @main
    ret r: i64
    push_i64 3
    call @sq 1
    ret
.endfunc
END
check_report "a file of one function: 1 of 1 has its values in registers" \
    "dfasm: 1 of 1 functions have their values in registers" 5 << 'END'
.func @main
    ret r: i64
    push_i64 5
    ret
.endfunc
END
"$DFVM_AS" "$TMPDIR/report.dfasm" "$TMPDIR/report.x" --exec $TARGET_FLAGS --registers=0 --functions > "$TMPDIR/report.log" 2>&1
if grep -q "dfasm:1: main has its values on the machine stack: --registers=0" "$TMPDIR/report.log" &&
    grep -q "dfasm: 0 of 1 functions have their values in registers" "$TMPDIR/report.log"; then
    echo "PASS: --registers=0: every function has its values on the machine stack"
    PASS=$((PASS + 1))
else
    echo "FAIL: --registers=0: every function has its values on the machine stack"
    tail -3 "$TMPDIR/report.log"
    FAIL=$((FAIL + 1))
fi
rm -f "$TMPDIR/report.x"
if "$DFVM_AS" "$TMPDIR/report.dfasm" "$TMPDIR/report.x" --exec $TARGET_FLAGS --registers=2 > "$TMPDIR/report.log" 2>&1 ||
    [ -e "$TMPDIR/report.x" ] || ! grep -q -- "--registers=0|1" "$TMPDIR/report.log"; then
    echo "FAIL: --registers=2 is not refused with the usage"
    FAIL=$((FAIL + 1))
else
    echo "PASS: --registers=2 is refused with the usage"
    PASS=$((PASS + 1))
fi


echo "--- Places of the locals ---"

# A kernel function and a register function of many locals that are
# needed for a short stretch each: the same output whether the locals
# share registers (the default) or not (--places=0), with the bits
# counted by the processor's own instruction or through a vector register
# (--popcount=vector), and with the values of the functions on the machine
# stack (--registers=0).
cat > "$TMPDIR/places.al" << 'END'
kernel fn many(a: [u64]) (r: u64) {
    let s: u64 = 0
    let i: i64 = 0
    while i + 4 <= a.len {
        let t0: u64 = a[i] + 1
        let t1: u64 = a[i + 1] ^ t0
        let t2: u64 = a[i + 2] + (t1 >> 3)
        let t3: u64 = a[i + 3] ^ (t2 << 1)
        let u0: u64 = t3 + u64(popcount(t2))
        let u1: u64 = u0 * 3 + (t3 % 8)
        let u2: u64 = u1 / 4 + (u0 & 255)
        let u3: u64 = u2 ^ (u1 >> 7)
        let v0: u64 = (u3 + 1) ^ (u2 >> 1)
        let v1: u64 = (v0 + 2) ^ (u3 >> 2)
        let v2: u64 = (v1 + 3) ^ (v0 >> 3)
        let v3: u64 = (v2 + 4) ^ (v1 >> 4)
        let v4: u64 = (v3 + 5) ^ (v2 >> 5)
        let v5: u64 = (v4 + 6) ^ (v3 >> 1)
        let v6: u64 = (v5 + 7) ^ (v4 >> 2)
        let v7: u64 = (v6 + 8) ^ (v5 >> 3)
        let v8: u64 = (v7 + 9) ^ (v6 >> 4)
        let v9: u64 = (v8 + 10) ^ (v7 >> 5)
        let v10: u64 = (v9 + 11) ^ (v8 >> 1)
        let v11: u64 = (v10 + 12) ^ (v9 >> 2)
        let v12: u64 = (v11 + 13) ^ (v10 >> 3)
        let v13: u64 = (v12 + 14) ^ (v11 >> 4)
        mut s = s + v13
        mut i = i + 4
    }
    mut r = s
}

fn mix(x: u64, y: u64) (r: u64) {
    let a: u64 = x / 8 + y % 16
    let b: u64 = a ^ (y >> 9)
    let c: u64 = b + u64(popcount(a))
    mut r = c * 5 + (b & 1023)
}

fn main() (r: i64) {
    let a: [u64] = make([u64], 64)
    let s: u64 = 88172645463325252
    for i in 0..64 {
        mut s = s ^ (s << 13)
        mut s = s ^ (s >> 7)
        mut s = s ^ (s << 17)
        mut a[i] = s
    }
    println(many(a) % 1000000007)
    println(mix(a[3], a[4]) % 1000000007)
    println(popcount(a[5]) + popcount(0) + popcount(0xffffffffffffffff))
    mut r = 0
}
END
PLACES_EXPECT="988942524
423992577
96"
if ! compile_asm "$TMPDIR/places.al" "$TMPDIR/places.dfasm" "$TMPDIR/compile.log"; then
    echo "FAIL: the program of many short-lived locals was not compiled"
    tail -5 "$TMPDIR/compile.log"
    FAIL=$((FAIL + 1))
else
    for opt in "" "--places=0" "--popcount=vector" "--registers=0" "--places=0 --popcount=vector --pipeline=0"; do
        rm -f "$TMPDIR/places.x"
        # shellcheck disable=SC2086
        if "$DFVM_AS" "$TMPDIR/places.dfasm" "$TMPDIR/places.x" --exec $TARGET_FLAGS $opt > "$TMPDIR/places.log" 2>&1 \
            && [ "$("$TMPDIR/places.x" 2>&1)" = "$PLACES_EXPECT" ]; then
            echo "PASS: many short-lived locals, ${opt:-as the assembler builds them}"
            PASS=$((PASS + 1))
        else
            echo "FAIL: many short-lived locals, ${opt:-as the assembler builds them}"
            tail -3 "$TMPDIR/places.log"
            "$TMPDIR/places.x" 2>&1 | head -3
            FAIL=$((FAIL + 1))
        fi
    done
    # --locals: with shared registers fewer locals of the kernel live in
    # memory than with a register for one local each (none on aarch64,
    # which has 15 registers for them)
    "$DFVM_AS" "$TMPDIR/places.dfasm" "$TMPDIR/places.x" --exec $TARGET_FLAGS --locals > "$TMPDIR/places.shared" 2>&1
    "$DFVM_AS" "$TMPDIR/places.dfasm" "$TMPDIR/places.x" --exec $TARGET_FLAGS --locals --places=0 > "$TMPDIR/places.plain" 2>&1
    shared=$(sed -n 's/.*: many: [0-9]* locals of whole numbers, [0-9]* in [0-9]* registers, \([0-9]*\) in memory$/\1/p' "$TMPDIR/places.shared" | head -1)
    plain=$(sed -n 's/.*: many: [0-9]* locals of whole numbers, [0-9]* in [0-9]* registers, \([0-9]*\) in memory$/\1/p' "$TMPDIR/places.plain" | head -1)
    ok=1
    [ -n "$shared" ] && [ -n "$plain" ] && [ "$shared" -lt "$plain" ] || ok=0
    case "$(uname -m)" in
        arm64 | aarch64) [ "$shared" = 0 ] || ok=0 ;;
    esac
    grep -q "^    [xr][a-z0-9]*: .* .*" "$TMPDIR/places.shared" || ok=0
    grep -q ": mix: " "$TMPDIR/places.shared" || ok=0
    if [ $ok -eq 1 ]; then
        echo "PASS: --locals: $shared locals of the kernel in memory with shared registers, $plain without"
        PASS=$((PASS + 1))
    else
        echo "FAIL: --locals: '$shared' locals of the kernel in memory with shared registers, '$plain' without"
        head -6 "$TMPDIR/places.shared"
        FAIL=$((FAIL + 1))
    fi
fi

# A local that is read before it is set is 0, in a register and in the
# frame, also when the memory of the frame held other numbers (dirty
# fills 2048 bytes of its frame with ones first); and a kernel that sets
# every local first does not need its frame cleared.  5 + 276 - 200.
cat > "$TMPDIR/zero.dfasm" << 'END'
.kernel @dirty
    ret r: i64
    local st: bytes 2048
    local p: i64
    local i: i64
    frame_new st
    pop_local p
    push_i64 0
    pop_local i
L1:
    push_local i
    push_i64 256
    i64.lt
    br_ifz L2
    push_local p
    push_local i
    push_i64 8
    i64.mul
    i64.add
    push_i64 -1
    i64.store
    push_local i
    push_i64 1
    i64.add
    pop_local i
    br L1
L2:
    push_local i
    ret
.endfunc
.kernel @reads
    ret r: i64
    local a0: i64
    local a1: i64
    local a2: i64
    local a3: i64
    local a4: i64
    local a5: i64
    local a6: i64
    local a7: i64
    local a8: i64
    local a9: i64
    local a10: i64
    local a11: i64
    local a12: i64
    local a13: i64
    local a14: i64
    local a15: i64
    local a16: i64
    local a17: i64
    local a18: i64
    local a19: i64
    local a20: i64
    local a21: i64
    local a22: i64
    local a23: i64
    local b: i64
    push_i64 5
    pop_local b
    push_local a0
    push_local a1
    i64.add
    push_local a2
    i64.add
    push_local a3
    i64.add
    push_local a4
    i64.add
    push_local a5
    i64.add
    push_local a6
    i64.add
    push_local a7
    i64.add
    push_local a8
    i64.add
    push_local a9
    i64.add
    push_local a10
    i64.add
    push_local a11
    i64.add
    push_local a12
    i64.add
    push_local a13
    i64.add
    push_local a14
    i64.add
    push_local a15
    i64.add
    push_local a16
    i64.add
    push_local a17
    i64.add
    push_local a18
    i64.add
    push_local a19
    i64.add
    push_local a20
    i64.add
    push_local a21
    i64.add
    push_local a22
    i64.add
    push_local a23
    i64.add
    push_local b
    i64.add
    ret
.endfunc
.kernel @sets
    ret r: i64
    local a0: i64
    local a1: i64
    local a2: i64
    local a3: i64
    local a4: i64
    local a5: i64
    local a6: i64
    local a7: i64
    local a8: i64
    local a9: i64
    local a10: i64
    local a11: i64
    local a12: i64
    local a13: i64
    local a14: i64
    local a15: i64
    local a16: i64
    local a17: i64
    local a18: i64
    local a19: i64
    local a20: i64
    local a21: i64
    local a22: i64
    local a23: i64
    push_i64 0
    pop_local a0
    push_i64 1
    pop_local a1
    push_i64 2
    pop_local a2
    push_i64 3
    pop_local a3
    push_i64 4
    pop_local a4
    push_i64 5
    pop_local a5
    push_i64 6
    pop_local a6
    push_i64 7
    pop_local a7
    push_i64 8
    pop_local a8
    push_i64 9
    pop_local a9
    push_i64 10
    pop_local a10
    push_i64 11
    pop_local a11
    push_i64 12
    pop_local a12
    push_i64 13
    pop_local a13
    push_i64 14
    pop_local a14
    push_i64 15
    pop_local a15
    push_i64 16
    pop_local a16
    push_i64 17
    pop_local a17
    push_i64 18
    pop_local a18
    push_i64 19
    pop_local a19
    push_i64 20
    pop_local a20
    push_i64 21
    pop_local a21
    push_i64 22
    pop_local a22
    push_i64 23
    pop_local a23
    push_local a0
    push_local a1
    i64.add
    push_local a2
    i64.add
    push_local a3
    i64.add
    push_local a4
    i64.add
    push_local a5
    i64.add
    push_local a6
    i64.add
    push_local a7
    i64.add
    push_local a8
    i64.add
    push_local a9
    i64.add
    push_local a10
    i64.add
    push_local a11
    i64.add
    push_local a12
    i64.add
    push_local a13
    i64.add
    push_local a14
    i64.add
    push_local a15
    i64.add
    push_local a16
    i64.add
    push_local a17
    i64.add
    push_local a18
    i64.add
    push_local a19
    i64.add
    push_local a20
    i64.add
    push_local a21
    i64.add
    push_local a22
    i64.add
    push_local a23
    i64.add
    ret
.endfunc
.func @main
    ret r: i64
    local x: i64
    call @dirty 0
    pop
    call @reads 0
    pop_local x
    call @dirty 0
    pop
    call @sets 0
    push_local x
    i64.add
    push_i64 200
    i64.sub
    ret
.endfunc
END
for opt in "" "--places=0"; do
    rm -f "$TMPDIR/zero.x"
    # shellcheck disable=SC2086
    "$DFVM_AS" "$TMPDIR/zero.dfasm" "$TMPDIR/zero.x" --exec $TARGET_FLAGS $opt > "$TMPDIR/zero.log" 2>&1
    "$TMPDIR/zero.x" > /dev/null 2>&1
    rc=$?
    if [ $rc -eq 81 ]; then
        echo "PASS: a local that is read before it is set is 0, ${opt:-with shared registers}"
        PASS=$((PASS + 1))
    else
        echo "FAIL: a local that is read before it is set is 0, ${opt:-with shared registers}: status $rc, not 81"
        tail -3 "$TMPDIR/zero.log"
        FAIL=$((FAIL + 1))
    fi
done
for opt in "--places=2" "--popcount=fast" "--locals=1" "--profile=lines"; do
    rm -f "$TMPDIR/zero.x"
    if "$DFVM_AS" "$TMPDIR/zero.dfasm" "$TMPDIR/zero.x" --exec $TARGET_FLAGS $opt > "$TMPDIR/zero.log" 2>&1 ||
        [ -e "$TMPDIR/zero.x" ] || ! grep -q "usage: dfvm-as" "$TMPDIR/zero.log"; then
        echo "FAIL: $opt is not refused with the usage"
        FAIL=$((FAIL + 1))
    else
        echo "PASS: $opt is refused with the usage"
        PASS=$((PASS + 1))
    fi
done

echo ""
echo "============================================"
echo "  Results: $PASS passed, $FAIL failed, $SKIP skipped"
echo "============================================"
exit $FAIL
