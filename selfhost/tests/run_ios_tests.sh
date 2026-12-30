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
#      simulator and passes its checks, and has its texts in Japanese and
#      in English (--strings).  The page of what a view says
#      (lib/tests/ios_views.al) gets the size of the window and of the
#      letters, and the event "size" when the letters grow.  Videos with
#      sound are made anew whole and stopped (ALANG_TEST_VIDEO).  The view
#      of a conversation (lib/tests/ios_talk.al) keeps its end and its
#      place, with ten thousand messages and with 1, 5, 11 and 200, also
#      when the app comes back from behind Settings (ALANG_TEST_SHORT).
#      The ground of a bar, a picture behind views, a bar that the keyboard
#      covers, the colors of a progress, the sizes of letters, the corners
#      of a picture shown whole and VoiceOver's button of a view with a
#      label (lib/tests/ios_ground.al), in light and in dark, with
#      pictures of the screen that lib/tests/ios_shot.py looks at.
#      With IOS_TEAM the examples are also built for a device and signed by
#      Xcode with that team.
#   3. The life of an app (lib/tests/ios_wake.al): its keys of Info.plist
#      and entitlements (ios/alang-xcode.py and ios/alang-app.sh), its
#      events in front and behind, a start in the background for a push
#      (xcrun simctl push) with the network on a thread, the addresses of
#      its scheme that another app (lib/tests/ios_open.al) hands to it
#      while it runs and to start it, ios_open_app, and its notification
#      service extension
#      (ios_wake_service.al), built with Xcode and run by a host of it
#      (ios_service_host.swift).
#   4. lib/udp.al and lib/quic.al against their checks of lib/tests, and
#      the waits for a descriptor or a time, in the simulator.
#   5. Every example that finishes by itself prints the same and ends with
#      the same status in the simulator as on macOS.
#   6. The DFVM test suite in the simulator (run_dfvm_tests.sh with
#      DFVM_IOS_SIM=1).
#
# Usage:
#   ./selfhost/tests/run_ios_tests.sh
#
# Environment:
#   ALANG_COMPILER, DFVM_AS   see common.sh
#   IOS_DEVICE                the simulator to run in: a name or UDID that
#                             xcrun simctl knows; default: the booted one
#   IOS_SUITE=0               leave out part 6, which takes a few minutes
#   IOS_XCODE=0               leave out the builds with xcodebuild
#   IOS_TEAM                  a team of Xcode's accounts: build the examples
#                             for a device too (this may register their
#                             bundle IDs with the team)
#   IOS_TALK_ROUNDS           how often a short talk is sent behind Settings
#                             and back for each wait (0, 50, 200, 500 ms)
#                             before a message comes; default 2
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

# talk_away OUT ID PID: while the process PID runs, send the app ID behind
# Settings and bring it back whenever its output OUT has a line "away K"
# (K = 1, 2, ...).
talk_away() {
    local out="$1" id="$2" pid="$3" k=1
    while kill -0 "$pid" 2> /dev/null; do
        if tr -d '\r' < "$out" 2> /dev/null | grep -qx "away $k"; then
            xcrun simctl launch "$DEVICE" com.apple.Preferences > /dev/null 2>&1
            sleep 1.5
            xcrun simctl launch "$DEVICE" "$id" > /dev/null 2>&1
            k=$((k + 1))
        fi
        sleep 0.1
    done
}

