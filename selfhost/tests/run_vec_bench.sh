#!/bin/bash
# The speed of a matrix times a vector, with and without the vector
# kernels: builds selfhost/tests/vec_bench.al and prints the time of one
# multiply-add for the loop written in alang and for the kernel
# __vec_dot_bf16_f32.  This is a measurement, not a test: it fails only
# when the program cannot be built or the two ways give different sums.
#
# Usage:
#   ./selfhost/tests/run_vec_bench.sh [ROWS COLS]
#
# The default is 6144 rows of 1536 bf16 weights, one matrix of the MLP of
# Gemma 4 E2B.
#
# Environment:
#   ALANG_COMPILER, DFVM_AS   see common.sh
#   VEC_BENCH_LOOP_PASSES     how often the loop computes the product
#                             (default: about 40 million multiply-adds)
#   VEC_BENCH_KERNEL_PASSES   how often the kernel does (default: about
#                             20,000 million multiply-adds, a second or
#                             two)

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

ALANG_CPU_LIMIT=unlimited      # the engine runs on all processors for long
. "$ROOT/selfhost/tests/common.sh"

ROWS="${1:-6144}"
COLS="${2:-1536}"
LOOP_PASSES="${VEC_BENCH_LOOP_PASSES:-$((40000000 / (ROWS * COLS) + 1))}"
KERNEL_PASSES="${VEC_BENCH_KERNEL_PASSES:-$((20000000000 / (ROWS * COLS) + 1))}"

if ! use_compiler; then
    echo "FAIL: could not build the compiler (L1) with the seed"
    exit 1
fi
cd "$ROOT"

if ! use_dfvm_as "$TMPDIR"; then
    echo "FAIL: could not build the DFVM assembler (selfhost/dfvm_as.al)"
    exit 1
fi

asm="$TMPDIR/vec_bench.dfasm"
if ! compile_asm "$ROOT/selfhost/tests/vec_bench.al" "$asm" "$TMPDIR/compile.log"; then
    echo "FAIL: vec_bench.al was not compiled"
    tail -5 "$TMPDIR/compile.log"
    exit 1
fi

# seconds COMMAND...   the wall-clock time of the command; what it prints
# goes to $TMPDIR/out
seconds() {
    local TIMEFORMAT=%R
    { time "$@" > "$TMPDIR/out" 2> /dev/null < /dev/null; } 2>&1
}

# per_op TOTAL SETUP PASSES   nanoseconds for one multiply-add
per_op() {
    awk -v t="$1" -v s="$2" -v p="$3" -v n="$((ROWS * COLS))" \
        'BEGIN { d = t - s; if (d < 0) d = 0; printf "%.3f", d * 1e9 / (p * n) }'
}

echo "A matrix of $ROWS x $COLS bf16 weights times a vector ($((ROWS * COLS)) multiply-adds)"
echo ""

FAIL=0
LOOP_NS=""
LOOP_SUM=""

# measure LABEL SIMD_OPTION
measure() {
    local label="$1" opt="$2"
    local exe="$TMPDIR/vec_bench$opt"
    if ! "$DFVM_AS" "$asm" "$exe" --exec $TARGET_FLAGS $opt > "$TMPDIR/as.log" 2>&1; then
        echo "FAIL: $label - dfvm-as did not write the program"
        FAIL=1
        return
    fi
    local t_setup t_loop t_kernel ns sum
    # The first start of a program that was just written takes longer
    # (macOS checks its signature then), so it is not one of the timed
    # runs.
    "$exe" setup 1 1 1 > /dev/null 2>&1 < /dev/null
    t_setup=$(seconds "$exe" setup "$ROWS" "$COLS" 1)
    if [ -z "$LOOP_NS" ]; then
        t_loop=$(seconds "$exe" loop "$ROWS" "$COLS" "$LOOP_PASSES")
        LOOP_SUM=$(cat "$TMPDIR/out")
        LOOP_NS=$(per_op "$t_loop" "$t_setup" "$LOOP_PASSES")
        echo "  loop in alang:        $LOOP_NS ns for one multiply-add"
    fi
    t_kernel=$(seconds "$exe" kernel "$ROWS" "$COLS" "$KERNEL_PASSES")
    sum=$(cat "$TMPDIR/out")
    ns=$(per_op "$t_kernel" "$t_setup" "$KERNEL_PASSES")
    echo "  kernel, $label: $ns ns ($(awk -v a="$LOOP_NS" -v b="$ns" 'BEGIN { if (b > 0) printf "%.0f", a / b; else printf "?" }') times as fast)"
    # The loop adds doubles and the kernel floats of 4 bytes, so the two
    # sums may differ in their last digits.
    if ! awk -v a="$sum" -v b="$LOOP_SUM" 'BEGIN { d = a - b; if (d < 0) d = -d; m = b < 0 ? -b : b; exit !(a != "" && d <= 2 + m / 10000) }'; then
        echo "FAIL: $label - the kernel printed '$sum', the loop '$LOOP_SUM'"
        FAIL=1
    fi
}

case "$(uname -m)" in
    x86_64 | amd64)
        measure "--simd=sse2" "--simd=sse2"
        # the program picks AVX2 by itself when the processor has it
        measure "--simd=auto" "--simd=auto"
        ;;
    *)
        measure "NEON       " ""
        ;;
esac

echo ""
echo "The sum of the product times 1000: $LOOP_SUM"
[ $FAIL -eq 0 ]
