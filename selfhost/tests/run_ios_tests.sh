#!/bin/bash
# iOS tests (macOS only): what dfvm-as writes for iOS, run in the iOS
# simulator.
#
#   1. The calls between alang and C (c_host.al with c_host_test.c): with
#      the C library on macOS (--object --libc), then in the simulator
#      (--object --target=ios-simulator).
#   2. The apps: the examples Life, Gallery and Notes build for the simulator
#      (examples/ios/build.sh --no-run, which uses ios/alang-app.sh), and
#      so does the Xcode project examples/ios/Examples.xcodeproj
#      (xcodebuild), which is what ios/alang-xcode.py writes.  The test app
#      of lib/ios.al and AlangKit (lib/tests/ios_test.al) runs in the
#      simulator and passes its checks.  With IOS_TEAM the examples are
#      also built for a device and signed by Xcode with that team.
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
#   IOS_XCODE=0               leave out the builds with xcodebuild
#   IOS_TEAM                  a team of Xcode's accounts: build the examples
#                             for a device too (this may register their
#                             bundle IDs with the team)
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
    echo "FAIL: could not build the compiler (L1) with the seed"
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
    echo ""
    echo "============================================"
    echo "  iOS: the apps"
    echo "============================================"
    export ALANG_COMPILER DFVM_AS
    for app in life gallery notes; do
        name="$(echo "${app:0:1}" | tr a-z A-Z)${app:1}"
        if bash "$ROOT/examples/ios/build.sh" --app $app --no-run "$TMPDIR/app" \
                > "$TMPDIR/app.log" 2>&1 \
            && [ -x "$TMPDIR/app/$name.app/$name" ]; then
            pass "examples/ios: $name.app builds for the simulator"
        else
            fail "examples/ios: $name.app does not build"
            cat "$TMPDIR/app.log"
        fi
    done
    if python3 "$ROOT/ios/alang-xcode.py" --check --project Examples --root "$ROOT" \
            "$ROOT/examples/ios" "$ROOT/examples/ios/life.al" "$ROOT/examples/ios/gallery.al" \
            "$ROOT/examples/ios/notes.al:::local"; then
        pass "examples/ios: Examples.xcodeproj is what ios/alang-xcode.py writes"
    else
        fail "examples/ios: Examples.xcodeproj differs (examples/ios/build.sh --project)"
    fi
    if [ "${IOS_XCODE:-1}" != "0" ]; then
        for name in Life Gallery Notes; do
            if xcodebuild -project "$ROOT/examples/ios/Examples.xcodeproj" -scheme $name \
                    -destination "generic/platform=iOS Simulator" \
                    -derivedDataPath "$TMPDIR/xcode" -quiet build \
                    ALANG_COMPILER="$ALANG_COMPILER" DFVM_AS="$DFVM_AS" > "$TMPDIR/xc.log" 2>&1 \
                && [ -x "$TMPDIR/xcode/Build/Products/Debug-iphonesimulator/$name.app/$name" ]; then
                pass "examples/ios: $name builds with xcodebuild for the simulator"
            else
                fail "examples/ios: $name does not build with xcodebuild"
                grep -E "error|failed" "$TMPDIR/xc.log" | head -20
            fi
            [ -n "${IOS_TEAM:-}" ] || continue
            if xcodebuild -project "$ROOT/examples/ios/Examples.xcodeproj" -scheme $name \
                    -destination "generic/platform=iOS" -allowProvisioningUpdates \
                    -derivedDataPath "$TMPDIR/xcode" -quiet build DEVELOPMENT_TEAM="$IOS_TEAM" \
                    ALANG_COMPILER="$ALANG_COMPILER" DFVM_AS="$DFVM_AS" > "$TMPDIR/xc.log" 2>&1 \
                && codesign -v "$TMPDIR/xcode/Build/Products/Debug-iphoneos/$name.app" 2> /dev/null; then
                pass "examples/ios: $name builds for a device, signed by team $IOS_TEAM"
            else
                fail "examples/ios: $name does not build for a device"
                grep -E "error|failed" "$TMPDIR/xc.log" | head -20
            fi
        done
    fi
fi

if [ -n "$DEVICE" ]; then
    # the test app: its lines of FAIL and "N of N checks passed".  With
    # deno its requests and its WebSocket go to the server of
    # lib/tests/net_serve.js on this machine, which the simulator reaches
    # at 127.0.0.1 (the app is built with --local for that)
    if "$ROOT/ios/alang-app.sh" --name AlangTest --id org.alang.test --local "$ROOT/lib/tests/ios_test.al" \
            "$TMPDIR/app" "$ROOT/ios/app/AlangApp.swift" "$ROOT/lib/tests/ios_test.swift" \
            > "$TMPDIR/test.log" 2>&1 \
        && xcrun simctl install "$DEVICE" "$TMPDIR/app/AlangTest.app" >> "$TMPDIR/test.log" 2>&1; then
        server_pid=""
        if command -v deno > /dev/null; then
            deno run -A "$ROOT/lib/tests/net_serve.js" 0 > "$TMPDIR/serve.out" 2> /dev/null &
            server_pid=$!
            for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
                grep -q listening "$TMPDIR/serve.out" 2> /dev/null && break
                sleep 0.25
            done
            port="$(sed -n 's/^listening //p' "$TMPDIR/serve.out")"
            [ -n "$port" ] && export SIMCTL_CHILD_ALANG_TEST_SERVER="http://127.0.0.1:$port"
        else
            echo "note: no deno - the requests and the WebSocket of lib/ios.al are left out"
        fi
        run_limited 60 "$TMPDIR/test.out" \
            xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.test
        unset SIMCTL_CHILD_ALANG_TEST_SERVER
        [ -n "$server_pid" ] && kill "$server_pid" 2> /dev/null
        xcrun simctl uninstall "$DEVICE" org.alang.test > /dev/null 2>&1
        result="$(grep -E "checks passed" "$TMPDIR/test.out" | tr -d '\r')"
        n="${result%% of *}"
        m="${result#* of }"
        m="${m%% *}"
        if [ -n "$result" ] && [ "$n" = "$m" ] && ! grep -q "^FAIL" "$TMPDIR/test.out"; then
            pass "lib/ios.al and AlangKit in the simulator: $result"
        else
            fail "lib/ios.al and AlangKit in the simulator"
            grep -v "^objc\[" "$TMPDIR/test.out" | tr -d '\r' | head -40
        fi
    else
        fail "lib/tests/ios_test.al: the app does not build"
        cat "$TMPDIR/test.log"
    fi
fi

if [ -n "$DEVICE" ]; then
    echo ""
    echo "============================================"
    echo "  iOS: the examples, macOS and the simulator"
    echo "============================================"
    for al_file in "$ROOT"/examples/*.al; do
        name=$(basename "$al_file" .al)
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