# ground_shots OUT PID NAME ROOT: while the process PID runs, take a
# picture of the screen whenever its output OUT has a new line "shot SHOT
# CHECK ..." and have lib/tests/ios_shot.py look at it (ROOT: the color of
# the page as shown); a line "pass" or "FAIL" for each, NAME before it.
ground_shots() {
    local out="$1" pid="$2" name="$3" root="$4" seen=0 n line w
    while :; do
        n="$(grep -a -c '^shot ' "$out" 2> /dev/null)"
        while [ "$seen" -lt "${n:-0}" ]; do
            seen=$((seen + 1))
            line="$(grep -a '^shot ' "$out" | sed -n "${seen}p" | tr -d '\r')"
            set -- $line
            local shot="$2"
            shift 2
            xcrun simctl io "$DEVICE" screenshot "$TMPDIR/ground-$shot.png" > /dev/null 2>&1
            w="$(grep -a '^screen ' "$out" | head -1 | tr -d '\r' | awk '{ print $2 }')"
            if python3 "$ROOT/lib/tests/ios_shot.py" "$TMPDIR/ground-$shot.png" "$w" "$root" "$@" \
                    > "$TMPDIR/shot.out" 2>&1; then
                echo "pass $name $shot: $(cat "$TMPDIR/shot.out")"
            else
                echo "FAIL $name $shot: $(cat "$TMPDIR/shot.out")"
            fi
        done
        kill -0 "$pid" 2> /dev/null || break
        sleep 0.2
    done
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
            --plist "$ROOT/examples/ios/gallery.plist" "$ROOT/examples/ios/notes.al:::local"; then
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
    if "$ROOT/ios/alang-app.sh" --name AlangTest --id org.alang.test --local \
            --plist "$ROOT/lib/tests/ios_test.plist" --strings "$ROOT/lib/tests/ios_strings" \
            --entitlements "$ROOT/lib/tests/ios_test.entitlements" "$ROOT/lib/tests/ios_test.al" \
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
        # in Berlin: lib/time.al and Foundation on both sides of its summer
        # time; the camera allowed, so that nobody is asked (the simulator
        # has none); the pictures of lib/tests/pictures
        xcrun simctl privacy "$DEVICE" grant camera org.alang.test > /dev/null 2>&1
        SIMCTL_CHILD_TZ=Europe/Berlin SIMCTL_CHILD_ALANG_TEST_PICTURES="$ROOT/lib/tests/pictures" \
            run_limited 60 "$TMPDIR/test.out" \
            xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.test
        unset SIMCTL_CHILD_ALANG_TEST_SERVER
        if [ -n "$server_pid" ]; then
            kill "$server_pid" 2> /dev/null
            wait "$server_pid" 2> /dev/null
        fi
        # a file of 100 MB read in pieces on a thread, in a start of its own;
        # one reading of the position, as the person allows it and not
        head -c 104857600 /dev/urandom > "$TMPDIR/big.bin"
        big_sha="$(shasum -a 256 "$TMPDIR/big.bin" | cut -d' ' -f1)"
        SIMCTL_CHILD_ALANG_TEST_BIG="$TMPDIR/big.bin" SIMCTL_CHILD_ALANG_TEST_BIG_SHA="$big_sha" \
            run_limited 60 "$TMPDIR/big.out" \
            xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.test
        rm -f "$TMPDIR/big.bin"
        if grep -q "6 of 6 checks passed" "$TMPDIR/big.out"; then
            pass "a file of 100 MB in, in pieces, with less than 20 MB of memory: $(sed -n 's/^note: the file of 100 MB: [0-9]* [0-9a-f]* \([0-9-]*\).*/\1 MB/p' "$TMPDIR/big.out" | tr -d '\r')"
        else
            fail "a file of 100 MB in, in pieces"
            grep -v "^objc\[" "$TMPDIR/big.out" | tr -d '\r' | head -10
        fi
        # videos with sound made anew (3 and 30 seconds), with it and
        # without, and stopped at 10, 50 and 90 of 100, in a start of its own
        SIMCTL_CHILD_ALANG_TEST_VIDEO=1 SIMCTL_CHILD_ALANG_TEST_PICTURES="$ROOT/lib/tests/pictures" \
            run_limited 120 "$TMPDIR/video.out" \
            xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.test
        result="$(grep -E "checks passed" "$TMPDIR/video.out" | tr -d '\r')"
        if [ -n "$result" ] && ! grep -q FAIL "$TMPDIR/video.out"; then
            pass "videos with sound, whole and stopped: $result"
        else
            fail "videos with sound, whole and stopped"
            grep -E "FAIL|got:|want:" "$TMPDIR/video.out" | tr -d '\r' | head -20
            [ -z "$result" ] && echo "  (no answer within 120 seconds)"
        fi
        xcrun simctl location "$DEVICE" set 35.68123,139.76712 > /dev/null 2>&1
        xcrun simctl privacy "$DEVICE" grant location org.alang.test > /dev/null 2>&1
        SIMCTL_CHILD_ALANG_TEST_POSITION=granted run_limited 30 "$TMPDIR/pos1.out" \
            xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.test
        xcrun simctl privacy "$DEVICE" revoke location org.alang.test > /dev/null 2>&1
        SIMCTL_CHILD_ALANG_TEST_POSITION=denied run_limited 30 "$TMPDIR/pos2.out" \
            xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.test
        xcrun simctl location "$DEVICE" clear > /dev/null 2>&1
        if grep -q "3 of 3 checks passed" "$TMPDIR/pos1.out" && grep -q "1 of 1 checks passed" "$TMPDIR/pos2.out"; then
            pass "the position once: the place of simctl, simulated; and the person's no"
        else
            fail "the position once"
            cat "$TMPDIR/pos1.out" "$TMPDIR/pos2.out" | grep -v "^objc\[" | tr -d '\r' | head -10
        fi
        # its languages (--strings): the texts of its Info.plist in the
        # language that it is started in, as a person sets it for the app
        if plutil -extract CFBundleLocalizations json -o - "$TMPDIR/app/AlangTest.app/Info.plist" 2> /dev/null \
                | grep -qx '\["en","ja"\]' \
            && [ -f "$TMPDIR/app/AlangTest.app/ja.lproj/InfoPlist.strings" ]; then
            pass "ios/alang-app.sh --strings: the folders of the languages, and CFBundleLocalizations"
        else
            fail "ios/alang-app.sh --strings: the folders of the languages, and CFBundleLocalizations"
        fi
        for lang in ja en; do
            SIMCTL_CHILD_ALANG_TEST_STRINGS=$lang run_limited 30 "$TMPDIR/strings.out" \
                xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.test \
                -AppleLanguages "($lang)"
            if grep -q "4 of 4 checks passed" "$TMPDIR/strings.out"; then
                pass "the texts of the Info.plist in the app's language: $lang"
            else
                fail "the texts of the Info.plist in the app's language: $lang"
                grep -v "^objc\[" "$TMPDIR/strings.out" | tr -d '\r' | head -10
            fi
        done
        # a guarded secret (ios_secret_guard, ios_secret_ask): a face
        # enrolled in the simulator, and shown three seconds after the app
        # asked; the enrollment as it was afterwards.  The simulator does
        # not hold its Keychain to the access control: on a device iOS does
        enrolled="$(xcrun simctl spawn "$DEVICE" notifyutil -g com.apple.BiometricKit.enrollmentChanged 2> /dev/null \
            | awk '{ print $2 }')"
        xcrun simctl spawn "$DEVICE" notifyutil -s com.apple.BiometricKit.enrollmentChanged 1 > /dev/null 2>&1
        xcrun simctl spawn "$DEVICE" notifyutil -p com.apple.BiometricKit.enrollmentChanged > /dev/null 2>&1
        rm -f "$TMPDIR/guard.out"
        SIMCTL_CHILD_ALANG_TEST_GUARD=1 run_limited 40 "$TMPDIR/guard.out" \
            xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.test &
        guard_pid=$!
        for _ in $(seq 1 120); do
            grep -q "note: asking" "$TMPDIR/guard.out" 2> /dev/null && break
            sleep 0.25
        done
        sleep 3
        xcrun simctl spawn "$DEVICE" notifyutil -p com.apple.BiometricKit_Sim.pearl.match > /dev/null 2>&1
        wait $guard_pid
        if [ "${enrolled:-0}" != "1" ]; then
            xcrun simctl spawn "$DEVICE" notifyutil -s com.apple.BiometricKit.enrollmentChanged 0 > /dev/null 2>&1
            xcrun simctl spawn "$DEVICE" notifyutil -p com.apple.BiometricKit.enrollmentChanged > /dev/null 2>&1
        fi
        if grep -q "8 of 8 checks passed" "$TMPDIR/guard.out"; then
            pass "a guarded secret: not given by ios_secret, given by ios_secret_ask after the face"
        else
            fail "a guarded secret"
            grep -v "^objc\[" "$TMPDIR/guard.out" | tr -d '\r' | head -10
        fi
        # the page of what a view says (lib/tests/ios_views.al): the size of
        # the window and of the letters, and the event "size" when the
        # simulator's letters grow and shrink again (its heading, chosen and
        # hidden texts are for the Accessibility Inspector)
        if "$ROOT/ios/alang-app.sh" --name ViewsTest --id org.alang.viewstest \
                "$ROOT/lib/tests/ios_views.al" "$TMPDIR/views" > "$TMPDIR/views.log" 2>&1 \
            && xcrun simctl install "$DEVICE" "$TMPDIR/views/ViewsTest.app" >> "$TMPDIR/views.log" 2>&1; then
            letters="$(xcrun simctl ui "$DEVICE" content_size 2> /dev/null)"
            xcrun simctl ui "$DEVICE" content_size large > /dev/null 2>&1
            run_limited 20 "$TMPDIR/views.out" xcrun simctl launch --console-pty \
                --terminate-running-process "$DEVICE" org.alang.viewstest --quit &
            views_pid=$!
            sleep 4
            xcrun simctl ui "$DEVICE" content_size extra-large > /dev/null 2>&1
            sleep 2
            xcrun simctl ui "$DEVICE" content_size large > /dev/null 2>&1
            wait $views_pid
            case "$letters" in
                extra-small|small|medium|large|extra-large|extra-extra-large|extra-extra-extra-large|accessibility-*)
                    xcrun simctl ui "$DEVICE" content_size "$letters" > /dev/null 2>&1 ;;
            esac
            tr -d '\r' < "$TMPDIR/views.out" | sed -n 's/^views: //p' > "$TMPDIR/views.lines"
            if head -1 "$TMPDIR/views.lines" | grep -qE '^width [1-9][0-9.]* height [1-9][0-9.]* letters 100$' \
                && sed -n 2p "$TMPDIR/views.lines" | grep -q ' letters 112$' \
                && sed -n 3p "$TMPDIR/views.lines" | grep -q ' letters 100$'; then
                pass "the size of the window and of the letters, and the event size: $(head -1 "$TMPDIR/views.lines")"
            else
                fail "the size of the window and of the letters, and the event size"
                cat "$TMPDIR/views.lines"
            fi
            xcrun simctl uninstall "$DEVICE" org.alang.viewstest > /dev/null 2>&1
        else
            fail "lib/tests/ios_views.al does not build"
            tail -20 "$TMPDIR/views.log"
        fi
        # the secret that the app kept: there after a new start of the app,
        # and read by a program linked as an extension of it is, with the
        # keychain group that they share (ios_secret_ext.al)
        SIMCTL_CHILD_ALANG_TEST_AGAIN=1 run_limited 30 "$TMPDIR/again.out" \
            xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.test
        if grep -q "2 of 2 checks passed" "$TMPDIR/again.out"; then
            pass "a secret of the Keychain stays when the app starts anew"
        else
            fail "a secret of the Keychain stays when the app starts anew"
            grep -v "^objc\[" "$TMPDIR/again.out" | tr -d '\r' | head -10
        fi
        if "$ROOT/ios/alang-object.sh" --target=ios-simulator "$ROOT/lib/tests/ios_secret_ext.al" \
                "$TMPDIR/secret_ext.o" > "$TMPDIR/secret.log" 2>&1 \
            && derq query -f xml -i "$ROOT/lib/tests/ios_secret_ext.entitlements" -o "$TMPDIR/secret.der" --raw \
            && xcrun -sdk iphonesimulator swiftc -target arm64-apple-ios18.0-simulator -sdk "$SIM_SDK" \
                -swift-version 5 -parse-as-library -O -module-name SecretHost -package-name AlangKit \
                -import-objc-header "$ROOT/ios/AlangKit/Sources/CAlang/include/alang.h" \
                "$ROOT"/ios/AlangKit/Sources/AlangCore/*.swift "$ROOT/lib/tests/ios_secret_host.swift" \
                "$TMPDIR/secret_ext.o" -o "$TMPDIR/secret_host" \
                -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements \
                -Xlinker "$ROOT/lib/tests/ios_secret_ext.entitlements" \
                -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __ents_der -Xlinker "$TMPDIR/secret.der" \
                >> "$TMPDIR/secret.log" 2>&1 \
            && codesign -s - -f "$TMPDIR/secret_host" >> "$TMPDIR/secret.log" 2>&1; then
            run_limited 20 "$TMPDIR/secret.out" xcrun simctl spawn "$DEVICE" "$TMPDIR/secret_host"
            if grep -qx "extension read: from the app" "$TMPDIR/secret.out" \
                && grep -qx "extension dropped it: 1" "$TMPDIR/secret.out"; then
                pass "the extension reads the secret of the app's keychain group, and drops it"
            else
                fail "the extension reads the secret of the app's keychain group, and drops it"
                head -10 "$TMPDIR/secret.out"
            fi
        else
            fail "the program of the extension's secret does not build"
            cat "$TMPDIR/secret.log"
        fi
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
    # the view of a conversation on the screen: ten thousand messages, the
    # end and the place kept while messages come above and below
    if "$ROOT/ios/alang-app.sh" --name TalkTest --id org.alang.talktest "$ROOT/lib/tests/ios_talk.al" \
            "$TMPDIR/talk" "$ROOT/ios/app/AlangApp.swift" "$ROOT/lib/tests/ios_test.swift" \
            > "$TMPDIR/talk.log" 2>&1 \
        && xcrun simctl install "$DEVICE" "$TMPDIR/talk/TalkTest.app" >> "$TMPDIR/talk.log" 2>&1; then
        run_limited 90 "$TMPDIR/talk.out" \
            xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.talktest
        result="$(grep -E "checks passed" "$TMPDIR/talk.out" | tr -d '\r')"
        if [ -n "$result" ] && [ "${result%% of *}" = "$(echo "$result" | sed 's/.* of \([0-9]*\) .*/\1/')" ] \
            && ! grep -q "^FAIL" "$TMPDIR/talk.out"; then
            pass "the view of a conversation in the simulator: $result"
        else
            fail "the view of a conversation in the simulator"
            grep -v "^objc\[" "$TMPDIR/talk.out" | tr -d '\r' | head -20
        fi
        # a talk of 1, 5, 11 and 200 messages of one line: the end at the
        # bar as it begins, when one comes, when one comes as the app
        # comes back from behind Settings (IOS_TALK_ROUNDS times for each
        # wait after "active"), after ios_scroll_to to the last one; 200
        # scrolled to the middle keep their place (request 62)
        for n in 1 5 11 200; do
            SIMCTL_CHILD_ALANG_TEST_SHORT=$n SIMCTL_CHILD_ALANG_TEST_ROUNDS="${IOS_TALK_ROUNDS:-2}" \
                run_limited 300 "$TMPDIR/short$n.out" \
                xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.talktest &
            talk_away "$TMPDIR/short$n.out" org.alang.talktest $!
            wait
            xcrun simctl terminate "$DEVICE" com.apple.Preferences > /dev/null 2>&1
            result="$(grep -a -E "checks passed" "$TMPDIR/short$n.out" | tr -d '\r')"
            if [ -n "$result" ] && [ "${result%% of *}" = "$(echo "$result" | sed 's/.* of \([0-9]*\) .*/\1/')" ] \
                && ! grep -a -q "^FAIL" "$TMPDIR/short$n.out"; then
                pass "a talk of $n one-line messages stays at its end, also when the app comes back: $result"
            else
                fail "a talk of $n one-line messages stays at its end, also when the app comes back"
                grep -a -v -E "^objc\[|^away " "$TMPDIR/short$n.out" | tr -d '\r' | head -20
            fi
        done
        xcrun simctl uninstall "$DEVICE" org.alang.talktest > /dev/null 2>&1
    else
        fail "lib/tests/ios_talk.al: the app does not build"
        cat "$TMPDIR/talk.log"
    fi
    # the ground of a bar, a picture behind views, a bar under the
    # keyboard and the small things of request 60, in light and in dark,
    # with pictures of the screen (lib/tests/ios_ground.al, ios_shot.py)
    if "$ROOT/ios/alang-app.sh" --name GroundTest --id org.alang.groundtest "$ROOT/lib/tests/ios_ground.al" \
            "$TMPDIR/ground" "$ROOT/ios/app/AlangApp.swift" "$ROOT/lib/tests/ios_test.swift" \
            > "$TMPDIR/ground.log" 2>&1 \
        && xcrun simctl install "$DEVICE" "$TMPDIR/ground/GroundTest.app" >> "$TMPDIR/ground.log" 2>&1; then
        appearance="$(xcrun simctl ui "$DEVICE" appearance 2> /dev/null)"
        for mode in light dark; do
            xcrun simctl ui "$DEVICE" appearance $mode > /dev/null 2>&1
            if [ $mode = dark ]; then color='#182136'; else color='#f9f6f0'; fi
            for page in bar behind small tabs; do
                rm -f "$TMPDIR/ground.out"
                SIMCTL_CHILD_ALANG_TEST_GROUND=$page run_limited 90 "$TMPDIR/ground.out" \
                    xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" org.alang.groundtest &
                ground_shots "$TMPDIR/ground.out" $! "$page ($mode)" "$color" > "$TMPDIR/shots.out"
                wait
                result="$(grep -a -E "checks passed" "$TMPDIR/ground.out" | tr -d '\r')"
                if [ -n "$result" ] && [ "${result%% of *}" = "$(echo "$result" | sed 's/.* of \([0-9]*\) .*/\1/')" ] \
                    && ! grep -a -q "^FAIL" "$TMPDIR/ground.out" && ! grep -q "^FAIL" "$TMPDIR/shots.out" \
                    && [ "$(grep -c "^pass" "$TMPDIR/shots.out")" -ge 1 ]; then
                    pass "request 60, $page in $mode: $result, $(grep -c "^pass" "$TMPDIR/shots.out") pictures of the screen"
                else
                    fail "request 60, $page in $mode"
                    cat "$TMPDIR/shots.out"
                    grep -a -v "^objc\[" "$TMPDIR/ground.out" | tr -d '\r' | head -20
                fi
            done
        done
        case "$appearance" in
            light|dark) xcrun simctl ui "$DEVICE" appearance "$appearance" > /dev/null 2>&1 ;;
        esac
        xcrun simctl uninstall "$DEVICE" org.alang.groundtest > /dev/null 2>&1
    else
        fail "lib/tests/ios_ground.al: the app does not build"
        tail -20 "$TMPDIR/ground.log"
    fi
