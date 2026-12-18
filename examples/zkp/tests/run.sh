#!/bin/bash
# Tests of the zero-knowledge proofs in examples/zkp: builds schnorr.al,
# range_proof.al, three_coloring.al and bulletproofs.al and checks them
# with zkp_check.py against a second implementation in Python
# (zkp_ref.py).  Honest proofs
# must pass on both sides, in both directions where Python also proves;
# forged and changed proofs must fail.
#
#   bash examples/zkp/tests/run.sh
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built with
# the seed (selfhost/seed.sh).  Needs python3.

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

for t in schnorr range_proof three_coloring bulletproofs; do
    # from the top of the repository, where the imports are
    if ! (cd "$ROOT" && "$COMPILER" "examples/zkp/$t.al" "$WORK/$t.dfasm") > "$WORK/$t.log" 2>&1 \
        || ! "$DFVM_AS" "$WORK/$t.dfasm" "$WORK/$t" --exec $TARGET_FLAGS >> "$WORK/$t.log" 2>&1; then
        cat "$WORK/$t.log"
        echo "FAIL: examples/zkp/$t.al does not build"
        exit 1
    fi
done
python3 "$ROOT/examples/zkp/tests/zkp_check.py" "$WORK/schnorr" "$WORK/range_proof" "$WORK/three_coloring" "$WORK/bulletproofs"
