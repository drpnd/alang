#!/bin/bash
# Test the example programs through the self-hosting compiler (L1) and the
# DFVM assembler: every program that examples.expect names (the small
# programs of examples/lang/ and a few others) is built and started, and its
# status and output are compared with what examples.expect says.  A program
# of examples/lang/ that examples.expect does not name is a failure.
#
# Environment:
#   ALANG_COMPILER, DFVM_AS, ALANG_LINK   see common.sh
#   ALANG_EXAMPLES_SKIP   names of examples to leave out, separated by
#                         spaces, as examples.expect has them or their last
#                         part (for example "tcp_echo_graph tcp_pipeline",
#                         which listen on TCP port 9090 while they run)

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0
TOTAL=0
FAILED_LIST=""

. "$ROOT/selfhost/tests/common.sh"

# Build L1 if it is missing or out of date (ALANG_COMPILER names another
# compiler to test), and the DFVM assembler.
if ! use_compiler; then
    echo "FAIL: could not build the compiler (L1) with the seed"
    exit 1
fi
cd "$ROOT"

if ! use_dfvm_as "$TMPDIR"; then
    echo "FAIL: could not build the DFVM assembler (selfhost/dfvm_as.al)"
    exit 1
fi

echo "============================================"
echo "  alang Example Program Test Suite"
echo "============================================"
echo ""

EXPECT="$ROOT/selfhost/tests/examples.expect"

# failed NAME WHY
failed() {
    echo "FAIL: $1 ($2)"
    FAIL=$((FAIL + 1))
    FAILED_LIST="$FAILED_LIST $1"
}

# named NAME   0 when examples.expect has a line for NAME
named() {
    awk -v n="$1" '$1 == "==" && $2 == n { found = 1 } END { exit !found }' "$EXPECT"
}

for al_file in $(example_programs); do
    name=$(example_name "$al_file")
    case " ${ALANG_EXAMPLES_SKIP:-} " in
        *" $name "* | *" ${name##*/} "*) continue ;;
    esac
    TOTAL=$((TOTAL + 1))
    if [ ! -f "$al_file" ]; then
        failed "$name" "no file $al_file"
        continue
    fi

    # the files of this example in $TMPDIR: its name with _ for /
    tag=$(echo "$name" | tr / _)
    exe_file="$TMPDIR/$tag"

    # Build the executable: the compiler writes DFVM assembly and the
    # assembler writes the program (synchronous, no timeout: both should
    # finish quickly).  ALANG_LINK=ld goes through an object file and the
    # system linker instead.  A library gets an empty main for the build
    # (example_source).
    build_exe "$(example_source "$al_file" "$TMPDIR")" "$exe_file" "$TMPDIR/$tag.log"
    rc=$?
    if [ $rc -ne 0 ]; then
        if [ $rc -eq 2 ]; then failed "$name" "link"; else failed "$name" "compile"; fi
        continue
    fi
    
    # What it has to do (examples.expect)
    want=$(awk -v n="$name" '$1 == "==" && $2 == n { print $3 }' "$EXPECT")
    awk -v n="$name" '$1 == "==" { on = ($2 == n); next }
        on && /^\| / { print substr($0, 3) }
        on && /^\|$/ { print "" }
        on && /^\|- / { printf "%s", substr($0, 4) }' "$EXPECT" > "$TMPDIR/$tag.want"

    "$exe_file" < /dev/null > "$TMPDIR/$tag.out" 2> "$TMPDIR/$tag.err" &
    pid=$!
    # a server runs on; any other program has 20 seconds
    turns=400
    [ "$want" = "runs" ] && turns=20
    while [ $turns -gt 0 ] && kill -0 $pid 2>/dev/null; do
        sleep 0.05
        turns=$((turns - 1))
    done
    if kill -0 $pid 2>/dev/null; then
        kill -9 $pid 2>/dev/null
        wait $pid 2>/dev/null
        if [ "$want" = "runs" ]; then
            echo "PASS: $name (runs on)"
            PASS=$((PASS + 1))
        else
            failed "$name" "still running after 20 seconds"
        fi
        continue
    fi
    wait $pid 2>/dev/null
    ec=$?
    if [ "$want" = "any" ]; then
        # SIGILL, SIGABRT, SIGFPE, SIGKILL (what macOS does to a program
        # whose signature is invalid), SIGBUS, SIGSEGV
        case $ec in
            132|134|136|137|138|139) failed "$name" "crash, signal $((ec - 128))" ;;
            *) echo "PASS: $name"; PASS=$((PASS + 1)) ;;
        esac
    elif [ "$ec" != "$want" ]; then
        failed "$name" "status $ec, not $want"
    elif ! cmp -s "$TMPDIR/$tag.out" "$TMPDIR/$tag.want"; then
        failed "$name" "other output"
        diff "$TMPDIR/$tag.want" "$TMPDIR/$tag.out" | head -10
    else
        echo "PASS: $name"
        PASS=$((PASS + 1))
    fi
done

# A program of examples/lang/ that examples.expect does not name
for al_file in examples/lang/*/*.al; do
    name=$(example_name "$al_file")
    if ! named "$name"; then
        TOTAL=$((TOTAL + 1))
        failed "$name" "not in selfhost/tests/examples.expect"
    fi
done

echo ""
echo "============================================"
echo "  Results: $PASS/$TOTAL passed, $FAIL failed"
if [ -n "$FAILED_LIST" ]; then
    echo "  Failed:$FAILED_LIST"
fi
echo "============================================"
exit $FAIL