fi

# wake_wait FILE LINE SECONDS
# Waits until FILE has the line LINE: 0, or 1 after SECONDS.
wake_wait() {
    local n=0
    while [ $n -lt $(($3 * 10)) ]; do
        grep -qxF "$2" "$1" 2> /dev/null && return 0
        sleep 0.1
        n=$((n + 1))
    done
    return 1
}

# wake_has FILE NAME LINE...
# One check: FILE has every LINE.
wake_has() {
    local file="$1" name="$2" line missing=""
    shift 2
    for line in "$@"; do
        grep -qxF "$line" "$file" 2> /dev/null || missing="$missing [$line]"
    done
    if [ -z "$missing" ]; then
        pass "$name"
    else
        fail "$name: no line$missing"
        sed 's/^/    /' "$file" 2> /dev/null | head -30
    fi
}

if [ -n "$SIM_SDK" ]; then
    echo ""
    echo "============================================"
    echo "  iOS: the life of an app, and its extension"
    echo "============================================"
    # the test app lib/tests/ios_wake.al with its keys and entitlements, and
    # its notification service extension ios_wake_service.al
    WAKE_APP=""
    if python3 "$ROOT/ios/alang-xcode.py" --project Wake --root "$ROOT" "$TMPDIR/wake" \
            "$ROOT/lib/tests/ios_wake.al:WakeTest:org.alang.waketest" \
            --plist "$ROOT/lib/tests/ios_wake.plist" --strings "$ROOT/lib/tests/ios_wake_strings" \
            --entitlements "$ROOT/lib/tests/ios_wake.entitlements" \
            --extension "$ROOT/lib/tests/ios_wake_service.al:WakeService" \
            --entitlements "$ROOT/lib/tests/ios_wake_service.entitlements" > "$TMPDIR/wake.log" 2>&1; then
        pass "ios/alang-xcode.py: an app with keys, entitlements and an extension"
    else
        fail "ios/alang-xcode.py: an app with keys, entitlements and an extension"
        cat "$TMPDIR/wake.log"
    fi
    if [ "${IOS_XCODE:-1}" != "0" ] && [ -d "$TMPDIR/wake/Wake.xcodeproj" ]; then
        products="$TMPDIR/xcode/Build/Products/Debug-iphonesimulator"
        if xcodebuild -project "$TMPDIR/wake/Wake.xcodeproj" -scheme WakeTest \
                -destination "generic/platform=iOS Simulator" -derivedDataPath "$TMPDIR/xcode" \
                -quiet build ALANG_COMPILER="$ALANG_COMPILER" DFVM_AS="$DFVM_AS" > "$TMPDIR/xc.log" 2>&1 \
            && [ -x "$products/WakeTest.app/PlugIns/WakeService.appex/WakeService" ]; then
            pass "the app and its extension build with xcodebuild"
            WAKE_APP="$products/WakeTest.app"
            ext="$products/WakeTest.app/PlugIns/WakeService.appex"
            links="$(otool -L "$ext"/WakeService* 2> /dev/null)"
            if echo "$links" | grep -q UserNotifications && ! echo "$links" | grep -qE "SwiftUI|UIKit"; then
                pass "the extension links neither SwiftUI nor UIKit"
            else
                fail "the extension links SwiftUI or UIKit"
            fi
            if plutil -extract NSExtension.NSExtensionPointIdentifier raw "$ext/Info.plist" 2> /dev/null \
                    | grep -qx com.apple.usernotifications.service \
                && plutil -extract UIBackgroundModes xml1 -o - "$products/WakeTest.app/Info.plist" 2> /dev/null \
                    | grep -q remote-notification; then
                pass "the keys of the app and of its extension are in their Info.plist"
            else
                fail "the keys of the app or of its extension are not in their Info.plist"
            fi
            if plutil -extract CFBundleDisplayName raw "$products/WakeTest.app/ja.lproj/InfoPlist.strings" \
                    2> /dev/null | grep -qx "起動テスト" \
                && [ -f "$products/WakeTest.app/en.lproj/InfoPlist.strings" ] \
                && grep -q "knownRegions = (en, Base, ja, );" "$TMPDIR/wake/Wake.xcodeproj/project.pbxproj"; then
                pass "ios/alang-xcode.py --strings: the texts of each language in the app"
            else
                fail "ios/alang-xcode.py --strings: the texts of each language in the app"
            fi
        else
            fail "the app and its extension do not build with xcodebuild"
            grep -E "error|failed" "$TMPDIR/xc.log" | head -20
        fi
    fi
    # without Xcode's project: alang-app.sh with the same keys and entitlements
    if "$ROOT/ios/alang-app.sh" --name WakeTest --id org.alang.waketest \
            --plist "$ROOT/lib/tests/ios_wake.plist" --entitlements "$ROOT/lib/tests/ios_wake.entitlements" \
            "$ROOT/lib/tests/ios_wake.al" "$TMPDIR/wakeapp" > "$TMPDIR/wake.log" 2>&1 \
        && plutil -extract BGTaskSchedulerPermittedIdentifiers.0 raw "$TMPDIR/wakeapp/WakeTest.app/Info.plist" \
            2> /dev/null | grep -qx org.alang.waketest.refresh \
        && otool -l "$TMPDIR/wakeapp/WakeTest.app/WakeTest" | grep -q __ents_der; then
        pass "ios/alang-app.sh: an app with keys and entitlements"
        [ -n "$WAKE_APP" ] || WAKE_APP="$TMPDIR/wakeapp/WakeTest.app"
    else
        fail "ios/alang-app.sh: an app with keys and entitlements"
        cat "$TMPDIR/wake.log"
    fi
    # the app that hands addresses to it
    OPEN_APP=""
    if "$ROOT/ios/alang-app.sh" --name OpenTest --id org.alang.opentest \
            "$ROOT/lib/tests/ios_open.al" "$TMPDIR/openapp" > "$TMPDIR/open.log" 2>&1; then
        OPEN_APP="$TMPDIR/openapp/OpenTest.app"
    else
        fail "the app of lib/tests/ios_open.al does not build"
        cat "$TMPDIR/open.log"
    fi
