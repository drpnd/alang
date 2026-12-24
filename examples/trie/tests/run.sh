#!/bin/bash
# Tests of Poptrie and Palmtrie in examples/trie.
#
#   bash examples/trie/tests/run.sh
#
# - poptrie_test.al and palmtrie_test.al check the tables against the
#   plainest way to find the same (a radix tree, a look at every entry),
#   built three times: with the loops of the lookups of many keys as they
#   are written (--pipeline=0), interleaved when that is measured to be
#   faster (the default) and always interleaved (--pipeline=2,
#   dfvm/ASSEMBLY.md, "Turns that wait for memory"), and those loops are
#   interleaved.
# - The two demos print what tests/*.expect have, and trie_check.py
#   compares them for random routes and rules with a second
#   implementation in Python (needs python3).
# - The two benchmarks run with small tables and say that every way of
#   looking up gave the same; trie_check.py gives them a table and a
#   list in the forms of the C code of the papers, and compares their
#   sums with its own.
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built with
# the seed (selfhost/seed.sh).

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"
if ! use_compiler || ! use_dfvm_as "$WORK"; then
    echo "run.sh: could not build the tools (set ALANG_COMPILER and DFVM_AS)" >&2
    exit 1
fi
case "$COMPILER" in
    /*) ;;
    *) COMPILER="$PWD/$COMPILER" ;;
esac

PASS=0
FAIL=0
pass() {
    echo "PASS: $1"
    PASS=$((PASS + 1))
}
fail() {
    echo "FAIL: $1"
    FAIL=$((FAIL + 1))
}

# compile NAME PATH: PATH.al of examples/trie as WORK/NAME.dfasm, from
# the top of the repository, where the imports are
compile() {
    if ! (cd "$ROOT" && "$COMPILER" "examples/trie/$2.al" "$WORK/$1.dfasm") > "$WORK/$1.log" 2>&1; then
        cat "$WORK/$1.log"
        fail "examples/trie/$2.al is not compiled"
        return 1
    fi
}

# build NAME OUT OPTIONS...: WORK/NAME.dfasm as the program WORK/OUT
build() {
    local name="$1" out="$2"
    shift 2
    # shellcheck disable=SC2086
    if ! "$DFVM_AS" "$WORK/$name.dfasm" "$WORK/$out" --exec $TARGET_FLAGS "$@" > "$WORK/$out.log" 2>&1; then
        cat "$WORK/$out.log"
        fail "$name is not built ($*)"
        return 1
    fi
}

# The two tests at the three levels.
for t in poptrie palmtrie; do
    compile "${t}_test" "tests/${t}_test" || continue
    for level in 0 1 2; do
        build "${t}_test" "${t}_test$level" --pipeline=$level || continue
        "$WORK/${t}_test$level" > "$WORK/${t}_test$level.out" 2>&1
        status=$?
        checks=$(grep -c '^ok ' "$WORK/${t}_test$level.out")
        if [ "$status" -eq 0 ] && [ "$checks" -gt 20 ] && ! grep -q '^FAIL' "$WORK/${t}_test$level.out" \
            && [ "$(tail -1 "$WORK/${t}_test$level.out")" = "0" ]; then
            pass "${t}_test, --pipeline=$level: $checks checks"
        else
            grep -v '^ok ' "$WORK/${t}_test$level.out" | head -10
            fail "${t}_test, --pipeline=$level (status $status)"
        fi
    done
    if ! cmp -s "$WORK/${t}_test0.out" "$WORK/${t}_test2.out"; then
        fail "${t}_test prints the same with --pipeline=0 and 2"
    fi
done

# The loops of the lookups of many keys are interleaved: one in
# poptrie.al, two in palmtrie.al.
n=$("$DFVM_AS" "$WORK/poptrie_test.dfasm" "$WORK/loops.x" --exec $TARGET_FLAGS --simd=sse2 --loops 2>&1 | grep -c "turns interleaved")
if [ "$n" -eq 1 ]; then
    pass "the loop of poptrie_lookup4_n is interleaved"
else
    fail "$n loops of poptrie.al are interleaved, not 1"
fi
n=$("$DFVM_AS" "$WORK/palmtrie_test.dfasm" "$WORK/loops.x" --exec $TARGET_FLAGS --simd=sse2 --loops 2>&1 | grep -c "turns interleaved")
if [ "$n" -eq 2 ]; then
    pass "the loops of pplus_lookup6_n and pplus_lookup8_n are interleaved"
else
    fail "$n loops of palmtrie.al are interleaved, not 2"
fi

# The demos.
DEMOS=1
for t in poptrie palmtrie; do
    if compile "${t}_demo" "${t}_demo" && build "${t}_demo" "${t}_demo"; then
        "$WORK/${t}_demo" > "$WORK/${t}_demo.out" 2>&1
        status=$?
        if [ "$status" -eq 0 ] && cmp -s "$WORK/${t}_demo.out" "$ROOT/examples/trie/tests/${t}_demo.expect"; then
            pass "${t}_demo prints what tests/${t}_demo.expect has"
        else
            diff "$WORK/${t}_demo.out" "$ROOT/examples/trie/tests/${t}_demo.expect" | head -10
            fail "${t}_demo (status $status)"
        fi
    else
        DEMOS=0
    fi
done
BENCHES=""
if compile poptrie_bench poptrie_bench && build poptrie_bench poptrie_bench \
    && compile palmtrie_bench palmtrie_bench && build palmtrie_bench palmtrie_bench; then
    BENCHES="$WORK/poptrie_bench $WORK/palmtrie_bench"
fi
if [ "$DEMOS" -eq 1 ]; then
    if command -v python3 > /dev/null 2>&1; then
        # shellcheck disable=SC2086
        python3 "$ROOT/examples/trie/tests/trie_check.py" "$WORK/poptrie_demo" "$WORK/palmtrie_demo" $BENCHES > "$WORK/check.out" 2>&1
        status=$?
        grep -E '^(PASS|FAIL|  wanted)' "$WORK/check.out"
        PASS=$((PASS + $(grep -c '^PASS' "$WORK/check.out")))
        FAIL=$((FAIL + $(grep -c '^FAIL' "$WORK/check.out")))
        if [ "$status" -ne 0 ] && ! grep -q '^FAIL' "$WORK/check.out"; then
            tail -5 "$WORK/check.out"
            fail "trie_check.py (status $status)"
        fi
    else
        echo "SKIP: trie_check.py needs python3"
    fi
fi

# The benchmarks, with small tables.
if [ -n "$BENCHES" ]; then
    "$WORK/poptrie_bench" 20000 30000 > "$WORK/poptrie_bench.out" 2>&1
    status=$?
    if [ "$status" -eq 0 ] && [ "$(grep -c 'the same results: true' "$WORK/poptrie_bench.out")" -eq 3 ]; then
        pass "poptrie_bench: every way of looking up gives the same"
    else
        tail -6 "$WORK/poptrie_bench.out"
        fail "poptrie_bench (status $status)"
    fi
    "$WORK/palmtrie_bench" 2 6 > "$WORK/palmtrie_bench.out" 2>&1
    status=$?
    if [ "$status" -eq 0 ] && [ "$(grep -c 'the same results: true' "$WORK/palmtrie_bench.out")" -eq 4 ]; then
        pass "palmtrie_bench: every way of looking up gives the same"
    else
        tail -6 "$WORK/palmtrie_bench.out"
        fail "palmtrie_bench (status $status)"
    fi
fi

echo ""
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
