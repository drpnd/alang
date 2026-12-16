#!/bin/bash
# iOS tests (macOS only): what dfvm-as writes for iOS, run in the iOS
# simulator.
#
#   1. The calls between alang and C (c_host.al with c_host_test.c): with
#      the C library on macOS (--object --libc), then in the simulator
#      (--object --target=ios-simulator).
#   2. The example app (examples/ios/build.sh --no-run) builds: life.al,
#      lib/ios.al and the Swift package ios/AlangKit for the simulator.
#   3. Every example that finishes by itself prints the same and ends with
#      the same status in the simulator as on macOS.
#   4. The DFVM test suite in the simulator (run_dfvm_tests.sh with
#      DFVM_IOS_SIM=1).
#
# Usage:
#   ./selfhost/tests/run_ios_tests.sh
#
# Environment:
#   ALANG_COMPILER, DFVM_AS   see common.sh
#   IOS_DEVICE                the simulator to run in: a name or UDID that
#                             xcrun simctl knows; default: the booted one
#   IOS_SUITE=0               leave out part 4, which takes a few minutes
#
# Without a booted simulator (and without IOS_DEVICE) only the macOS half
# of part 1 and part 2 run.  Boot one with "xcrun simctl boot 'iPhone 18 Pro'" or
# open Simulator.app.

set +e

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMPDIR="$(mktemp -d)"
trap "rm -rf $TMPDIR" EXIT

PASS=0
FAIL=0
SKIP=0

. "$ROOT/selfhost/tests/common.sh"

if [ "$(uname -s)" != "Darwin" ]; then
    echo "SKIP: the iOS tests need macOS and Xcode"
    exit 0
fi
if ! use_compiler; then
    echo "FAIL: could not build L1 with the bootstrap compiler"
    exit 1
fi
cd "$ROOT"
if ! use_dfvm_as "$TMPDIR"; then
    echo "FAIL: could not build the DFVM assembler (selfhost/dfvm_as.al)"
    [ -f "$TMPDIR/dfvm-as.log" ] && cat "$TMPDIR/dfvm-as.log"
    exit 1
fi

MAC_SDK="$(xcrun --sdk macosx --show-sdk-path)"
SIM_SDK="$(xcrun --sdk iphonesimulator --show-sdk-path 2> /dev/null)"
DEVICE="${IOS_DEVICE:-}"
if [ -z "$DEVICE" ] && xcrun simctl list devices booted 2> /dev/null | grep -q Booted; then
    DEVICE=booted
fi
if [ -z "$SIM_SDK" ]; then
    echo "note: no iOS simulator SDK (Xcode) - the simulator is left out"
    DEVICE=""
fi
[ -z "$DEVICE" ] && echo "note: no simulator is booted - the simulator is left out"

pass() { echo "PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL: $1"; FAIL=$((FAIL + 1)); }

# link_sim EXE OBJECT...
link_sim() {
    local exe="$1"
    shift
    ld -arch arm64 -platform_version ios-simulator 18.0 18.0 -o "$exe" "$@" \
        -l System -syslibroot "$SIM_SDK" -e _alang_main
}

# run_limited SECONDS OUT COMMAND...
# Runs the command with its output in OUT and stdin from /dev/null; gives
# its status, or 124 when it was stopped after SECONDS.
run_limited() {
    local secs="$1" out="$2"
    shift 2
    "$@" < /dev/null > "$out" 2> /dev/null &
    local pid=$! n=0
    while kill -0 $pid 2> /dev/null; do
        if [ $n -ge $((secs * 10)) ]; then
            kill -9 $pid 2> /dev/null
            wait $pid 2> /dev/null
            return 124
        fi
        sleep 0.1
        n=$((n + 1))
    done
    wait $pid
}

echo "============================================"
echo "  iOS: calls between alang and C"
echo "============================================"
compile_asm "$ROOT/selfhost/tests/c_host.al" "$TMPDIR/c_host.dfasm" "$TMPDIR/c_host.log" \
    || { cat "$TMPDIR/c_host.log"; exit 1; }
if "$DFVM_AS" "$TMPDIR/c_host.dfasm" "$TMPDIR/c_host_mac.o" --object --libc > "$TMPDIR/c.log" 2>&1 \
    && clang -O1 -o "$TMPDIR/c_host_mac" "$ROOT/selfhost/tests/c_host_test.c" \
        "$TMPDIR/c_host_mac.o" >> "$TMPDIR/c.log" 2>&1; then
    out=$("$TMPDIR/c_host_mac")
    if [ $? -eq 0 ]; then
        pass "c_host on macOS (--libc): $(echo "$out" | tail -1)"
    else
        fail "c_host on macOS (--libc)"
        echo "$out"
    fi
