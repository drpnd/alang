#!/bin/bash
# The tests of examples/mail: every program builds, and the mail system
# runs on this machine: the LDAP server with the users, the SMTP server
# that delivers into Maildirs and mbox files, the IMAP server, and the
# clients against them, with Python's smtplib, imaplib, mailbox and email
# as the other side (check.py).
#
#   bash examples/mail/tests/run.sh [PORT]     (PORT and the five above it;
#                                              18990 without one)
#
# ALANG_COMPILER and DFVM_AS name the two tools, as for the other test
# scripts (selfhost/tests/common.sh); without them they are built with
# the seed (selfhost/seed.sh).  Needs python3; ldapmodify of OpenLDAP
# where it is installed.

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
PORT="${1:-18990}"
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
for name in smtp_server smtp_client imap_server imap_client ldap_server ldap_search; do
    # from the top of the repository, where the imports are
    if ! (cd "$ROOT" && "$COMPILER" "examples/mail/$name.al" "$WORK/$name.dfasm") > "$WORK/$name.log" 2>&1 \
        || ! "$DFVM_AS" "$WORK/$name.dfasm" "$WORK/$name" --exec $TARGET_FLAGS >> "$WORK/$name.log" 2>&1; then
        cat "$WORK/$name.log"
        echo "FAIL: examples/mail/$name.al does not build"
        fails=$((fails + 1))
    elif [ -s "$WORK/$name.log" ]; then
        cat "$WORK/$name.log"
        echo "FAIL: examples/mail/$name.al builds with warnings"
        fails=$((fails + 1))
    fi
done
if [ "$fails" = 0 ]; then
    python3 "$ROOT/examples/mail/tests/check.py" "$WORK" "$PORT" "$ROOT/lib/tests/tls" || fails=$((fails + 1))
fi
if [ "$fails" = 0 ]; then
    echo "All tests of examples/mail passed"
else
    echo "$fails test(s) of examples/mail failed"
    exit 1
fi
