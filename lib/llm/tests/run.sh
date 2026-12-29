#!/bin/bash
# The LLM library (lib/llm): its engines, tokenizers and turns.
#
#   bash lib/llm/tests/run.sh [PORT] [--cuda]
#
# 1. gemma4_fast on the mock models of Gemma 4 E2B and E4B against the
#    numpy reference, which also makes 8-bit weights as the kernels do
#    (examples/llm/gemma4/cpu/test_mock.sh).
# 2. The engine against Hugging Face's transformers: hf_model.py makes a
#    tiny model of every family the engine knows (the shapes of Gemma 4
#    E2B, E4B, 12B, 26B-A4B and 31B, GLM-5 with and without groups of
#    experts, DeepSeek-V3 and V3.2, GLM-4.5, Llama, Llama 3, Mistral,
#    Qwen 2, 3 and 3.5) and says what transformers computes with it; examples/llm
#    --bf16 --cache f32 must give the same tokens and, to 2e-4, the same
#    logits, at every position.  With the cache of bf16 (the default) the
#    same against transformers with every key and value rounded to bf16
#    (trace-kv16.txt), to 1e-2: a key that lies near the middle between
#    two bf16 numbers rounds one way in the engine and the other in
#    transformers, and moves a logit of these tiny models by up to a few
#    in a thousand.  Some of them again one token at a time, with other
#    numbers of workers and the kernels written in alang, from a model in
#    parts, from f32 and f16 files, and from fp8 files with every expert
#    in tensors of its own, as GLM-5.3 is published; Qwen 3.5 with a
#    prompt of 150 tokens (its linear attention over several of the
#    reference's pieces of 64); Gemma 4 with a prompt of 150 tokens, many
#    times its window of 8 (the caches of the local layers move down
#    every few blocks, lib/llm/cache.al).
# 3. The 8-bit weights (the default) on those models: the same bytes with
#    --batch 1, three workers and --alang-kernels, and the largest logits
#    of the prompt within 50% of the reference (the rounding to 8 bits
#    moves the logits of a model of 64 numbers a token that far; a wrong
#    matrix moves them much further).
#    And from the store (lib/store.al): the folder of a model linked into
#    one with dfvm-store put --link, and copied into one, read by its name.
#    And GGUF files of llama.cpp (gguf_model.py writes them as its
#    convert_hf_to_gguf.py and llama-quantize do): Muse Glimmer and Gemma
#    4 E2B, E4B, 12B and 31B with matrices in f32, f16, bf16, Q8_0, Q4_0,
#    Q4_K, Q6_K and Q4_K_M's mix, against transformers with the weights
#    the file stands for: with --bf16 --cache f32 every logit to 2e-4;
#    by the kernels of the blocks (the default) the same bytes for every
#    block size and number of workers, and the logits of the prompt within
#    50%; and the tokenizer that a GGUF file has in its settings against
#    the tokenizers library.
# 4. The engine on Apple's GPU (--backend mlx), when the program has it
#    (macOS with MLX: lib/llm/build.sh): every family it runs on its tiny
#    model in f32 files with --bf16 --cache f32, whose products stay f32,
#    against transformers to 2e-4, in blocks of 3 and 5 too (the windows
#    of the local layers); with the cache of bf16, whose attention takes
#    the queries as bf16 too, the logits of the prompt within 20% of
#    trace-kv16.txt (a tiny model's logits move that far); the 8-bit
#    weights on the bf16 files as in 3; the servers of Qwen 3.5 and Gemma
#    4 going back on the GPU (chat_check.py --back, with --cache f32); and
#    the models with experts or latent attention refused with a message.
# 5. The engine on NVIDIA's GPU (--backend cuda), where there is one
#    (Linux with NVIDIA's driver and tools/cuda's relay): see cuda_tests
#    below.  --cuda runs these alone.
# 6. The byte-level tokenizer against the tokenizers library
#    (tokenizer_check.py), the turns of --chat and the server for GLM,
#    Qwen and Llama 3 (chat_check.py; the server listens on PORT, 18471),
#    and Gemma's tokenizer and turns
#    (examples/llm/gemma4/cpu/test_chat.sh).
#
# Needs python3 with numpy, torch, transformers (5.12 or newer) and
# tokenizers; without them the script says so and ends with 0.
# ALANG_COMPILER and DFVM_AS as for examples/llm/build.sh.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
T="$ROOT/lib/llm/tests"
PORT="${1:-18471}"
[ "$PORT" = "--cuda" ] && PORT=18471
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

