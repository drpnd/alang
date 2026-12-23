#!/bin/bash
# The LLM library (lib/llm): its CPU engine, tokenizers and turns.
#
#   bash lib/llm/tests/run.sh [PORT]
#
# 1. gemma4_fast on the mock models of Gemma 4 E2B and E4B against the
#    numpy reference, which also makes 8-bit weights as the kernels do
#    (examples/gemma4_cpu/fast/test_mock.sh).
# 2. The engine against Hugging Face's transformers: hf_model.py makes a
#    tiny model of every family the engine knows (the shapes of Gemma 4
#    E2B, E4B, 12B, 26B-A4B and 31B, GLM-5 with and without groups of
#    experts, DeepSeek-V3 and V3.2, GLM-4.5, Llama, Llama 3, Mistral,
#    Qwen 2 and 3) and says what transformers computes with it; examples/llm
#    --bf16 must give the same tokens and, to 2e-4, the same logits, at
#    every position.  Some of them again one token at a time, with other
#    numbers of workers and the kernels written in alang, from a model in
#    parts, from f32 and f16 files, and from fp8 files with every expert
#    in tensors of its own, as GLM-5.3 is published.
# 3. The 8-bit weights (the default) on those models: the same bytes with
#    --batch 1, three workers and --alang-kernels, and the largest logits
#    of the prompt within 50% of the reference (the rounding to 8 bits
#    moves the logits of a model of 64 numbers a token that far; a wrong
#    matrix moves them much further).
# 4. The byte-level tokenizer against the tokenizers library
#    (tokenizer_check.py), the turns of --chat and the server for GLM,
#    Qwen and Llama 3 (chat_check.py; the server listens on PORT, 18471),
#    and Gemma's tokenizer and turns
#    (examples/gemma4_cpu/fast/test_chat.sh).
#
# Needs python3 with numpy, torch, transformers (5.12 or newer) and
# tokenizers; without them the script says so and ends with 0.
# ALANG_COMPILER and DFVM_AS as for examples/llm/build.sh.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
T="$ROOT/lib/llm/tests"
PORT="${1:-18471}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PASS=0
FAIL=0

if ! python3 -c "import numpy, torch, tokenizers, transformers; transformers.GlmMoeDsaConfig; transformers.Gemma4TextConfig" 2> /dev/null; then
    echo "SKIP: python3 with numpy, torch, tokenizers and transformers (with Gemma 4 and GLM-5) is needed"
    exit 0
fi
bash "$ROOT/examples/llm/build.sh" "$WORK/llm" > "$WORK/build.log" 2>&1 || {
    cat "$WORK/build.log"
    echo "FAIL: build"
    exit 1
}

pass() { echo "PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL: $1"; FAIL=$((FAIL + 1)); }

# sub NAME COMMAND...: a script that prints PASS and FAIL lines of its own
sub() {
    local name="$1"
    shift
    "$@" > "$WORK/sub.log" 2>&1
    local st=$?
    grep -E "^(PASS|FAIL|SKIP)" "$WORK/sub.log"
    PASS=$((PASS + $(grep -c "^PASS" "$WORK/sub.log")))
    FAIL=$((FAIL + $(grep -c "^FAIL" "$WORK/sub.log")))
    if [ $st -ne 0 ] && ! grep -q "^FAIL" "$WORK/sub.log"; then
        tail -5 "$WORK/sub.log"
        fail "$name ended with $st"
    fi
}

PROMPT="2,5,9,100,7,3,44,45,46,47,48,49,50,51"

# make PRESET [options of hf_model.py]: the model and its reference in $M
make() {
    M="$WORK/$1"
    rm -rf "$M"
    if ! (cd "$WORK" && python3 "$T/hf_model.py" "$@" --prompt "$PROMPT" --tokens 10 > "$WORK/make.log" 2>&1 < /dev/null); then
        mv "$WORK/make.log" "$WORK/make.err"
        python3 "$T/hf_model.py" "$1" "$M" --prompt "$PROMPT" --tokens 10 > "$WORK/make.log" 2>&1 < /dev/null
    fi
    [ -f "$M/trace.txt" ] || { tail -3 "$WORK/make.log"; return 1; }
}

