#!/bin/bash
# The tokenizer and the chat of gemma4_fast (examples/gemma4_cpu/fast/test_chat.py).
#
#   bash examples/gemma4_cpu/fast/test_chat.sh
#
# Runs test_chat.py with a small tokenizer it makes, then with the
# tokenizer.json of every Gemma 4 model in the Hugging Face cache (E2B and
# E4B have slightly different ones).  Needs python3 with numpy and
# tokenizers.  ALANG_COMPILER and DFVM_AS as for build.sh.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if ! python3 -c "import numpy, tokenizers" 2> /dev/null; then
    echo "SKIP: python3 with numpy and tokenizers is needed"
    exit 0
fi
bash "$ROOT/examples/gemma4_cpu/fast/build.sh" "$WORK/gemma4_fast" > "$WORK/build.log" 2>&1 || {
    cat "$WORK/build.log"
    echo "FAIL: build"
    exit 1
}
STATUS=0
python3 "$ROOT/examples/gemma4_cpu/fast/test_chat.py" "$WORK/gemma4_fast" || STATUS=1
HUB="${HF_HOME:-$HOME/.cache/huggingface}/hub"
for m in "$HUB"/models--google--gemma-4-*/snapshots/*/tokenizer.json; do
    [ -f "$m" ] || continue
    echo "with $m"
    python3 "$ROOT/examples/gemma4_cpu/fast/test_chat.py" "$WORK/gemma4_fast" "$m" || STATUS=1
done
exit $STATUS
