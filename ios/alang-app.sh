#!/bin/bash
# Build an iOS app for the simulator from a program of alang, without
# Xcode's project files.
#
#   ios/alang-app.sh [--name NAME] [--id BUNDLE_ID] [--root DIR] [--local] SOURCE.al OUT [SWIFT...]
#
# OUT gets NAME.app (NAME: the name of SOURCE with a capital letter,
# life.al -> Life; BUNDLE_ID: org.alang.NAME in small letters, with "-"
# for what a bundle ID cannot have).  The program becomes an object file
# (ios/alang-object.sh, which also says where the tools and the imports
# come from), and swiftc links it with the Swift sources of ios/AlangKit
# and the app's own Swift files, or ios/app/AlangApp.swift when there are
# none.  The app is signed for the simulator only; install and start it
# with
#
#   xcrun simctl install booted OUT/NAME.app
#   xcrun simctl launch booted BUNDLE_ID
#
# --local lets the app talk to servers of the local network without TLS
# (http://192.168.1.5:8080, ws://name.local/...; NSAllowsLocalNetworking
# in its Info.plist), as an app does whose server is on the developer's
# machine.  Without it iOS allows https:// and wss:// only.
#
# The program is compiled in the current directory, or in DIR, where its
# imports are found (ios/alang-object.sh).  For an iPhone or iPad build
# with Xcode, which signs the app: ios/alang-xcode.py writes a project.
set -uo pipefail

KIT="$(cd "$(dirname "$0")" && pwd)"
NAME=""
ID=""
LOCAL=0
ROOT_ARGS=()
ARGS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --name) NAME="$2"; shift ;;
        --id) ID="$2"; shift ;;
        --root) ROOT_ARGS=(--root "$2"); shift ;;
        --local) LOCAL=1 ;;
        -*) echo "alang-app.sh: unknown option $1" >&2; exit 2 ;;
        *) ARGS+=("$1") ;;
    esac
    shift
done
if [ ${#ARGS[@]} -lt 2 ]; then
    echo "usage: alang-app.sh [--name NAME] [--id BUNDLE_ID] [--root DIR] [--local] SOURCE.al OUT [SWIFT...]" >&2
    exit 2
fi
fail() {
    echo "alang-app.sh: $*" >&2
    exit 1
}
SOURCE="${ARGS[0]}"
mkdir -p "${ARGS[1]}" || exit 1
OUT="$(cd "${ARGS[1]}" && pwd)"
SWIFT=("${ARGS[@]:2}")
[ ${#SWIFT[@]} -gt 0 ] || SWIFT=("$KIT/app/AlangApp.swift")
if [ -z "$NAME" ]; then
    base="$(basename "$SOURCE" .al)"
    NAME="$(echo "${base:0:1}" | tr '[:lower:]' '[:upper:]')${base:1}"
fi
[ -n "$ID" ] || ID="org.alang.$(echo "$NAME" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9.\n-' '-')"
SDK="$(xcrun --sdk iphonesimulator --show-sdk-path 2> /dev/null)"
[ -n "$SDK" ] || fail "no iOS simulator SDK: install Xcode and its iOS platform"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
"$KIT/alang-object.sh" --target=ios-simulator ${ROOT_ARGS[@]+"${ROOT_ARGS[@]}"} \
    "$SOURCE" "$WORK/program.o" || exit 1

APP="$OUT/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP" || exit 1
# AlangKit's sources go into the app's own module here: alang.h, given as
# the bridging header, stands for the module CAlang of the package
xcrun -sdk iphonesimulator swiftc -target arm64-apple-ios18.0-simulator -sdk "$SDK" \
    -swift-version 5 -parse-as-library -O -module-name "$NAME" \
    -import-objc-header "$KIT/AlangKit/Sources/CAlang/include/alang.h" \
    "$KIT"/AlangKit/Sources/AlangKit/*.swift "${SWIFT[@]}" \
    "$WORK/program.o" -o "$APP/$NAME" \
    || fail "swiftc failed"

plutil -create xml1 "$APP/Info.plist" || exit 1
set_key() {
    plutil -insert "$1" "$2" "$3" "$APP/Info.plist" || exit 1
}
set_key CFBundleDevelopmentRegion -string en
set_key CFBundleDisplayName -string "$NAME"
set_key CFBundleExecutable -string "$NAME"
set_key CFBundleIdentifier -string "$ID"
set_key CFBundleInfoDictionaryVersion -string 6.0
set_key CFBundleName -string "$NAME"
set_key CFBundlePackageType -string APPL
set_key CFBundleShortVersionString -string 1.0
set_key CFBundleVersion -string 1
set_key LSRequiresIPhoneOS -bool true
set_key MinimumOSVersion -string 18.0
set_key UIDeviceFamily -json '[1, 2]'
set_key UILaunchScreen -json '{}'
set_key UISupportedInterfaceOrientations -json '["UIInterfaceOrientationPortrait"]'
if [ $LOCAL = 1 ]; then
    set_key NSAppTransportSecurity -json '{"NSAllowsLocalNetworking": true}'
    set_key NSLocalNetworkUsageDescription -string "$NAME talks to a server on your network."
fi

codesign --force --sign - "$APP" 2> /dev/null || fail "codesign failed"
echo "$APP ($ID)"
