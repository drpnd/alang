#!/bin/bash
# Build an iOS app for the simulator from a program of alang, without
# Xcode's project files.
#
#   ios/alang-app.sh [--name NAME] [--id BUNDLE_ID] [--root DIR] [--local]
#                    [--plist FILE] [--entitlements FILE] [--assets DIR]
#                    [--strings DIR] SOURCE.al OUT [SWIFT...]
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
# --plist adds the keys of FILE to the app's Info.plist (UIBackgroundModes,
# BGTaskSchedulerPermittedIdentifiers, ...).  --entitlements gives the
# app the entitlements of FILE as the simulator reads them, from the
# sections __entitlements and __ents_der of its program, as Xcode does
# for the simulator: app groups, keychain access groups, aps-environment.
# The simulator checks no profile, so any team's entitlements work there.
#
# --strings gives the app its languages: DIR has a folder for each
# (en.lproj, ja.lproj, ...) with InfoPlist.strings, the texts of its
# Info.plist in that language (what iOS asks the person for the app,
# NSCameraUsageDescription, and the name below the icon,
# CFBundleDisplayName), and other .strings files.  They go into the app,
# checked and written as Xcode writes them, and CFBundleLocalizations
# names the languages, which iOS offers for the app in Settings.
#
# --assets gives the app an asset catalog of its own (DIR.xcassets, with
# the icon AppIcon) in place of ios/app/Assets.xcassets, the icon of
# alang; actool compiles it into the app, as Xcode does.
#
# The program is compiled in the current directory, or in DIR, where its
# imports are found (ios/alang-object.sh).  For an iPhone or iPad build
# with Xcode, which signs the app: ios/alang-xcode.py writes a project.
set -uo pipefail

KIT="$(cd "$(dirname "$0")" && pwd)"
NAME=""
ID=""
LOCAL=0
PLIST=""
ENTS=""
ASSETS="$KIT/app/Assets.xcassets"
STRINGS=""
ROOT_ARGS=()
ARGS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --name) NAME="$2"; shift ;;
        --id) ID="$2"; shift ;;
        --root) ROOT_ARGS=(--root "$2"); shift ;;
        --local) LOCAL=1 ;;
        --plist) PLIST="$2"; shift ;;
        --entitlements) ENTS="$2"; shift ;;
        --assets) ASSETS="$2"; shift ;;
        --strings) STRINGS="$2"; shift ;;
        -*) echo "alang-app.sh: unknown option $1" >&2; exit 2 ;;
        *) ARGS+=("$1") ;;
    esac
    shift
done
if [ ${#ARGS[@]} -lt 2 ]; then
    echo "usage: alang-app.sh [--name NAME] [--id BUNDLE_ID] [--root DIR] [--local] [--plist FILE] [--entitlements FILE] [--assets DIR] [--strings DIR] SOURCE.al OUT [SWIFT...]" >&2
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
for f in "$PLIST" "$ENTS"; do
    [ -z "$f" ] || plutil -lint -s "$f" || fail "$f is no property list"
done
# the languages: the names of the folders NAME.lproj of --strings
LANGS=()
if [ -n "$STRINGS" ]; then
    [ -d "$STRINGS" ] || fail "$STRINGS is no folder"
    for d in "$STRINGS"/*.lproj; do
        [ -d "$d" ] || continue
        for f in "$d"/*.strings; do
            [ -f "$f" ] || continue
            plutil -lint -s "$f" || fail "$f is no strings file"
        done
        LANGS+=("$(basename "$d" .lproj)")
    done
    [ ${#LANGS[@]} -gt 0 ] || fail "$STRINGS has no folder NAME.lproj"
fi
[ -f "$ASSETS/AppIcon.appiconset/Contents.json" ] \
    || fail "$ASSETS is no asset catalog with an icon AppIcon (AppIcon.appiconset)"
SDK="$(xcrun --sdk iphonesimulator --show-sdk-path 2> /dev/null)"
[ -n "$SDK" ] || fail "no iOS simulator SDK: install Xcode and its iOS platform"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
"$KIT/alang-object.sh" --target=ios-simulator ${ROOT_ARGS[@]+"${ROOT_ARGS[@]}"} \
    "$SOURCE" "$WORK/program.o" || exit 1

APP="$OUT/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP" || exit 1
# the entitlements, as the simulator reads them: XML and DER in the program
SECTIONS=()
if [ -n "$ENTS" ]; then
    plutil -convert xml1 -o "$WORK/app.xcent" "$ENTS" || exit 1
    derq query -f xml -i "$WORK/app.xcent" -o "$WORK/app.xcent.der" --raw \
        || fail "derq could not write the entitlements as DER"
    SECTIONS=(-Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker "$WORK/app.xcent"
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __ents_der -Xlinker "$WORK/app.xcent.der")
fi
# AlangKit's sources (AlangCore's with them) go into the app's own module
# here: alang.h, given as the bridging header, stands for the module CAlang
# of the package
xcrun -sdk iphonesimulator swiftc -target arm64-apple-ios18.0-simulator -sdk "$SDK" \
    -swift-version 5 -parse-as-library -O -module-name "$NAME" -package-name AlangKit \
    -import-objc-header "$KIT/AlangKit/Sources/CAlang/include/alang.h" \
    "$KIT"/AlangKit/Sources/AlangCore/*.swift "$KIT"/AlangKit/Sources/AlangKit/*.swift "${SWIFT[@]}" \
    "$WORK/program.o" ${SECTIONS[@]+"${SECTIONS[@]}"} -o "$APP/$NAME" \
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
# the keys of the property list $1 over those of the Info.plist
add_keys() {
    python3 - "$APP/Info.plist" "$1" << 'EOF' || fail "the keys of $1 did not go in"
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    info = plistlib.load(f)
with open(sys.argv[2], "rb") as f:
    info.update(plistlib.load(f))
with open(sys.argv[1], "wb") as f:
    plistlib.dump(info, f)
EOF
}
# the icon: the asset catalog compiled into the app (Assets.car and the
# pictures of the icon), with the keys that name them
xcrun actool "$ASSETS" --compile "$APP" --platform iphonesimulator \
    --minimum-deployment-target 18.0 --app-icon AppIcon \
    --target-device iphone --target-device ipad \
    --output-partial-info-plist "$WORK/assets.plist" > "$WORK/actool.txt" 2>&1
[ -f "$APP/Assets.car" ] && [ -f "$WORK/assets.plist" ] \
    || { cat "$WORK/actool.txt" >&2; fail "actool could not compile $ASSETS"; }
add_keys "$WORK/assets.plist"
# the texts of each language, as binary property lists (as Xcode writes
# them), and the list of the languages
if [ ${#LANGS[@]} -gt 0 ]; then
    for lang in "${LANGS[@]}"; do
        mkdir -p "$APP/$lang.lproj" || exit 1
        for f in "$STRINGS/$lang.lproj"/*.strings; do
            [ -f "$f" ] || continue
            plutil -convert binary1 -o "$APP/$lang.lproj/$(basename "$f")" "$f" \
                || fail "$f could not be written into the app"
        done
    done
    set_key CFBundleLocalizations -json "$(printf '%s\n' "${LANGS[@]}" | python3 -c 'import json, sys; print(json.dumps(sys.stdin.read().split()))')"
fi
[ -z "$PLIST" ] || add_keys "$PLIST"

codesign --force --sign - "$APP" 2> /dev/null || fail "codesign failed"
echo "$APP ($ID)"
