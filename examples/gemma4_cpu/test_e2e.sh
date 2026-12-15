#!/bin/bash
# End-to-end test for pure alang Gemma-4 inference
# Tests both E2B and E4B models
# Uses model path patching to work around argv corruption bug
set -e

ALANG_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ALANG_DIR"

PASS=0
FAIL=0

# Find model paths
E2B_PATH=$(find ~/.cache/huggingface/hub/models--google--gemma-4-E2B/snapshots -name model.safetensors 2>/dev/null | head -1)
E4B_PATH=$(find ~/.cache/huggingface/hub/models--google--gemma-4-E4B/snapshots -name model.safetensors 2>/dev/null | head -1)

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
    
    echo "  Building with patched model path..."
    bash examples/gemma4_cpu/build_pure_alang.sh "$model_path" $flags 2>&1 | tail -1
    
    echo "  Running inference (timeout 600s, memory limit 16GB)..."
    local output
    output=$(ulimit -v 16777216 2>/dev/null; timeout 600 /tmp/gemma_pure_alang 2>&1 | tail -1)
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

# Run tests
run_test "$E2B_PATH" "9079 236761 108" "E2B (The capital of France is)"
run_test "$E4B_PATH" "496 3207 600" "E4B (The capital of France is)" "--e4b"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
if [ "$FAIL" -gt 0 ]; then
    exit 1
fi
