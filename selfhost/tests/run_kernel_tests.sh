#!/bin/bash
# Kernel functions (.kernel in DFVM assembly, `kernel fn` in alang;
# dfvm/ASSEMBLY.md and SYNTAX.md, "Kernel functions"):
#   - every vector instruction on fixed data, against the bits that
#     selfhost/tests/kernel_tests.py computes (kernel_tests.py ops);
#   - random functions written both as .func and as .kernel give the same
#     results and leave the same memory (kernel_tests.py random, for every
#     seed of KERNEL_SEEDS);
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
    local label="$1" opt="$2" asm kind name exe
    for asm in "$TMPDIR/ops.dfasm" "$TMPDIR"/r*/random.dfasm "$TMPDIR/kernels_check.dfasm"; do
        [ -s "$asm" ] || continue
        case "$asm" in
            */ops.dfasm) kind=ops; name="vector instructions" ;;
            */random.dfasm) kind=pairs; name="random functions, seed ${asm#$TMPDIR/r}"; name="${name%/random.dfasm}" ;;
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
