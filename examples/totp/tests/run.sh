#!/bin/bash
# Tests of the examples of one-time passwords in examples/totp: builds
# vectors.al and authenticator.al; vectors must print the tables of RFC
# 4226 and RFC 6238 as they are there, and authenticator_check.py runs
# the authenticator against a second implementation in Python (new
# secrets and their URIs, codes of base32 keys and of URIs, verify with
# its window and the file of the counter).
#
#   bash examples/totp/tests/run.sh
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

for t in vectors authenticator; do
    # from the top of the repository, where the imports are
    if ! (cd "$ROOT" && "$COMPILER" "examples/totp/$t.al" "$WORK/$t.dfasm") > "$WORK/$t.log" 2>&1 \
        || ! "$DFVM_AS" "$WORK/$t.dfasm" "$WORK/$t" --exec $TARGET_FLAGS >> "$WORK/$t.log" 2>&1; then
        cat "$WORK/$t.log"
        echo "FAIL: examples/totp/$t.al does not build"
        exit 1
    fi
done
python3 "$ROOT/examples/totp/tests/authenticator_check.py" "$WORK/vectors" "$WORK/authenticator" "$WORK"