# exact LABEL [options of the program]: --bf16 against the reference in $M
exact() {
    local label="$1"
    shift
    if ! "$WORK/llm" "$M" --bf16 --trace --tokens 10 --prompt "$PROMPT" --logits "$M/got.f32" "$@" > "$M/got.txt" 2> "$M/got.err"; then
        fail "$label - $(tail -1 "$M/got.err")"
        return
    fi
    if out=$(python3 "$T/hf_compare.py" "$M/trace.txt" "$M/got.txt" "$M/logits.f32" "$M/got.f32"); then
        pass "$label - $(echo "$out" | tail -1)"
    else
        echo "$out" | head -5
        fail "$label"
    fi
}

# eight LABEL: the 8-bit weights on the model in $M
eight() {
    local label="$1" f="$M/q8"
    "$WORK/llm" "$M" --trace --tokens 10 --prompt "$PROMPT" > "$f.txt" 2> "$f.err" || { fail "$label, 8-bit - $(tail -1 "$f.err")"; return; }
    "$WORK/llm" "$M" --trace --tokens 10 --prompt "$PROMPT" --batch 1 > "$f.b1" 2>> "$f.err"
    "$WORK/llm" "$M" --trace --tokens 10 --prompt "$PROMPT" --workers 3 --batch 5 > "$f.w3" 2>> "$f.err"
    "$WORK/llm" "$M" --trace --tokens 10 --prompt "$PROMPT" --alang-kernels > "$f.ak" 2>> "$f.err"
    for v in b1 w3 ak; do
        if ! cmp -s "$f.txt" "$f.$v"; then
            fail "$label, 8-bit - other numbers with ${v/b1/--batch 1}"
            diff "$f.txt" "$f.$v" | head -3
            return
        fi
    done
    if out=$(python3 "$T/hf_compare.py" "$M/trace.txt" "$f.txt" --rtol 0.5 --prompt 14); then
        pass "$label, 8-bit - $(echo "$out" | tail -1)"
    else
        echo "$out" | head -5
        fail "$label, 8-bit"
    fi
}

echo "== gemma4_fast on the mock models"
sub "test_mock.sh" bash "$ROOT/examples/gemma4_cpu/fast/test_mock.sh"

echo "== the engine against transformers"
for p in gemma4-e2b gemma4-e4b gemma4-12b gemma4-26b gemma4-31b glm5 glm5-groups deepseek-v32 deepseek-v3 \
         deepseek-v3-plain glm4 llama llama3 llama-biases mistral qwen2 qwen3; do
    if ! make "$p" "$WORK/$p"; then
        fail "$p - hf_model.py"
        continue
    fi
    exact "$p"
    eight "$p"
done
for p in gemma4-e2b gemma4-26b glm5 qwen3; do
    make "$p" "$WORK/$p" --seed 3 || { fail "$p - hf_model.py"; continue; }
    exact "$p, a token at a time, 3 workers, the kernels in alang" --batch 1 --workers 3 --alang-kernels
    exact "$p, blocks of 5, one worker" --batch 5 --workers 1
    make "$p" "$WORK/$p" --parts 3 --f32 || { fail "$p - hf_model.py"; continue; }
    exact "$p, f32 in 3 files"
    make "$p" "$WORK/$p" --f16 || { fail "$p - hf_model.py"; continue; }
    exact "$p, f16"
done
for p in glm5 glm5-groups glm4 deepseek-v32; do
    make "$p" "$WORK/$p" --fp8 --parts 4 || { fail "$p - hf_model.py"; continue; }
    exact "$p, fp8 with the scales of its blocks, an expert a tensor, 4 files"
    eight "$p, fp8"
done

echo "== tokenizers and turns"
sub "tokenizer_check.py" python3 "$T/tokenizer_check.py" "$WORK/llm"
sub "chat_check.py" python3 "$T/chat_check.py" "$WORK/llm" "$PORT"
sub "test_chat.sh" bash "$ROOT/examples/gemma4_cpu/fast/test_chat.sh"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