# blocks LABEL: the kernels of the blocks of the GGUF file $M/model.gguf
# (the default): the same bytes with --batch 1, three workers and
# --alang-kernels, and the logits of the prompt within 50% of the
# reference
blocks() {
    local label="$1" g="$M/model.gguf" f="$M/blk"
    "$WORK/llm" "$g" --trace --tokens 10 --prompt "$PROMPT" > "$f.txt" 2> "$f.err" || { fail "$label - $(tail -1 "$f.err")"; return; }
    "$WORK/llm" "$g" --trace --tokens 10 --prompt "$PROMPT" --batch 1 > "$f.b1" 2>> "$f.err"
    "$WORK/llm" "$g" --trace --tokens 10 --prompt "$PROMPT" --workers 3 --batch 5 > "$f.w3" 2>> "$f.err"
    "$WORK/llm" "$g" --trace --tokens 10 --prompt "$PROMPT" --alang-kernels > "$f.ak" 2>> "$f.err"
    for v in b1 w3 ak; do
        if ! cmp -s "$f.txt" "$f.$v"; then
            fail "$label - other numbers with ${v/b1/--batch 1}"
            diff "$f.txt" "$f.$v" | head -3
            return
        fi
    done
    if out=$(python3 "$T/hf_compare.py" "$M/trace.txt" "$f.txt" --rtol 0.5 --prompt 14); then
        pass "$label - $(echo "$out" | tail -1)"
    else
        echo "$out" | head -5
        fail "$label"
    fi
}

