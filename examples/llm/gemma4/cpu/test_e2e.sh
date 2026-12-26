#!/bin/bash
# gemma4_fast on the real Gemma 4 E2B and E4B files: the tokens after
# "The capital of France is" must be those of examples/gemma4_cpu/test_e2e.sh
# (the first engine, at the tag c-bootstrap), and the speeds are printed.
#
#   bash examples/llm/gemma4/cpu/test_e2e.sh
#
# Environment:
#   ALANG_COMPILER, DFVM_AS   the tools, as for build.sh
#   GEMMA_E2B, GEMMA_E4B      the model.safetensors files (default: the
#                             Hugging Face cache, as examples/gemma4_cpu/test_e2e.sh)
#   GEMMA_BENCH=N             also generate N tokens for each model and
#                             print the speed (N = 0: no such run)
#   GEMMA_WORKERS="6 12 18"   run the bench with each number of workers

ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PASS=0
FAIL=0
SKIP=0

bash "$ROOT/examples/llm/gemma4/cpu/build.sh" "$WORK/gemma4_fast" || {
    echo "FAIL: build"
    exit 1
}

E2B="${GEMMA_E2B:-$(find ~/.cache/huggingface/hub/models--google--gemma-4-E2B/snapshots -name model.safetensors 2> /dev/null | head -1)}"
E4B="${GEMMA_E4B:-$(find ~/.cache/huggingface/hub/models--google--gemma-4-E4B/snapshots -name model.safetensors 2> /dev/null | head -1)}"

# run LABEL MODEL EXPECTED
run() {
    echo "=== $1 ==="
    if [ ! -f "$2" ]; then
        echo "SKIP: no model at '$2'"
        SKIP=$((SKIP + 1))
        return
    fi
    local out
    out=$("$WORK/gemma4_fast" "$2" 2> "$WORK/err" | tail -1)
    cat "$WORK/err"
    echo "  output:   $out"
    echo "  expected: $3"
    if [ "$out" = "$3" ]; then
        echo "PASS: $1"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $1"
        FAIL=$((FAIL + 1))
    fi
    if [ "${GEMMA_BENCH:-0}" -gt 0 ]; then
        for w in ${GEMMA_WORKERS:-0}; do
            local opt=""
            [ "$w" != 0 ] && opt="--workers $w"
            echo "  bench: $GEMMA_BENCH tokens, workers ${w/#0/all}"
            "$WORK/gemma4_fast" "$2" --tokens "$GEMMA_BENCH" $opt 2>&1 | sed 's/^/    /'
        done
    fi
}

run "E2B (The capital of France is)" "$E2B" "9079 236761 108"
run "E4B (The capital of France is)" "$E4B" "496 3207 600"

echo ""
echo "=== Results: $PASS passed, $FAIL failed, $SKIP skipped ==="
[ "$FAIL" -eq 0 ]
