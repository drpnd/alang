#!/bin/bash
# .github/ci-step.sh TITLE COMMAND [ARG...]
#
# Runs a test suite in CI and shows its output as usual.  Its result also
# becomes an annotation of the run, which GitHub shows on the page of the
# run, and through its API, to anyone, also without signing in (the logs
# need a signed-in user): on success the lines with the counts of the
# suite, on failure its FAIL lines, the lines that say how a script ended
# (an exception of Python, an error of deno) and the end of its output.
# Exits with the status of COMMAND.

title="$1"
shift
log="$(mktemp)"
"$@" 2>&1 | tee "$log"
status=${PIPESTATUS[0]}

# encode: the lines of stdin as the message of an annotation
encode() {
    sed -e 's/%/%25/g' -e 's/\r/%0D/g' | awk '{ printf "%s%%0A", $0 }'
}

if [ "$status" -eq 0 ]; then
    lines="$(grep -E 'Results|passed|checks|samples|^PASS: fixed point' "$log" | tail -3)"
    [ -n "$lines" ] || lines="$(tail -1 "$log")"
    echo "::notice title=$title::$(printf '%s\n' "$lines" | encode)"
else
    {
        echo "exit status $status"
        # the checks that failed, and how a script ended that printed no
        # FAIL line: the last line of an exception of Python, an error of deno
        grep -E '^ *FAIL|\[FAIL|^[A-Za-z_.]+(Error|Exception)(:|$)|^error: ' "$log" | cut -c1-300 | head -30
        echo "--- the end of the output:"
        tail -25 "$log"
    } > "$log.err"
    echo "::error title=$title::$(encode < "$log.err")"
    rm -f "$log.err"
fi
rm -f "$log"
exit "$status"