fi

if [ -n "$DEVICE" ] && [ -n "$WAKE_APP" ]; then
    # a server on this machine that answers "pong" and the line it got; the
    # simulator reaches it at 127.0.0.1
    python3 -c '
import socket, sys, threading
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 0))
s.listen(16)
print("listening", s.getsockname()[1], flush=True)
def serve(c):
    c.settimeout(5)
    try:
        c.sendall(b"pong " + c.recv(256))
    finally:
        c.close()
while True:
    c, _ = s.accept()
    threading.Thread(target=serve, args=(c,), daemon=True).start()
' > "$TMPDIR/pong.out" 2> /dev/null &
    pong_pid=$!
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        grep -q listening "$TMPDIR/pong.out" 2> /dev/null && break
        sleep 0.25
    done
    port="$(sed -n 's/^listening //p' "$TMPDIR/pong.out")"
    B=org.alang.waketest
    xcrun simctl uninstall "$DEVICE" $B > /dev/null 2>&1
    if [ -n "$port" ] && xcrun simctl install "$DEVICE" "$WAKE_APP" > "$TMPDIR/wake.log" 2>&1; then
        G="$(xcrun simctl get_app_container "$DEVICE" $B group.org.alang.waketest 2> /dev/null)"
        W="$G/wake.log"
        # a fetch has no push to carry the port: the app reads it here
        printf '%s' "$port" > "$G/port"
        rm -f "$W"
        xcrun simctl launch "$DEVICE" $B > /dev/null 2>&1
        wake_wait "$W" "event active 0" 15
        wake_wait "$W" "task late 0" 5
        wake_has "$W" "an app starts: main, its folders, its tasks" "main app" "group 1" \
            "bundle org.alang.waketest" "network before -1" "task 1" "task not listed 0" \
            "task scheduled 0" "main end" "task late 0"
        wake_wait "$W" "notify allowed 1" 5
        wake_has "$W" "an app starts: events foreground, active and network" "event foreground 0" \
            "event active 0" "network 1" "notify allowed 1"
        rm -f "$W"
        xcrun simctl launch "$DEVICE" com.apple.Preferences > /dev/null 2>&1
        wake_wait "$W" "event background 0" 10
        xcrun simctl terminate "$DEVICE" com.apple.Preferences > /dev/null 2>&1
        xcrun simctl launch "$DEVICE" $B > /dev/null 2>&1
        wake_wait "$W" "event active 0" 10
        wake_has "$W" "behind another app and back: inactive, background, foreground, active" \
            "event inactive 0" "event background 0" "event foreground 0" "event active 0"
        # addresses of the app's scheme, handed to it by the app of
        # lib/tests/ios_open.al as one app hands them to another (one of
        # xcrun simctl openurl waits for the person's "Open")
        if [ -n "$OPEN_APP" ] && xcrun simctl install "$DEVICE" "$OPEN_APP" > "$TMPDIR/open.log" 2>&1; then
            # while it runs, with what stands behind its #
            rm -f "$W"
            run_limited 20 "$TMPDIR/open.out" xcrun simctl launch --console-pty \
                --terminate-running-process "$DEVICE" org.alang.opentest "alangwake://x/#abc"
            wake_wait "$W" "url alangwake://x/#abc" 10
            if tr -d '\r' < "$TMPDIR/open.out" | grep -qx "open 1"; then
                pass "ios_open_app hands an address to the app of its scheme: f(1)"
            else
                fail "ios_open_app of an address of another app's scheme did not give f(1)"
                cat "$TMPDIR/open.out"
            fi
            wake_has "$W" "an address of the app's scheme comes to it while it runs, with its #" \
                "url alangwake://x/#abc"
            # ios_open_app in the app: a scheme that no app has, an address
            # of the web that no app takes, the app's own scheme
            rm -f "$W"
            run_limited 20 "$TMPDIR/open.out" xcrun simctl launch --console-pty \
                --terminate-running-process "$DEVICE" org.alang.opentest "alangwake://test-open"
            wake_wait "$W" "url alangwake://self/#me" 10
            sleep 1
            wake_has "$W" "ios_open_app: f(0) for a scheme that no app has and for the web, f(1) for its own" \
                "open nobody 0" "open web 0" "open self 1" "url alangwake://self/#me"
            if [ -f "$W" ] && ! awk '/^url alangwake:\/\/test-open$/ { s = 1; next }
                    s && /^event background 0$/ { b = 1 } END { exit !b }' "$W"; then
                pass "ios_open_app that gave f(0) left the app in front (no Safari)"
            else
                fail "ios_open_app took the app away from the front (Safari opened?)"
            fi
            # an address that starts the app: main first, then the event
            xcrun simctl terminate "$DEVICE" $B > /dev/null 2>&1
            sleep 1
            rm -f "$W"
            run_limited 20 "$TMPDIR/open.out" xcrun simctl launch --console-pty \
                --terminate-running-process "$DEVICE" org.alang.opentest "alangwake://y/?q=1#cold"
            wake_wait "$W" "url alangwake://y/?q=1#cold" 15
            wake_has "$W" "an address of the app's scheme starts it, with its #" \
                "main end" "url alangwake://y/?q=1#cold"
            main_at="$(grep -nxF "main end" "$W" 2> /dev/null | head -1 | cut -d: -f1)"
            url_at="$(grep -nxF "url alangwake://y/?q=1#cold" "$W" 2> /dev/null | head -1 | cut -d: -f1)"
            if [ -n "$main_at" ] && [ -n "$url_at" ] && [ "$main_at" -lt "$url_at" ]; then
                pass "the address that started the app comes after main"
            else
                fail "the address that started the app does not come after main"
            fi
            # long addresses, whole: 88,000 characters behind the # (a
            # request of a wallet) and 1 MiB, the app running and not
            for n in 88000 1048576; do
                want="$(python3 -c '
