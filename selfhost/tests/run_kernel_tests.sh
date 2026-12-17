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
#     of the assembler's kernels (examples/kernels_check.al).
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
    echo "FAIL: could not build L1 with the bootstrap compiler"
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

echo ""
echo "============================================"
echo "  Results: $PASS passed, $FAIL failed, $SKIP skipped"
echo "============================================"
exit $FAIL
