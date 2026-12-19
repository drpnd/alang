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
#   - the vector loops of examples/kernels.al are counted loops;
#   - wrong .loop and .bound lines are refused;
#   - the kernels of examples/kernels.al, written in alang, give the bits
#     of the assembler's kernels (examples/kernels_check.al);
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
done
if ! compile_asm "$ROOT/examples/kernels_check.al" "$TMPDIR/kernels_check.dfasm" "$TMPDIR/compile.log"; then
    echo "FAIL: examples/kernels_check.al was not compiled"
    tail -5 "$TMPDIR/compile.log"
    FAIL=$((FAIL + 1))
fi

# verdict NAME KIND OUT: KIND ops (OUT against ops.expect), pairs (the
# results of the random functions) or check (examples/kernels_check.al)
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
        echo "PASS: the vector loops of examples/kernels.al are counted loops, $1"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $n of the 13 vector loops of examples/kernels.al are counted loops, $1"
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
            *) kind=check; name="examples/kernels.al" ;;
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
if command -v deno > /dev/null 2>&1; then
    run_web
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

echo ""
echo "============================================"
echo "  Results: $PASS passed, $FAIL failed, $SKIP skipped"
echo "============================================"
exit $FAIL
