#!/bin/bash
# Check the numbers of examples/gemma_inference.al: the program is built
# by the compiler and the DFVM assembler, run on mock weights, and its
# output is compared byte for byte with examples/gemma_reference.py, which
# does the same arithmetic in Python.  The trace has one line for every
# forward pass with a checksum of all logits, so a single float that
# differs in a single bit is found.
#
# Needs python3 (for the mock weights and the reference); without it the
# check is skipped and the script exits 0.
#
# Environment:
#   ALANG_COMPILER, DFVM_AS, ALANG_LINK   see common.sh

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0

. "$ROOT/selfhost/tests/common.sh"

if ! command -v python3 > /dev/null 2>&1; then
    echo "SKIP: python3 not found (the mock weights and the reference need it)"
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
echo "  gemma_inference.al against its reference"
echo "============================================"
echo ""

# The example has the system call numbers of macOS.  On Linux x86-64 the
# copy that is built gets the numbers of that system.
src="$TMPDIR/gemma_inference.al"
if [ "$(uname -s)" = "Darwin" ]; then
    cp "$ROOT/examples/gemma_inference.al" "$src"
else
    sed -e 's/^let SC_READ: i64 = 3$/let SC_READ: i64 = 0/' \
        -e 's/^let SC_WRITE: i64 = 4$/let SC_WRITE: i64 = 1/' \
        -e 's/^let SC_OPEN: i64 = 5$/let SC_OPEN: i64 = 2/' \
        -e 's/^let SC_CLOSE: i64 = 6$/let SC_CLOSE: i64 = 3/' \
        "$ROOT/examples/gemma_inference.al" > "$src"
fi

weights="$TMPDIR/gemma_mock.bin"
if ! python3 "$ROOT/examples/gemma_mock_weights.py" --output "$weights" > "$TMPDIR/weights.log" 2>&1; then
    echo "FAIL: gemma_mock_weights.py did not write the weights"
    cat "$TMPDIR/weights.log"
    exit 1
fi

exe="$TMPDIR/gemma_inf"
build_exe "$src" "$exe" "$TMPDIR/build.log"
rc=$?
if [ $rc -ne 0 ]; then
    echo "FAIL: gemma_inference.al was not built (status $rc)"
    tail -5 "$TMPDIR/build.log"
    exit 1
fi

# check NAME PROMPT [trace]
check() {
    local name="$1" prompt="$2" trace="${3:-}"
    local want="$TMPDIR/$name.want" got="$TMPDIR/$name.got"
    if [ -n "$trace" ]; then
        python3 "$ROOT/examples/gemma_reference.py" --trace "$weights" "$prompt" > "$want" 2> "$want.err"
        "$exe" "$weights" "$prompt" trace > "$got" 2> "$got.err" < /dev/null
    else
        python3 "$ROOT/examples/gemma_reference.py" "$weights" "$prompt" > "$want" 2> "$want.err"
        "$exe" "$weights" "$prompt" > "$got" 2> "$got.err" < /dev/null
    fi
    local rc=$?
    if [ $rc -ne 0 ]; then
        echo "FAIL: $name - the program ended with status $rc"
        FAIL=$((FAIL + 1))
    elif ! [ -s "$want" ]; then
        echo "FAIL: $name - the reference printed nothing"
        FAIL=$((FAIL + 1))
    elif cmp -s "$want" "$got"; then
        echo "PASS: $name ($(grep -c '^pos ' "$got") forward passes compared, $(wc -c < "$got" | tr -d ' ') bytes)"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name - the output differs from the reference at: $(cmp "$want" "$got" 2>&1 | head -1)"
        FAIL=$((FAIL + 1))
    fi
}

check "trace_hello" "hello" trace
check "trace_sentence" "The quick brown fox" trace
check "text_hello" "hello"

echo ""
echo "============================================"
echo "  Results: $PASS passed, $FAIL failed"
echo "============================================"
if [ $FAIL -gt 0 ]; then
    exit 1
fi
exit 0