# exact LABEL [options of the program]: --bf16 --cache f32 against the
# reference in $M (the model is $M, or what MODEL names)
exact() {
    local label="$1"
    shift
    if ! "$WORK/llm" "${MODEL:-$M}" --bf16 --cache f32 --trace --tokens 10 --prompt "$PROMPT" --logits "$M/got.f32" "$@" > "$M/got.txt" 2> "$M/got.err"; then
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

# kv16 LABEL [options of the program]: --bf16 with the cache of bf16
# against the reference whose keys and values are rounded to bf16 (with
# KV16_PROMPT=N the largest logits of the N positions of the prompt
# alone: over a long prompt two logits that lie within the noise of the
# rounding come now and then, and the next tokens are others then)
kv16() {
    local label="$1, the cache of bf16"
    shift
    if ! "$WORK/llm" "${MODEL:-$M}" --bf16 --trace --tokens 10 --prompt "$PROMPT" --logits "$M/got16.f32" "$@" > "$M/got16.txt" 2> "$M/got16.err"; then
        fail "$label - $(tail -1 "$M/got16.err")"
        return
    fi
    local how=("$M/logits-kv16.f32" "$M/got16.f32")
    [ -n "${KV16_PROMPT:-}" ] && how=(--prompt "$KV16_PROMPT")
    if out=$(python3 "$T/hf_compare.py" "$M/trace-kv16.txt" "$M/got16.txt" "${how[@]}" --rtol 1e-2); then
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

# cuda8 LABEL: the 8-bit weights on NVIDIA's GPU, the model $M (or what
# MODEL names): the same bytes in blocks of one and of 5, and the logits of
# the prompt within 50% of the reference
cuda8() {
    local label="$1" f="$M/cu8" g="${MODEL:-$M}"
    "$WORK/llm" "$g" --backend cuda --trace --tokens 10 --prompt "$PROMPT" > "$f.txt" 2> "$f.err" || { fail "$label - $(tail -1 "$f.err")"; return; }
    "$WORK/llm" "$g" --backend cuda --trace --tokens 10 --prompt "$PROMPT" --batch 1 > "$f.b1" 2>> "$f.err"
    "$WORK/llm" "$g" --backend cuda --trace --tokens 10 --prompt "$PROMPT" --batch 5 > "$f.b5" 2>> "$f.err"
    for v in b1 b5; do
        if ! cmp -s "$f.txt" "$f.$v"; then
            fail "$label - other numbers with --batch ${v#b}"
            diff "$f.txt" "$f.$v" | head -3
            return
        fi
    done
    if out=$(python3 "$T/hf_compare.py" "$M/trace.txt" "$f.txt" --rtol 0.5 --prompt 14); then
        pass "$label - $(echo "$out" | tail -1)"
    else
        echo "$out" | head -5
        fail "$label"
    fi
}

# The engine on NVIDIA's GPU (--backend cuda), where host_has("cuda")
# (Linux with the driver and tools/cuda's relay): its kernels against the
# CPU's, the products bit for bit (cuda_check.al); every family it runs on
# its tiny model in f32 files with --bf16 --cache f32 against
# transformers to 2e-4, in blocks of 3 and 5 too, and with the cache of
# bf16 the largest logits of the prompt to 1e-2 (the tokens after it may
# part where two logits nearly tie: the GPU's sums and exponentials are
# not the CPU's); the 8-bit weights on the bf16 files and
# the blocks of GGUF files, the same bytes in blocks of 1 and 5, and the
# logits of the prompt within 50%; Gemma 4 with a prompt of 150 tokens
# (the windows of the caches move); the servers going back
# (chat_check.py --back, which needs the copies of the windows); and the
# models with experts, latent or linear attention refused.
cuda_tests() {
    echo "== the engine on NVIDIA's GPU (--backend cuda) against transformers"
    make llama "$WORK/llama" || fail "llama - hf_model.py"
    if ! "$WORK/llm" "$M" --backend cuda --tokens 1 --prompt 2,5 > /dev/null 2> "$WORK/cuda.err"; then
        echo "SKIP: no NVIDIA GPU here ($(tail -1 "$WORK/cuda.err"))"
        return
    fi
    if ( . "$ROOT/selfhost/tests/common.sh"
         use_compiler && use_dfvm_as "$WORK" || exit 1
         case "$COMPILER" in /*) ;; *) COMPILER="$PWD/$COMPILER" ;; esac
         cd "$ROOT" && "$COMPILER" lib/llm/tests/cuda_check.al "$WORK/cuda_check.dfasm" \
             && "$DFVM_AS" "$WORK/cuda_check.dfasm" "$WORK/cuda_check" --exec $TARGET_FLAGS ) > "$WORK/cc.log" 2>&1 \
        && "$WORK/cuda_check" > "$WORK/cc.log" 2>&1; then
        pass "the kernels of the GPU against the CPU's, bit for bit - $(tail -1 "$WORK/cc.log")"
    else
        tail -5 "$WORK/cc.log"
        fail "the kernels of the GPU against the CPU's"
    fi
    for p in gemma4-e2b gemma4-e4b gemma4-12b gemma4-31b llama llama3 llama-biases mistral qwen2 qwen3 muse-glimmer; do
        make "$p" "$WORK/$p" --f32 || { fail "$p - hf_model.py"; continue; }
        exact "$p on CUDA, f32" --backend cuda
        KV16_PROMPT=14 kv16 "$p on CUDA, f32" --backend cuda
        case $p in
            gemma4-e2b|gemma4-12b|mistral|qwen2|muse-glimmer)
                exact "$p on CUDA, f32, blocks of 3" --backend cuda --batch 3
                exact "$p on CUDA, f32, blocks of 5" --backend cuda --batch 5
                ;;
        esac
        make "$p" "$WORK/$p" || { fail "$p - hf_model.py"; continue; }
        cuda8 "$p on CUDA, 8-bit"
    done
    for p in muse-glimmer gemma4-e4b; do
        types="q8_0 q4_0"
        [ $p = muse-glimmer ] && types="f16 q8_0 q4_0 q4_k q6_k q4_k_m"
        for t in $types; do
            make "$p" "$WORK/$p" --gguf $t || { fail "$p, GGUF $t - hf_model.py"; continue; }
            MODEL="$M/model.gguf" exact "$p on CUDA, GGUF $t" --backend cuda
            MODEL="$M/model.gguf" cuda8 "$p on CUDA, GGUF $t, by the kernels of its blocks"
        done
    done
    M="$WORK/gemma4-e4b-long-cuda"
    rm -rf "$M"
    if (cd "$WORK" && python3 "$T/hf_model.py" gemma4-e4b "$M" --f32 --seed 5 --prompt "$LONG" --tokens 10 > "$WORK/make.log" 2>&1 < /dev/null); then
        PROMPT="$LONG" exact "gemma4-e4b on CUDA, f32, a prompt of 150 tokens" --backend cuda
        PROMPT="$LONG" exact "gemma4-e4b on CUDA, f32, a prompt of 150 tokens in blocks of 7" --backend cuda --batch 7
        PROMPT="$LONG" exact "gemma4-e4b on CUDA, f32, a prompt of 150 tokens a token at a time" --backend cuda --batch 1
    else
        fail "gemma4-e4b on CUDA, a prompt of 150 tokens - hf_model.py"
    fi
    sub "chat_check.py --back --backend cuda" python3 "$T/chat_check.py" "$WORK/llm" "$PORT" --back --backend cuda --cache f32
    for p in gemma4-26b glm5 qwen3.5; do
        make "$p" "$WORK/$p" || { fail "$p - hf_model.py"; continue; }
        if "$WORK/llm" "$M" --backend cuda --tokens 1 --prompt "$PROMPT" > /dev/null 2> "$M/cuda.err"; then
            fail "$p on CUDA - not refused"
        elif grep -q -- "--backend cpu" "$M/cuda.err"; then
            pass "$p on CUDA - refused: $(tail -1 "$M/cuda.err")"
        else
            fail "$p on CUDA - $(tail -1 "$M/cuda.err")"
        fi
    done
}

# --cuda: the engine on NVIDIA's GPU alone (6.)
if [ "${2:-}" = "--cuda" ] || [ "${1:-}" = "--cuda" ]; then
    LONG=$(python3 -c "print(','.join(str((i * 37 + 11) % 500) for i in range(150)))")
    cuda_tests
    echo ""
    echo "Results: $PASS passed, $FAIL failed"
    [ "$FAIL" -eq 0 ]
    exit
fi

echo "== gemma4_fast on the mock models"
sub "test_mock.sh" bash "$ROOT/examples/llm/gemma4/cpu/test_mock.sh"

echo "== the engine against transformers"
for p in gemma4-e2b gemma4-e4b gemma4-12b gemma4-26b gemma4-31b glm5 glm5-groups deepseek-v32 deepseek-v3 \
         deepseek-v3-plain glm4 llama llama3 llama-biases mistral qwen2 qwen3 qwen3.5 qwen3.5-27b muse-glimmer; do
    if ! make "$p" "$WORK/$p"; then
        fail "$p - hf_model.py"
        continue
    fi
    exact "$p"
    kv16 "$p"
    eight "$p"
done
for p in gemma4-e2b gemma4-26b glm5 qwen3 qwen3.5; do
    make "$p" "$WORK/$p" --seed 3 || { fail "$p - hf_model.py"; continue; }
    exact "$p, a token at a time, 3 workers, the kernels in alang" --batch 1 --workers 3 --alang-kernels
    exact "$p, blocks of 5, one worker" --batch 5 --workers 1
    kv16 "$p, a token at a time" --batch 1 --workers 3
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

# a prompt of 150 tokens: the reference computes the linear attention of
# Qwen 3.5 in pieces of 64 positions, the engine a token at a time
LONG=$(python3 -c "print(','.join(str((i * 37 + 11) % 500) for i in range(150)))")
M="$WORK/qwen3.5-long"
rm -rf "$M"
if (cd "$WORK" && python3 "$T/hf_model.py" qwen3.5 "$M" --seed 5 --prompt "$LONG" --tokens 10 > "$WORK/make.log" 2>&1 < /dev/null); then
    PROMPT="$LONG" exact "qwen3.5, a prompt of 150 tokens"
    PROMPT="$LONG" exact "qwen3.5, a prompt of 150 tokens in blocks of 7" --batch 7
else
    fail "qwen3.5, a prompt of 150 tokens - hf_model.py"
fi
# the same prompt for Gemma 4, whose local layers see the last 8
# positions: their caches have the rows of 8 positions and 32 more (or
# the block's), and move down
for p in gemma4-e4b gemma4-12b; do
    M="$WORK/$p-long"
    rm -rf "$M"
    if (cd "$WORK" && python3 "$T/hf_model.py" $p "$M" --seed 5 --prompt "$LONG" --tokens 10 > "$WORK/make.log" 2>&1 < /dev/null); then
        PROMPT="$LONG" exact "$p, a prompt of 150 tokens"
        PROMPT="$LONG" exact "$p, a prompt of 150 tokens in blocks of 7" --batch 7
        PROMPT="$LONG" exact "$p, a prompt of 150 tokens a token at a time" --batch 1 --workers 3
        PROMPT="$LONG" KV16_PROMPT=150 kv16 "$p, a prompt of 150 tokens"
        PROMPT="$LONG" KV16_PROMPT=150 kv16 "$p, a prompt of 150 tokens in blocks of 7" --batch 7
    else
        fail "$p, a prompt of 150 tokens - hf_model.py"
    fi
done

echo "== GGUF files"
for p in muse-glimmer gemma4-e2b gemma4-e4b gemma4-12b gemma4-31b; do
    types="f32 f16 bf16 q8_0 q4_0"
    [ $p = muse-glimmer ] && types="f32 bf16 q8_0 q4_0 q4_k q6_k q4_k_m"
    for t in $types; do
        make "$p" "$WORK/$p" --gguf $t || { fail "$p, GGUF $t - hf_model.py"; continue; }
        MODEL="$M/model.gguf" exact "$p, GGUF $t"
        case $t in
            f32)
                MODEL="$M/model.gguf" exact "$p, GGUF $t, a token at a time, 3 workers" --batch 1 --workers 3
                MODEL="$M/model.gguf" kv16 "$p, GGUF $t"
                ;;
            *) blocks "$p, GGUF $t, by the kernels of its blocks" ;;
        esac
    done
done
# the tokenizer of a GGUF file: in the forms of Muse Glimmer (byte-level,
# GPT-4o's expression) and of Gemma 4 (byte fallback)
if python3 "$T/tokenizer_check.py" --make gpt4o "$WORK/gpt4o.json" > /dev/null 2>&1 \
    && python3 "$T/gguf_model.py" --tokenizer "$WORK/gpt4o.json" "$WORK/gpt4o.gguf" > /dev/null 2>&1; then
    sub "tokenizer_check.py --gguf, GPT-4o" python3 "$T/tokenizer_check.py" "$WORK/llm" --gguf "$WORK/gpt4o.gguf" "$WORK/gpt4o.json"
else
    fail "the tokenizer of a GGUF file in GPT-4o's form - not written"
fi
if python3 -c "
import sys; sys.path.insert(0, '$ROOT/examples/llm/gemma4/cpu'); import test_chat; test_chat.make_tokenizer('$WORK/gemma.json')" > /dev/null 2>&1 \
    && python3 "$T/gguf_model.py" --tokenizer "$WORK/gemma.json" "$WORK/gemma.gguf" > /dev/null 2>&1; then
    sub "tokenizer_check.py --gguf, Gemma" python3 "$T/tokenizer_check.py" "$WORK/llm" --gguf "$WORK/gemma.gguf" "$WORK/gemma.json"
else
    fail "the tokenizer of a GGUF file in Gemma's form - not written"
fi

echo "== models of the store"
# The folder of a model linked into a store (dfvm-store put --link: every
# tensor a linked object, nothing copied) and copied into one, read by
# its name: the same numbers as from the files.
if ( . "$ROOT/selfhost/tests/common.sh"
     use_compiler && use_dfvm_as "$WORK" || exit 1
     case "$COMPILER" in /*) ;; *) COMPILER="$PWD/$COMPILER" ;; esac
     case "$DFVM_AS" in /*) ;; *) DFVM_AS="$PWD/$DFVM_AS" ;; esac
     cd "$ROOT" && "$COMPILER" dfvm/store/store.al "$WORK/dfvm-store.dfasm" \
         && "$DFVM_AS" "$WORK/dfvm-store.dfasm" "$WORK/dfvm-store" --exec $TARGET_FLAGS ) > "$WORK/store.log" 2>&1; then
    export ALANG_STORE="$WORK/store"
    for p in gemma4-e2b qwen3; do
        make "$p" "$WORK/$p" || { fail "$p - hf_model.py"; continue; }
        if "$WORK/dfvm-store" put --link "$M" --name "models/$p" > "$WORK/store.log" 2>&1; then
            MODEL="store:models/$p" exact "$p, linked into the store"
            MODEL="models/$p" exact "$p, by its name alone, blocks of 5" --batch 5
        else
            fail "$p - dfvm-store put --link: $(tail -1 "$WORK/store.log")"
        fi
        make "$p" "$WORK/$p" --parts 3 --f32 || { fail "$p - hf_model.py"; continue; }
        if "$WORK/dfvm-store" put --link "$M" --name "models/$p-parts" > "$WORK/store.log" 2>&1 \
            && "$WORK/dfvm-store" put "$M" --name "models/$p-copy" >> "$WORK/store.log" 2>&1; then
            MODEL="store:models/$p-parts" exact "$p, f32 in 3 files, linked into the store"
            MODEL="store:models/$p-copy" exact "$p, f32 in 3 files, copied into the store"
        else
            fail "$p - dfvm-store put: $(tail -1 "$WORK/store.log")"
        fi
    done
    if "$WORK/llm" store:models/nothing --tokens 1 --prompt 2,5 > /dev/null 2> "$WORK/store.err" \
        || ! grep -q "the store has no name models/nothing" "$WORK/store.err"; then
        fail "a name that the store does not have - $(tail -1 "$WORK/store.err")"
    else
        pass "a name that the store does not have - $(tail -1 "$WORK/store.err")"
    fi
    unset ALANG_STORE
else
    cat "$WORK/store.log"
    fail "dfvm-store does not build"
fi

echo "== the engine on the GPU (--backend mlx) against transformers"
make llama "$WORK/llama" || fail "llama - hf_model.py"
if "$WORK/llm" "$M" --backend mlx --tokens 1 --prompt 2,5 > /dev/null 2> "$WORK/gpu.err"; then
    for p in gemma4-e2b gemma4-e4b gemma4-12b gemma4-31b llama llama3 llama-biases mistral qwen2 qwen3 qwen3.5 \
             qwen3.5-27b; do
        make "$p" "$WORK/$p" --f32 || { fail "$p - hf_model.py"; continue; }
        exact "$p on the GPU, f32" --backend mlx
        f="$M/gpu16"
        if "$WORK/llm" "$M" --backend mlx --bf16 --trace --tokens 10 --prompt "$PROMPT" > "$f.txt" 2> "$f.err" \
            && out=$(python3 "$T/hf_compare.py" "$M/trace-kv16.txt" "$f.txt" --rtol 0.2 --prompt 14); then
            pass "$p on the GPU, f32, the cache of bf16 - $(echo "$out" | tail -1)"
        else
            echo "$out" | head -5
            fail "$p on the GPU, f32, the cache of bf16 - $(tail -1 "$f.err")"
        fi
        case $p in
            gemma4-e2b|gemma4-12b|mistral|qwen2|qwen3.5)
                exact "$p on the GPU, f32, blocks of 3" --backend mlx --batch 3
                exact "$p on the GPU, f32, blocks of 5" --backend mlx --batch 5
                ;;
        esac
        make "$p" "$WORK/$p" || { fail "$p - hf_model.py"; continue; }
        f="$M/gpu8"
        if "$WORK/llm" "$M" --backend mlx --trace --tokens 10 --prompt "$PROMPT" > "$f.txt" 2> "$f.err" \
            && out=$(python3 "$T/hf_compare.py" "$M/trace.txt" "$f.txt" --rtol 0.5 --prompt 14); then
            pass "$p on the GPU, 8-bit - $(echo "$out" | tail -1)"
        else
            echo "$out" | head -5
            fail "$p on the GPU, 8-bit - $(tail -1 "$f.err")"
        fi
    done
    M="$WORK/qwen3.5-long-gpu"
    rm -rf "$M"
    if (cd "$WORK" && python3 "$T/hf_model.py" qwen3.5 "$M" --f32 --seed 5 --prompt "$LONG" --tokens 10 > "$WORK/make.log" 2>&1 < /dev/null); then
        PROMPT="$LONG" exact "qwen3.5 on the GPU, f32, a prompt of 150 tokens" --backend mlx
    else
        fail "qwen3.5 on the GPU, a prompt of 150 tokens - hf_model.py"
    fi
    M="$WORK/gemma4-e4b-long-gpu"
    rm -rf "$M"
    if (cd "$WORK" && python3 "$T/hf_model.py" gemma4-e4b "$M" --f32 --seed 5 --prompt "$LONG" --tokens 10 > "$WORK/make.log" 2>&1 < /dev/null); then
        PROMPT="$LONG" exact "gemma4-e4b on the GPU, f32, a prompt of 150 tokens" --backend mlx
        PROMPT="$LONG" exact "gemma4-e4b on the GPU, f32, a prompt of 150 tokens in blocks of 7" --backend mlx --batch 7
        PROMPT="$LONG" exact "gemma4-e4b on the GPU, f32, a prompt of 150 tokens a token at a time" --backend mlx --batch 1
    else
        fail "gemma4-e4b on the GPU, a prompt of 150 tokens - hf_model.py"
    fi
    # (with --cache f32: the GPU computes a token in a block a little
    # otherwise than in another block, and a key near the middle between
    # two bf16 numbers then rounds the other way, which may change a tiny
    # model's answer; going back is the same with either cache)
    sub "chat_check.py --back --backend mlx" python3 "$T/chat_check.py" "$WORK/llm" "$PORT" --back --backend mlx --cache f32
    for p in gemma4-26b glm5 muse-glimmer; do
        make "$p" "$WORK/$p" || { fail "$p - hf_model.py"; continue; }
        if "$WORK/llm" "$M" --backend mlx --tokens 1 --prompt "$PROMPT" > /dev/null 2> "$M/gpu.err"; then
            fail "$p on the GPU - not refused"
        elif grep -q -- "--backend cpu" "$M/gpu.err"; then
            pass "$p on the GPU - refused: $(tail -1 "$M/gpu.err")"
        else
            fail "$p on the GPU - $(tail -1 "$M/gpu.err")"
        fi
    done
else
    echo "SKIP: the program has no engine on the GPU here ($(tail -1 "$WORK/gpu.err"))"
fi

cuda_tests

echo "== tokenizers and turns"
sub "tokenizer_check.py" python3 "$T/tokenizer_check.py" "$WORK/llm"
sub "chat_check.py" python3 "$T/chat_check.py" "$WORK/llm" "$PORT"
sub "test_chat.sh" bash "$ROOT/examples/llm/gemma4/cpu/test_chat.sh"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
