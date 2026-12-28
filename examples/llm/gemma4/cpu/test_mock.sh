#!/bin/bash
# gemma4_fast on small mock models against examples/llm/gemma4/cpu/reference.py.
#
#   bash examples/llm/gemma4/cpu/test_mock.sh
#
# mock_model.py writes two small files with the tensors of Gemma 4 (one
# key/value head for two query heads, and two for four); gemma4_fast
# must give the tokens of the numpy reference at every position, with
# one worker and with four.  With one worker and with four the output
# must be the same bytes: a row of a matrix is always summed in the same
# order, whichever worker takes it.  So must the output with
# --alang-kernels, whose kernels written in alang give the bits of the
# assembler's, and with --batch 1 and --batch 4: the prompt one token at
# a time and in blocks of 4 gives the bits of the whole prompt in one
# block (the default, up to 32 tokens).
#
# Each file runs twice, with the cache of keys and values in f32 as the
# reference keeps it (--cache f32; lib/llm/tests/run.sh checks the cache
# of bf16).  With --bf16 the reference computes with the bf16 weights,
# and the largest logit must agree to about six digits at every
# position.  With the 8-bit weights (the default) the reference
# makes the matrices and vectors q8 exactly as the kernels do (--q8):
# the largest logit must agree to about six digits at most positions;
# at a few, an element of a vector lies so close to the middle between
# two bytes that the small differences of the other steps round it the
# other way, and the logit moves by up to a few in a thousand there.
#
# Needs python3 with numpy.  ALANG_COMPILER and DFVM_AS as for build.sh.

ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PASS=0
FAIL=0

if ! python3 -c "import numpy" 2> /dev/null; then
    echo "SKIP: python3 with numpy is needed"
    exit 0
fi
bash "$ROOT/examples/llm/gemma4/cpu/build.sh" "$WORK/gemma4_fast" > "$WORK/build.log" 2>&1 || {
    cat "$WORK/build.log"
    echo "FAIL: build"
    exit 1
}

# check NAME MODEL_OPTIONS -- RUN_OPTIONS
check() {
    local name="$1" model="$WORK/$1.safetensors"
    shift
    local mopts=()
    while [ "$1" != "--" ]; do
        mopts+=("$1")
        shift
    done
    shift
    python3 "$ROOT/examples/llm/gemma4/cpu/mock_model.py" "$model" "${mopts[@]}" || {
        echo "FAIL: $name - mock_model.py"
        FAIL=$((FAIL + 1))
        return
    }
    compare "$name, 8-bit" "$model" --q8 -- --cache f32 "$@"
    compare "$name, --bf16" "$model" -- --bf16 --cache f32 "$@"
}

# compare LABEL MODEL REFERENCE_OPTIONS -- RUN_OPTIONS
compare() {
    local name="$1" model="$2"
    shift 2
    local ropts=()
    while [ "$1" != "--" ]; do
        ropts+=("$1")
        shift
    done
    shift
    local q8=0
    [ "${ropts[0]:-}" = "--q8" ] && q8=1
    local f="$WORK/$(echo "$name" | tr -c 'a-zA-Z0-9_\n' '_')"
    # (the reference takes the options of gemma4_fast it knows)
    local args=()
    for a in "$@"; do
        [ "$a" != "--bf16" ] && args+=("$a")
    done
    python3 "$ROOT/examples/llm/gemma4/cpu/reference.py" "$model" --trace "${ropts[@]}" "${args[@]}" > "$f.ref"
    "$WORK/gemma4_fast" "$model" --trace --workers 1 "$@" > "$f.1" 2> "$f.err"
    "$WORK/gemma4_fast" "$model" --trace --workers 4 "$@" > "$f.4" 2>> "$f.err"
    "$WORK/gemma4_fast" "$model" --trace --workers 4 --alang-kernels "$@" > "$f.k" 2>> "$f.err"
    "$WORK/gemma4_fast" "$model" --trace --workers 4 --batch 1 "$@" > "$f.b1" 2>> "$f.err"
    "$WORK/gemma4_fast" "$model" --trace --workers 4 --batch 4 "$@" > "$f.b4" 2>> "$f.err"
    if ! cmp -s "$f.1" "$f.4"; then
        echo "FAIL: $name - 1 and 4 workers differ"
        diff "$f.1" "$f.4" | head -5
        FAIL=$((FAIL + 1))
        return
    fi
    if ! cmp -s "$f.1" "$f.k"; then
        echo "FAIL: $name - --alang-kernels gives other numbers"
        diff "$f.1" "$f.k" | head -5
        FAIL=$((FAIL + 1))
        return
    fi
    for b in b1 b4; do
        if ! cmp -s "$f.1" "$f.$b"; then
            echo "FAIL: $name - --batch ${b#b} gives other numbers"
            diff "$f.1" "$f.$b" | head -5
            FAIL=$((FAIL + 1))
            return
        fi
    done
    # the tokens must be equal; the largest logits within 2 * 10^-6 and
    # 20 * 10^-6 (8-bit: at 2/3 of the positions, and at the others
    # within 2 * 10^-2)
    if python3 - "$f.ref" "$f.1" "$q8" <<'PY'
import sys
a = open(sys.argv[1]).read().split("\n")
b = open(sys.argv[2]).read().split("\n")
q8 = sys.argv[3] == "1"
ok = len(a) == len(b)
close = far = 0
for x, y in zip(a, b):
    if not x.startswith("pos "):
        ok = ok and x == y
        continue
    xs, ys = x.split(), y.split()
    ok = ok and xs[:6] == ys[:6]
    diff, top = abs(int(xs[7]) - int(ys[7])), abs(int(xs[7]))
    if diff <= 20 + top * 2e-6:
        close += 1
    else:
        far += 1
        ok = ok and q8 and diff <= top * 2e-2
ok = ok and far * 2 <= close
sys.exit(0 if ok else 1)
PY
    then
        echo "PASS: $name - $(tail -1 "$f.1")"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name"
        diff "$f.ref" "$f.1" | head -10
        cat "$f.err"
        FAIL=$((FAIL + 1))
    fi
}

check mock_2_1 -- --shared 2 --tokens 12
check mock_4_2 --seed 7 --heads 4 --kv-heads 2 -- --shared 2 --tokens 12 --prompt 5,6,7,8,9,10

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
