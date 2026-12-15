#!/bin/bash
ulimit -v 16777216 2>/dev/null || true
# End-to-end test for Gemma-4 E2B inference using pure alang
# Verifies that the first 4 generated tokens match the C++ reference
set -e
ulimit -v 16777216 2>/dev/null || true

ALANG_DIR="$(cd "$(dirname "$0")/../../.." && pwd)"
MODEL_PATH="${1:-}"

# Check for model file
if [ -z "$MODEL_PATH" ]; then
    # Try default HuggingFace cache location
    MODEL_PATH="$HOME/.cache/huggingface/hub/models--google--gemma-4-E2B/snapshots/433813a669639fd7eaa83155828e9000ed357d53/model.safetensors"
fi

if [ ! -f "$MODEL_PATH" ]; then
    echo "SKIP: Model file not found at $MODEL_PATH"
    echo "Usage: $0 <model.safetensors>"
    exit 0
fi

echo "=== Building pure alang inference ==="
cd "$ALANG_DIR"

# Detect platform
if [ "$(uname)" = "Darwin" ]; then
    bash examples/gemma4_cpu/build_pure_alang.sh 2>&1 | tail -1
    BINARY="/tmp/gemma_pure_alang"
    RUNNER=""
else
    bash examples/gemma4_cpu/build_pure_alang_linux.sh 2>&1 | tail -1
    BINARY="/tmp/gemma_pure_alang"
    RUNNER="qemu-aarch64"
fi

echo "=== Running E2B inference ==="
OUTPUT=$($RUNNER timeout 600 "$BINARY" "$MODEL_PATH" 2>&1)
echo "$OUTPUT"

# Extract tokens (format: T:184 T:3910 T:531 T:974 ...)
TOKENS=$(echo "$OUTPUT" | grep -o 'T:[0-9]*' | sed 's/T://g' | tr '\n' ' ')
echo "Generated tokens: $TOKENS"

# Expected first 4 tokens (from C++ reference)
EXPECTED="184 3910 531 974"

# Check first 4 tokens
FIRST4=$(echo "$TOKENS" | awk '{print $1, $2, $3, $4}')
if [ "$FIRST4" = "$EXPECTED" ]; then
    echo "PASS: First 4 tokens match C++ reference ($EXPECTED)"
    exit 0
else
    echo "FAIL: First 4 tokens ($FIRST4) don't match expected ($EXPECTED)"
    exit 1
fi