import hashlib, sys
d = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
n = int(sys.argv[1])
a = b"alangwake://long/#" + bytes(d[(i * 7 + i // 64) & 63] for i in range(n))
print(len(a), hashlib.sha256(a).hexdigest())' $n)"
                for mode in running starting; do
                    if [ $mode = starting ]; then
                        xcrun simctl terminate "$DEVICE" $B > /dev/null 2>&1
                        sleep 1
                    else
                        xcrun simctl launch "$DEVICE" $B > /dev/null 2>&1
                        sleep 2
                    fi
                    rm -f "$W"
                    run_limited 30 "$TMPDIR/open.out" xcrun simctl launch --console-pty \
                        --terminate-running-process "$DEVICE" org.alang.opentest --long $n
                    for _ in $(seq 1 50); do
                        grep -q "^url long" "$W" 2> /dev/null && break
                        sleep 0.2
                    done
                    got="$(sed -n 's/^url long //p' "$W" 2> /dev/null | head -1)"
                    if [ "$got" = "$want" ]; then
                        pass "an address of $n characters behind its # comes whole ($mode)"
                    else
                        fail "an address of $n characters behind its # comes whole ($mode): [$got]"
                    fi
                done
            done
            xcrun simctl uninstall "$DEVICE" org.alang.opentest > /dev/null 2>&1
        else
            fail "the app of lib/tests/ios_open.al does not install"
            cat "$TMPDIR/open.log"
        fi
        # a push to an app that does not run: iOS starts it in the
        # background, main runs, and xcrun simctl push of content-available
        # asks it to fetch
        xcrun simctl terminate "$DEVICE" $B > /dev/null 2>&1
        sleep 1
        rm -f "$W"
        printf '{"aps":{"alert":{"title":"Wake","body":"test"},"content-available":1},"port":%s}' "$port" \
            > "$TMPDIR/push.json"
        if xcrun simctl push "$DEVICE" $B "$TMPDIR/push.json" > "$TMPDIR/wake.log" 2>&1; then
            wake_wait "$W" "work done again 0" 15
            wake_has "$W" "a push starts the app in the background: main, the network on a thread, the end of the work" \
                "main app" "main end" "fetch" "work answer pong wake" "work done 1" "work done again 0"
            if grep -qx "event active 0" "$W"; then
                fail "the app started for a push came to the front"
            else
                pass "the app started for a push stays in the background"
            fi
        else
            fail "xcrun simctl push"
            cat "$TMPDIR/wake.log"
        fi
        xcrun simctl terminate "$DEVICE" $B > /dev/null 2>&1
        xcrun simctl uninstall "$DEVICE" $B > /dev/null 2>&1
    else
        fail "the app of lib/tests/ios_wake.al does not install"
        cat "$TMPDIR/wake.log"
    fi
    # the extension: xcrun simctl push does not start a notification
    # service extension, so a host of it (ios_service_host.swift) calls it
    # as iOS does, linked as the extension is
    if [ -n "$port" ] && "$ROOT/ios/alang-object.sh" --target=ios-simulator \
            "$ROOT/lib/tests/ios_wake_service.al" "$TMPDIR/service.o" > "$TMPDIR/wake.log" 2>&1 \
        && xcrun -sdk iphonesimulator swiftc -target arm64-apple-ios18.0-simulator -sdk "$SIM_SDK" \
            -swift-version 5 -parse-as-library -O -module-name ServiceHost -package-name AlangKit \
            -import-objc-header "$ROOT/ios/AlangKit/Sources/CAlang/include/alang.h" \
            "$ROOT"/ios/AlangKit/Sources/AlangCore/*.swift "$ROOT/ios/app/NotificationService.swift" \
            "$ROOT/lib/tests/ios_service_host.swift" "$TMPDIR/service.o" -o "$TMPDIR/service_host" \
            >> "$TMPDIR/wake.log" 2>&1; then
        run_limited 20 "$TMPDIR/service.out" xcrun simctl spawn "$DEVICE" "$TMPDIR/service_host" "$port"
        wake_has "$TMPDIR/service.out" "the extension's program without a screen: the network and X25519 on a thread, its answer shown" \
            "service main app" "service push 1" "service answer pong service" "service keys 1" \
            "service reply 1" "shown title: Wake" "shown body: from the extension: pong service"
        echo "  memory of the extension's process: $(sed -n 's/^memory at the end: //p' "$TMPDIR/service.out") bytes (phys_footprint, in the simulator)"
    else
        fail "the host of the extension does not build"
        cat "$TMPDIR/wake.log"
    fi
    kill "$pong_pid" 2> /dev/null
    wait "$pong_pid" 2> /dev/null
fi

if [ -n "$DEVICE" ]; then
    echo ""
    echo "============================================"
    echo "  iOS: datagrams, QUIC and waits for a time"
    echo "============================================"
    # lib/udp.al and lib/quic.al through the C library, in the simulator,
    # against the checks of lib/tests (Python's sockets, the QUIC of deno
    # and OpenSSL on this machine; the simulator shares its network); and
    # the waits of a coroutine that end at a time.  A program of the
    # simulator runs through a script that xcrun simctl spawn's it.
    for t in udp quic timeouts; do
        if compile_asm "$ROOT/lib/tests/${t}_test.al" "$TMPDIR/$t.dfasm" "$TMPDIR/$t.log" \
            && "$DFVM_AS" "$TMPDIR/$t.dfasm" "$TMPDIR/$t.o" --object --target=ios-simulator \
                > "$TMPDIR/$t.log" 2>&1 \
            && link_sim "$TMPDIR/${t}_test.sim" "$TMPDIR/$t.o" >> "$TMPDIR/$t.log" 2>&1; then
            printf '#!/bin/sh\nexec xcrun simctl spawn "%s" "%s" "$@"\n' "$DEVICE" "$TMPDIR/${t}_test.sim" \
                > "$TMPDIR/${t}_test"
            chmod +x "$TMPDIR/${t}_test"
        else
            fail "lib/tests/${t}_test.al does not build for the simulator"
            cat "$TMPDIR/$t.log"
        fi
    done
    port=$((20000 + RANDOM % 20000))
    if [ -x "$TMPDIR/udp_test" ]; then
        if out="$(python3 "$ROOT/lib/tests/udp_check.py" "$TMPDIR/udp_test" "$port" 2>&1)"; then
            pass "lib/udp.al in the simulator: $(echo "$out" | tail -1)"
        else
            fail "lib/udp.al in the simulator"
            echo "$out" | tail -20
        fi
    fi
    if [ -x "$TMPDIR/quic_test" ]; then
        if out="$(python3 "$ROOT/lib/tests/quic_check.py" "$TMPDIR/quic_test" "$((port + 2))" 2>&1)"; then
            pass "lib/quic.al in the simulator: $(echo "$out" | tail -1)"
        else
            fail "lib/quic.al in the simulator"
            echo "$out" | grep -v "^quic: " | tail -20
        fi
    fi
    # 100 coroutines at once: a process of iOS may have 256 descriptors
    if [ -x "$TMPDIR/timeouts_test" ]; then
        run_limited 60 "$TMPDIR/timeouts.out" "$TMPDIR/timeouts_test" 100
        if [ "$(tail -1 "$TMPDIR/timeouts.out")" = 0 ] && ! grep -q "^FAIL" "$TMPDIR/timeouts.out"; then
            pass "waits for a descriptor or a time in the simulator: $(grep -c "^ok" "$TMPDIR/timeouts.out") checks"
        else
            fail "waits for a descriptor or a time in the simulator"
            cat "$TMPDIR/timeouts.out"
        fi
    fi
fi

if [ -n "$DEVICE" ]; then
    echo ""
    echo "============================================"
    echo "  iOS: the examples, macOS and the simulator"
    echo "============================================"
    for al_file in $(example_programs); do
        al_file="$ROOT/$al_file"
        # the name of its files: its path under examples/, _ for /
        name=$(example_name "$al_file" | tr / _)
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
