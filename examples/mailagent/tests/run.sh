#!/bin/bash
# The tests of examples/mailagent: the agent builds, and runs against the
# IMAP server of examples/mail over a Maildir with the mails of mails.py,
# with a server that plays the model (lib/tests/llm_mock.py): no model
# and no mailbox of a person is needed (check.py).
#
#   bash examples/mailagent/tests/run.sh [PORT]    (PORT and the four above
#                                                  it; 19010 without one)
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built with
# the seed (selfhost/seed.sh).  Needs python3.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
PORT="${1:-19010}"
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

fails=0
for src in examples/mailagent/mail_agent examples/mail/imap_server; do
    name="$(basename "$src")"
    # from the top of the repository, where the imports are
    if ! (cd "$ROOT" && "$COMPILER" "$src.al" "$WORK/$name.dfasm") > "$WORK/$name.log" 2>&1 \
        || ! "$DFVM_AS" "$WORK/$name.dfasm" "$WORK/$name" --exec $TARGET_FLAGS >> "$WORK/$name.log" 2>&1; then
        cat "$WORK/$name.log"
        echo "FAIL: $src.al does not build"
        fails=$((fails + 1))
    elif [ -s "$WORK/$name.log" ]; then
        cat "$WORK/$name.log"
        echo "FAIL: $src.al builds with warnings"
        fails=$((fails + 1))
    fi
done
if [ "$fails" = 0 ]; then
    python3 "$ROOT/examples/mailagent/tests/check.py" "$WORK" "$PORT" "$ROOT/lib/tests" || fails=$((fails + 1))
fi
if [ "$fails" = 0 ]; then
    echo "All tests of examples/mailagent passed"
else
    echo "$fails test(s) of examples/mailagent failed"
    exit 1
fi