else
    fail "c_host on macOS (--libc): could not build"
    cat "$TMPDIR/c.log"
fi
if [ -n "$DEVICE" ]; then
    if "$DFVM_AS" "$TMPDIR/c_host.dfasm" "$TMPDIR/c_host_sim.o" --object --target=ios-simulator \
            > "$TMPDIR/c.log" 2>&1 \
        && xcrun -sdk iphonesimulator clang -target arm64-apple-ios18.0-simulator -O1 \
            -o "$TMPDIR/c_host_sim" "$ROOT/selfhost/tests/c_host_test.c" \
            "$TMPDIR/c_host_sim.o" >> "$TMPDIR/c.log" 2>&1; then
        out=$(xcrun simctl spawn "$DEVICE" "$TMPDIR/c_host_sim")
        if [ $? -eq 0 ]; then
            pass "c_host in the simulator: $(echo "$out" | tail -1)"
        else
            fail "c_host in the simulator"
            echo "$out"
        fi
    else
        fail "c_host for the simulator: could not build"
        cat "$TMPDIR/c.log"
    fi
fi

if [ -n "$SIM_SDK" ]; then
    if ALANG_COMPILER="$ALANG_COMPILER" DFVM_AS="$DFVM_AS" \
            bash "$ROOT/examples/ios/build.sh" --no-run "$TMPDIR/app" > "$TMPDIR/app.log" 2>&1 \
        && [ -x "$TMPDIR/app/Life.app/Life" ]; then
        pass "examples/ios: Life.app builds for the simulator"
    else
        fail "examples/ios: Life.app does not build"
        cat "$TMPDIR/app.log"
    fi
fi

if [ -n "$DEVICE" ]; then
    echo ""
    echo "============================================"
    echo "  iOS: the examples, macOS and the simulator"
    echo "============================================"
    for al_file in "$ROOT"/examples/*.al; do
        name=$(basename "$al_file" .al)
        [ "$name" = "simple" ] && continue
        src=$(example_source "$al_file" "$TMPDIR")
        compile_asm "$src" "$TMPDIR/$name.dfasm" "$TMPDIR/$name.log" || continue
        "$DFVM_AS" "$TMPDIR/$name.dfasm" "$TMPDIR/$name.mac" --exec > "$TMPDIR/$name.log" 2>&1 \
            || continue
        # the reference: on macOS, finished within 2 seconds
        run_limited 2 "$TMPDIR/$name.mac.out" "$TMPDIR/$name.mac"
        want=$?
        if [ $want -eq 124 ]; then
            SKIP=$((SKIP + 1))
            continue
        fi
        if ! "$DFVM_AS" "$TMPDIR/$name.dfasm" "$TMPDIR/$name.o" --object --target=ios-simulator \
                > "$TMPDIR/$name.log" 2>&1 \
            || ! link_sim "$TMPDIR/$name.sim" "$TMPDIR/$name.o" >> "$TMPDIR/$name.log" 2>&1; then
            fail "$name: could not build for the simulator"
            cat "$TMPDIR/$name.log"
            continue
        fi
        run_limited 10 "$TMPDIR/$name.sim.out" xcrun simctl spawn "$DEVICE" "$TMPDIR/$name.sim"
        got=$?
        if [ $got -ne $want ]; then
            fail "$name: status $got in the simulator, $want on macOS"
        elif ! cmp -s "$TMPDIR/$name.mac.out" "$TMPDIR/$name.sim.out"; then
            fail "$name: the output differs"
            diff "$TMPDIR/$name.mac.out" "$TMPDIR/$name.sim.out" | head -10
        else
            pass "$name"
        fi
    done
    echo "($SKIP examples run on until stopped and are left out)"
fi

SUITE=0
if [ -n "$DEVICE" ] && [ "${IOS_SUITE:-1}" != "0" ]; then
    echo ""
    echo "============================================"
    echo "  iOS: the DFVM test suite in the simulator"
    echo "============================================"
    DFVM_AS="$DFVM_AS" DFVM_IOS_SIM=1 DFVM_IOS_DEVICE="$DEVICE" \
        bash "$ROOT/selfhost/tests/run_dfvm_tests.sh" > "$TMPDIR/suite.log" 2>&1
    SUITE=$?
    grep -E '^FAIL' "$TMPDIR/suite.log"
    grep -E 'Results:' "$TMPDIR/suite.log"
fi

echo ""
echo "============================================"
echo "  iOS results: $PASS passed, $FAIL failed"
[ $SUITE -ne 0 ] && echo "  and the DFVM test suite failed in the simulator"
echo "============================================"
[ $FAIL -eq 0 ] && [ $SUITE -eq 0 ]
