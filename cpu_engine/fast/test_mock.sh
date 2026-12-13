#!/bin/bash
# gemma4_fast on small mock models against cpu_engine/fast/reference.py.
#
#   bash cpu_engine/fast/test_mock.sh
#
# mock_model.py writes two small files with the tensors of Gemma 4 (one
# key/value head for two query heads, and two for four); gemma4_fast
# must give the tokens of the numpy reference at every position, with
# one worker and with four, and the largest logit must agree to about
# six digits.  With one worker and with four the output must be the
# same bytes: a row of a matrix is always summed in the same order,
# whichever worker takes it.
#
# Needs python3 with numpy.  ALANG_COMPILER and DFVM_AS as for build.sh.

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PASS=0
FAIL=0

if ! python3 -c "import numpy" 2> /dev/null; then
    echo "SKIP: python3 with numpy is needed"
    exit 0
fi
bash "$ROOT/cpu_engine/fast/build.sh" "$WORK/gemma4_fast" > "$WORK/build.log" 2>&1 || {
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
    python3 "$ROOT/cpu_engine/fast/mock_model.py" "$model" "${mopts[@]}" || {
        echo "FAIL: $name - mock_model.py"
        FAIL=$((FAIL + 1))
        return
    }
    python3 "$ROOT/cpu_engine/fast/reference.py" "$model" --trace "$@" > "$WORK/$name.ref"
    "$WORK/gemma4_fast" "$model" --trace --workers 1 "$@" > "$WORK/$name.1" 2> "$WORK/$name.err"
    "$WORK/gemma4_fast" "$model" --trace --workers 4 "$@" > "$WORK/$name.4" 2>> "$WORK/$name.err"
    if ! cmp -s "$WORK/$name.1" "$WORK/$name.4"; then
        echo "FAIL: $name - 1 and 4 workers differ"
        diff "$WORK/$name.1" "$WORK/$name.4" | head -5
        FAIL=$((FAIL + 1))
        return
    fi
    # the tokens must be equal; the largest logits within 2 * 10^-5
    if python3 - "$WORK/$name.ref" "$WORK/$name.1" <<'PY'
import sys
a = open(sys.argv[1]).read().split("\n")
b = open(sys.argv[2]).read().split("\n")
ok = len(a) == len(b)
for x, y in zip(a, b):
    if not x.startswith("pos "):
        ok = ok and x == y
        continue
    xs, ys = x.split(), y.split()
    ok = ok and xs[:6] == ys[:6]
    ok = ok and abs(int(xs[7]) - int(ys[7])) <= 20 + abs(int(xs[7])) * 2e-6
sys.exit(0 if ok else 1)
PY
    then
        echo "PASS: $name - $(tail -1 "$WORK/$name.1")"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $name"
        diff "$WORK/$name.ref" "$WORK/$name.1" | head -10
        cat "$WORK/$name.err"
        FAIL=$((FAIL + 1))
    fi
}

check mock_2_1 -- --shared 2 --tokens 12
check mock_4_2 --seed 7 --heads 4 --kv-heads 2 -- --shared 2 --tokens 12 --prompt 5,6,7,8

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
