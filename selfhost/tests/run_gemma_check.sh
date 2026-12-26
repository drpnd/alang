#!/bin/bash
# Check the numbers of examples/llm/gemma4/plain/gemma_inference.al: the
# program is built by the compiler and the DFVM assembler, run on mock
# weights, and its output is compared byte for byte with
# examples/llm/gemma4/plain/gemma_reference.py, which does the same
# arithmetic in Python.  The trace has one line for every forward pass
# with a checksum of all logits, so a single float that differs in a
# single bit is found.
#
# gemma_inference_vec.al, the copy of the program that computes with the
# vector kernels, is checked in the same way against gemma_reference.py
# --kernels.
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

ALANG_CPU_LIMIT=unlimited      # the engine runs on all processors for long
. "$ROOT/selfhost/tests/common.sh"

if ! command -v python3 > /dev/null 2>&1; then
    echo "SKIP: python3 not found (the mock weights and the reference need it)"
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
echo "  gemma_inference.al and gemma_inference_vec.al"
echo "  against their reference"
echo "============================================"
echo ""

weights="$TMPDIR/gemma_mock.bin"
if ! python3 "$ROOT/examples/llm/gemma4/plain/gemma_mock_weights.py" --output "$weights" > "$TMPDIR/weights.log" 2>&1; then
    echo "FAIL: gemma_mock_weights.py did not write the weights"
    cat "$TMPDIR/weights.log"
    exit 1
fi

# build NAME [REFERENCE_OPTION]
# Builds examples/llm/gemma4/plain/NAME.al; the checks that follow run it
# and compare with gemma_reference.py REFERENCE_OPTION.  The examples make
# their system calls by name, so the same file is built on every system.
build() {
    exe="$TMPDIR/$1"
    REF_OPTION="${2:-}"
    build_exe "$ROOT/examples/llm/gemma4/plain/$1.al" "$exe" "$TMPDIR/$1.build.log"
    local rc=$?
    if [ $rc -ne 0 ]; then
        echo "FAIL: $1.al was not built (status $rc)"
        tail -5 "$TMPDIR/$1.build.log"
        exit 1
    fi
}

# check NAME PROMPT [trace]
check() {
    local name="$1" prompt="$2" trace="${3:-}"
    local want="$TMPDIR/$name.want" got="$TMPDIR/$name.got"
    if [ -n "$trace" ]; then
        python3 "$ROOT/examples/llm/gemma4/plain/gemma_reference.py" $REF_OPTION --trace "$weights" "$prompt" > "$want" 2> "$want.err"
        "$exe" "$weights" "$prompt" trace > "$got" 2> "$got.err" < /dev/null
    else
        python3 "$ROOT/examples/llm/gemma4/plain/gemma_reference.py" $REF_OPTION "$weights" "$prompt" > "$want" 2> "$want.err"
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

build gemma_inference
check "trace_hello" "hello" trace
check "trace_sentence" "The quick brown fox" trace
check "text_hello" "hello"

echo ""
echo "--- gemma_inference_vec.al (vector kernels) ---"
build gemma_inference_vec --kernels
check "vec_trace_hello" "hello" trace
check "vec_trace_sentence" "The quick brown fox" trace
check "vec_text_hello" "hello"

echo ""
echo "============================================"
echo "  Results: $PASS passed, $FAIL failed"
echo "============================================"
if [ $FAIL -gt 0 ]; then
    exit 1
fi
exit 0
