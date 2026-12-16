#!/bin/bash
# Build the example iOS app Life (life.al) and start it in the simulator.
#
#   bash examples/ios/build.sh [OPTIONS] [OUT]     (OUT: /tmp/alang_life_ios)
#
# OUT gets Life.app.  The program life.al becomes an object file
# (dfvm-as --object --target=ios-simulator), and swiftc links it with
# LifeApp.swift and the Swift sources of ios/AlangKit into the app.
# Without --no-run the app is installed in the booted simulator (or in
# IOS_DEVICE, a name or UDID that xcrun simctl knows) and started.
#
# Options:
#   --no-run    build the app only
#   --device    build for an iPhone or iPad (--target=ios and the iphoneos
#               SDK) instead of the simulator.  An app for a device must be
#               signed: IOS_SIGN_IDENTITY names the certificate
#               ("Apple Development: ..."), IOS_PROFILE the provisioning
#               profile (a .mobileprovision file) and IOS_BUNDLE_ID the
#               bundle identifier that the profile is for.  Install it with
#               xcrun devicectl device install app --device DEVICE OUT/Life.app
#
# ALANG_COMPILER and DFVM_AS name the self-hosting tools; without them the
# script builds them with the C bootstrap (selfhost/tests/common.sh).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RUN=1
DEVICE_BUILD=0
OUT=/tmp/alang_life_ios
for arg in "$@"; do
    case "$arg" in
        --no-run) RUN=0 ;;
        --device) DEVICE_BUILD=1; RUN=0 ;;
        -*) echo "build.sh: unknown option $arg" >&2; exit 2 ;;
        *) OUT="$arg" ;;
    esac
done
mkdir -p "$OUT" || exit 1
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

. "$ROOT/selfhost/tests/common.sh"

fail() {
    echo "build.sh: $*" >&2
    exit 1
}

if [ $DEVICE_BUILD -eq 1 ]; then
    TARGET=ios
    SDK_NAME=iphoneos
    SWIFT_TARGET=arm64-apple-ios18.0
    [ -n "${IOS_SIGN_IDENTITY:-}" ] && [ -n "${IOS_PROFILE:-}" ] && [ -n "${IOS_BUNDLE_ID:-}" ] \
        || fail "--device needs IOS_SIGN_IDENTITY, IOS_PROFILE and IOS_BUNDLE_ID"
else
    TARGET=ios-simulator
    SDK_NAME=iphonesimulator
    SWIFT_TARGET=arm64-apple-ios18.0-simulator
fi
SDK="$(xcrun --sdk $SDK_NAME --show-sdk-path 2> /dev/null)"
[ -n "$SDK" ] || fail "no $SDK_NAME SDK: install Xcode and its iOS platform"

use_compiler || fail "could not build the compiler with the C bootstrap"
# the program's imports are named from the top of the repository
cd "$ROOT" || exit 1
use_dfvm_as "$WORK" || fail "could not build the DFVM assembler"

compile_asm examples/ios/life.al "$WORK/life.dfasm" "$WORK/life.log" \
    || { cat "$WORK/life.log" >&2; fail "life.al did not compile"; }
"$DFVM_AS" "$WORK/life.dfasm" "$WORK/life.o" --object --target=$TARGET \
    || fail "the assembler failed"

APP="$OUT/Life.app"
rm -rf "$APP"
mkdir -p "$APP" || exit 1
# AlangKit's sources go into the app's own module here: alang.h, given as
# the bridging header, stands for the module CAlang of the package
xcrun -sdk $SDK_NAME swiftc -target $SWIFT_TARGET -sdk "$SDK" -swift-version 5 \
    -parse-as-library -O -module-name Life \
    -import-objc-header ios/AlangKit/Sources/CAlang/include/alang.h \
    ios/AlangKit/Sources/AlangKit/*.swift examples/ios/LifeApp.swift \
    "$WORK/life.o" -o "$APP/Life" \
    || fail "swiftc failed"
cp examples/ios/Info.plist "$APP/" || exit 1

if [ $DEVICE_BUILD -eq 1 ]; then
    plutil -replace CFBundleIdentifier -string "$IOS_BUNDLE_ID" "$APP/Info.plist" || exit 1
    cp "$IOS_PROFILE" "$APP/embedded.mobileprovision" || exit 1
    # the entitlements of the profile, which the signature must carry
    security cms -D -i "$IOS_PROFILE" > "$WORK/profile.plist" || fail "could not read $IOS_PROFILE"
    plutil -extract Entitlements xml1 -o "$WORK/entitlements.plist" "$WORK/profile.plist" || exit 1
    codesign --force --sign "$IOS_SIGN_IDENTITY" --entitlements "$WORK/entitlements.plist" \
        "$APP" || fail "codesign failed"
    echo "$APP: for a device; install it with"
    echo "  xcrun devicectl device install app --device DEVICE $APP"
    exit 0
fi

codesign --force --sign - "$APP" || fail "codesign failed"
echo "$APP"
[ $RUN -eq 1 ] || exit 0

DEVICE="${IOS_DEVICE:-booted}"
if [ "$DEVICE" = booted ] && ! xcrun simctl list devices booted | grep -q Booted; then
    fail "no simulator is booted: boot one (xcrun simctl boot 'iPhone 18 Pro') or set IOS_DEVICE"
fi
xcrun simctl install "$DEVICE" "$APP" || fail "could not install the app"
xcrun simctl launch "$DEVICE" org.alang.life || fail "could not start the app"
