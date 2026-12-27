#!/bin/bash
# Build an example iOS app (life.al, gallery.al or notes.al) and start it,
# in the simulator or on an iPhone or iPad.
#
#   bash examples/ios/build.sh [--app life|gallery|notes] [OPTIONS] [OUT]
#
# OUT (default /tmp/alang_ios) gets the app.  Without options the app is
# built without Xcode's project (ios/alang-app.sh) for the simulator,
# installed in the booted one (or in IOS_DEVICE, a name or UDID that
# xcrun simctl knows) and started.
#
# Options:
#   --app NAME  life (Conway's Game of Life, the default), gallery (the
#               controls of lib/ios.al, a to-do list and drawing) or notes
#               (the notes of the server examples/net/notes_server.al,
#               which must run: notes_server 8080, or for a phone
#               notes_server 8080 0.0.0.0)
#   --no-run    build the app only
#   --xcode     build with the Xcode project Examples.xcodeproj instead,
#               for the simulator
#   --device    build with Examples.xcodeproj for an iPhone or iPad, signed
#               by Xcode (automatic signing, which may register the app's
#               bundle ID and the device with the team), and install and
#               start it on the device that is connected (by USB, or on
#               the same network once it was paired).  IOS_TEAM names the
#               team (default: the first one that Xcode knows, a paid one
#               before a Personal Team); IOS_BUNDLE_ID the bundle ID
#               (default org.alang.life, org.alang.gallery: a bundle ID is
#               taken by the first team that registers it, so give your
#               own, like com.example.life, when that one is taken);
#               IOS_PHONE the device (a name or UDID of xcrun devicectl
#               list devices; default: the first one connected)
#   --archive   build with Examples.xcodeproj for the App Store (Release),
#               signed for distribution by Xcode (automatic signing, which
#               makes the team's distribution certificate the first time),
#               into OUT/NAME.xcarchive, and export it as OUT/export/NAME.ipa.
#               IOS_TEAM and IOS_BUNDLE_ID as for --device; IOS_BUILD the
#               build number (default: the date and the time, YYYYMMDD.HMM,
#               which grows with each build, as App Store Connect wants)
#   --upload    as --archive, but send the app to App Store Connect, where
#               it becomes a build of TestFlight.  Its app record must be
#               there first, with the same bundle ID; Xcode sends it with
#               the Apple ID of its accounts (docs/guide/hosts.md,
#               "TestFlight")
#   --project   write Examples.xcodeproj again (ios/alang-xcode.py)
#
# ALANG_COMPILER and DFVM_AS name the tools of alang; without them
# ios/alang-object.sh finds them (see there).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HERE="$ROOT/examples/ios"
APP=life
RUN=1
MODE=sim
OUT=/tmp/alang_ios
while [ $# -gt 0 ]; do
    case "$1" in
        --app) APP="${2:-}"; shift ;;
        --no-run) RUN=0 ;;
        --xcode) MODE=xcode ;;
        --device) MODE=device ;;
        --archive) MODE=archive ;;
        --upload) MODE=upload ;;
        --project)
            exec python3 "$ROOT/ios/alang-xcode.py" --project Examples --root "$ROOT" "$HERE" \
                "$HERE/life.al" "$HERE/gallery.al" --plist "$HERE/gallery.plist" "$HERE/notes.al:::local" ;;
        -*) echo "build.sh: unknown option $1" >&2; exit 2 ;;
        *) OUT="$1" ;;
    esac
    shift
done

fail() {
    echo "build.sh: $*" >&2
    exit 1
}

# notes talks to a server of the local network without TLS
LOCAL=()
case "$APP" in
    life) NAME=Life ;;
    gallery) NAME=Gallery ;;
    notes) NAME=Notes; LOCAL=(--local) ;;
    *) fail "--app is life, gallery or notes" ;;
esac
mkdir -p "$OUT" || exit 1
OUT="$(cd "$OUT" && pwd)"

# the tools for Xcode's Run Script phase, when they are given here
TOOLS=()
[ -n "${ALANG_COMPILER:-}" ] && TOOLS+=("ALANG_COMPILER=$ALANG_COMPILER")
[ -n "${DFVM_AS:-}" ] && TOOLS+=("DFVM_AS=$DFVM_AS")

# The first team of Xcode's accounts, a paid one before a Personal Team.
xcode_team() {
    defaults export com.apple.dt.Xcode - 2> /dev/null | python3 -c '
import plistlib, sys
try:
    d = plistlib.loads(sys.stdin.buffer.read()).get("IDEProvisioningTeamByIdentifier", {})
except Exception:
    d = {}
teams = sorted((t.get("isFreeProvisioningTeam", False), t["teamID"]) for ts in d.values() for t in ts)
print(teams[0][1] if teams else "")'
}

# The device to install on: IOS_PHONE, or the first one connected.
phone() {
    local json
    json="$(mktemp)"
    xcrun devicectl list devices --json-output "$json" > /dev/null 2>&1
    python3 - "$json" "${IOS_PHONE:-}" << 'EOF'
import json, sys
want = sys.argv[2]
try:
    devices = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception:
    devices = []
for d in devices:
    hw = d.get("hardwareProperties", {})
    name = d.get("deviceProperties", {}).get("name", "")
    if hw.get("reality") != "physical":
        continue
    if want:
        if want in (name, hw.get("udid"), d.get("identifier")):
            print(d["identifier"], hw.get("udid"))
            break
    elif d.get("connectionProperties", {}).get("tunnelState") == "connected":
        print(d["identifier"], hw.get("udid"))
        break
EOF
    rm -f "$json"
}

