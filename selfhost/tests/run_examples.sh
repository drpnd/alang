#!/bin/bash
# Test all example programs through the self-hosting compiler (L1) and the
# DFVM assembler: every example is built and started, and its status and
# output are compared with examples.expect.
#
# Environment:
#   ALANG_COMPILER, DFVM_AS, ALANG_LINK   see common.sh
#   ALANG_EXAMPLES_SKIP   names of examples to leave out, separated by
#                         spaces (for example "tcp_echo_graph tcp_pipeline",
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

for al_file in "$ROOT"/examples/*.al; do
    name=$(basename "$al_file" .al)
    case " ${ALANG_EXAMPLES_SKIP:-} " in
        *" $name "*) continue ;;
    esac
    TOTAL=$((TOTAL + 1))
    
    exe_file="$TMPDIR/${name}"
    
    # Build the executable: the compiler writes DFVM assembly and the
    # assembler writes the program (synchronous, no timeout: both should
    # finish quickly).  ALANG_LINK=ld goes through an object file and the
    # system linker instead.  A library gets an empty main for the build
    # (example_source).
    build_exe "$(example_source "$al_file" "$TMPDIR")" "$exe_file" "$TMPDIR/${name}.log"
    rc=$?
    if [ $rc -ne 0 ]; then
        if [ $rc -eq 2 ]; then failed "$name" "link"; else failed "$name" "compile"; fi
        continue
    fi
    
    # What it has to do (examples.expect)
    want=$(awk -v n="$name" '$1 == "==" && $2 == n { print $3 }' "$EXPECT")
    if [ -z "$want" ]; then
        failed "$name" "not in selfhost/tests/examples.expect"
        continue
    fi
    awk -v n="$name" '$1 == "==" { on = ($2 == n); next }
        on && /^\| / { print substr($0, 3) }
        on && /^\|$/ { print "" }
        on && /^\|- / { printf "%s", substr($0, 4) }' "$EXPECT" > "$TMPDIR/$name.want"

    "$exe_file" < /dev/null > "$TMPDIR/$name.out" 2> "$TMPDIR/$name.err" &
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
    elif ! cmp -s "$TMPDIR/$name.out" "$TMPDIR/$name.want"; then
        failed "$name" "other output"
        diff "$TMPDIR/$name.want" "$TMPDIR/$name.out" | head -10
    else
        echo "PASS: $name"
        PASS=$((PASS + 1))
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
