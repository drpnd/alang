#!/bin/bash
# Test all example programs through the self-hosting compiler (L1) and the
# DFVM assembler: every example is built and started.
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
    echo "FAIL: could not build L1 with the bootstrap compiler"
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

for al_file in "$ROOT"/examples/*.al; do
    name=$(basename "$al_file" .al)
    [ "$name" = "simple" ] && continue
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
        if [ $rc -eq 2 ]; then
            echo "FAIL: $name (link)"
        else
            echo "FAIL: $name (compile)"
        fi
        FAIL=$((FAIL + 1))
        FAILED_LIST="$FAILED_LIST $name"
        continue
    fi
    
    # Run with 1-second timeout
    "$exe_file" > /dev/null 2>&1 &
    pid=$!
    sleep 1
    if kill -0 $pid 2>/dev/null; then
        kill -9 $pid 2>/dev/null
        wait $pid 2>/dev/null
        echo "PASS: $name"
        PASS=$((PASS + 1))
    else
        wait $pid 2>/dev/null
        ec=$?
        # Exit codes > 128 can be either signal death OR normal exit
        # (e.g., 3000 % 256 = 184). Since the process exited within
        # the timeout, treat any exit as PASS unless it's 139 (SIGSEGV),
        # 134 (SIGABRT), 138 (SIGBUS) or 136 (SIGFPE), which indicate real
        # crashes, or 137 (SIGKILL): the timeout kill happens in the other
        # branch, so here it means the system killed the program, which is
        # what macOS does to an executable whose code signature is invalid.
        if [ $ec -eq 139 ] || [ $ec -eq 134 ] || [ $ec -eq 138 ] || [ $ec -eq 136 ] || [ $ec -eq 137 ]; then
            echo "FAIL: $name (crash sig$((ec - 128)))"
            FAIL=$((FAIL + 1))
            FAILED_LIST="$FAILED_LIST $name"
        else
            echo "PASS: $name"
            PASS=$((PASS + 1))
        fi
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