case "$MODE" in
    sim)
        "$ROOT/ios/alang-app.sh" --name "$NAME" --root "$ROOT" ${LOCAL[@]+"${LOCAL[@]}"} "$HERE/$APP.al" "$OUT" > /dev/null \
            || exit 1
        BUNDLE="$OUT/$NAME.app"
        ID="org.alang.$APP"
        ;;
    xcode)
        xcodebuild -project "$HERE/Examples.xcodeproj" -scheme "$NAME" \
            -destination "generic/platform=iOS Simulator" -derivedDataPath "$OUT/xcode" \
            -quiet build ${TOOLS[@]+"${TOOLS[@]}"} || fail "xcodebuild failed"
        BUNDLE="$OUT/xcode/Build/Products/Debug-iphonesimulator/$NAME.app"
        ID="org.alang.$APP"
        ;;
    device)
        TEAM="${IOS_TEAM:-$(xcode_team)}"
        [ -n "$TEAM" ] || fail "no team: add your Apple ID in Xcode (Settings, Accounts) or set IOS_TEAM"
        ID="${IOS_BUNDLE_ID:-org.alang.$APP}"
        # with the device connected, Xcode adds it to the team's devices
        DEST="generic/platform=iOS"
        DEV=""
        if [ $RUN -eq 1 ]; then
            read -r DEV UDID <<< "$(phone)"
            [ -n "$DEV" ] || fail "no iPhone or iPad is connected: connect one, unlock it and run this again (or build only, with --no-run)"
            DEST="platform=iOS,id=$UDID"
        fi
        echo "Signing with team $TEAM, bundle ID $ID"
        xcodebuild -project "$HERE/Examples.xcodeproj" -scheme "$NAME" \
            -destination "$DEST" -derivedDataPath "$OUT/xcode" \
            -allowProvisioningUpdates -allowProvisioningDeviceRegistration -quiet build \
            DEVELOPMENT_TEAM="$TEAM" PRODUCT_BUNDLE_IDENTIFIER="$ID" ${TOOLS[@]+"${TOOLS[@]}"} \
            || fail "xcodebuild failed"
        BUNDLE="$OUT/xcode/Build/Products/Debug-iphoneos/$NAME.app"
        ;;
    archive|upload)
        TEAM="${IOS_TEAM:-$(xcode_team)}"
        [ -n "$TEAM" ] || fail "no team: add your Apple ID in Xcode (Settings, Accounts) or set IOS_TEAM"
        ID="${IOS_BUNDLE_ID:-org.alang.$APP}"
        NOW="$(date +%Y%m%d%H%M)"
        BUILD="${IOS_BUILD:-${NOW:0:8}.$((10#${NOW:8}))}"
        ARCHIVE="$OUT/$NAME.xcarchive"
        echo "Archiving $NAME $BUILD with team $TEAM, bundle ID $ID"
        rm -rf "$ARCHIVE"
        xcodebuild -project "$HERE/Examples.xcodeproj" -scheme "$NAME" -configuration Release \
            -destination "generic/platform=iOS" -archivePath "$ARCHIVE" -derivedDataPath "$OUT/xcode" \
            -allowProvisioningUpdates -quiet archive \
            DEVELOPMENT_TEAM="$TEAM" PRODUCT_BUNDLE_IDENTIFIER="$ID" CURRENT_PROJECT_VERSION="$BUILD" \
            ${TOOLS[@]+"${TOOLS[@]}"} || fail "xcodebuild archive failed"
        DEST=export
        [ "$MODE" = upload ] && DEST=upload
        # the build number stays the one given here
        cat > "$OUT/ExportOptions.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>destination</key><string>$DEST</string>
    <key>teamID</key><string>$TEAM</string>
    <key>signingStyle</key><string>automatic</string>
    <key>uploadSymbols</key><true/>
    <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
EOF
        rm -rf "$OUT/export"
        xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/export" \
            -exportOptionsPlist "$OUT/ExportOptions.plist" -allowProvisioningUpdates \
            || fail "xcodebuild -exportArchive failed"
        if [ "$MODE" = upload ]; then
            echo "$NAME $BUILD ($ID) went to App Store Connect: TestFlight shows it once Apple has processed it"
        else
            echo "$OUT/export/$NAME.ipa ($ID, build $BUILD)"
        fi
        exit 0
        ;;
esac
echo "$BUNDLE ($ID)"
[ $RUN -eq 1 ] || exit 0

if [ "$MODE" = device ]; then
    xcrun devicectl device install app --device "$DEV" "$BUNDLE" || exit 1
    # A Personal Team's app starts only once the device trusts the
    # developer: Settings, General, VPN & Device Management.
    xcrun devicectl device process launch --device "$DEV" "$ID" \
        || fail "installed, but it did not start: on the device, trust the developer in Settings, General, VPN & Device Management, then start $NAME"
else
    SIM="${IOS_DEVICE:-booted}"
    xcrun simctl install "$SIM" "$BUNDLE" || fail "no simulator is booted (xcrun simctl boot 'iPhone 18 Pro', or open Simulator.app)"
    xcrun simctl launch --terminate-running-process "$SIM" "$ID"
fi
