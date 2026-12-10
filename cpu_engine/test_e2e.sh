#!/bin/bash
# End-to-end test for pure alang Gemma-4 inference
# Tests both E2B and E4B models
set -e
ulimit -v 16777216 2>/dev/null || true

ALANG_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ALANG_DIR"

echo "=== Building pure alang inference ==="
bash cpu_engine/build_pure_alang.sh 2>&1 | tail -1

PASS=0
FAIL=0

run_test() {
    local model_path="$1"
    local expected="$2"
    local label="$3"
    local flags="$4"
    
    echo "=== Testing $label ==="
    if [ ! -f "$model_path" ]; then
        echo "SKIP: Model not found at $model_path"
        return
    fi
    
    local output
    output=$(timeout 600 /tmp/gemma_pure_alang "$model_path" $flags 2>&1 | tail -1)
    echo "  Output:   $output"
    echo "  Expected: $expected"
    
    if [ "$output" = "$expected" ]; then
        echo "  PASS"
        PASS=$((PASS + 1))
    else
        echo "  FAIL"
        FAIL=$((FAIL + 1))
    fi
}

# Find model paths
E2B_PATH=$(find ~/.cache/huggingface/hub/models--google--gemma-4-E2B/snapshots -name model.safetensors 2>/dev/null | head -1)
E4B_PATH=$(find ~/.cache/huggingface/hub/models--google--gemma-4-E4B/snapshots -name model.safetensors 2>/dev/null | head -1)

# Run tests
run_test "$E2B_PATH" "9079 236761 108" "E2B (The capital of France is)"
run_test "$E4B_PATH" "496 3207 600" "E4B (The capital of France is)" "--e4b"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
