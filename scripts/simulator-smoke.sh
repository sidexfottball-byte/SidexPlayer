#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/build/Simulator"; mkdir -p "$dest"
udid="$(xcrun simctl list devices available --json | python3 -c 'import json,sys; j=json.load(sys.stdin)["devices"]; print(next(d["udid"] for r in sorted(j,reverse=True) if ".iOS-" in r for d in j[r] if d["name"].startswith("iPhone") and d.get("isAvailable",True)))')"
xcrun simctl boot "$udid" || xcrun simctl bootstatus "$udid" -b
xcrun simctl bootstatus "$udid" -b
xcodebuild -project SidexPlayer.xcodeproj -scheme SidexPlayer -configuration Debug -destination "id=$udid" -derivedDataPath "$dest/Derived" build
xcrun simctl install "$udid" "$dest/Derived/Build/Products/Debug-iphonesimulator/SidexPlayer.app"
SIMCTL_CHILD_SIDEX_TEST_FEED=offline xcrun simctl launch "$udid" studio.sidex.player
sleep 5
xcrun simctl io "$udid" screenshot "$dest/catalog.png"
test -s "$dest/catalog.png"
xcrun simctl terminate "$udid" studio.sidex.player

# Supply the external catalog only to the simulator, after the clean launch.
data="$(xcrun simctl get_app_container "$udid" studio.sidex.player data)"
result="$data/Documents/playback.txt"
check_playback() {
local fixture="$1"
rm -f "$result"
local input=cinema
if [[ "$fixture" != cinema ]]; then input="$(cat "Tests/$fixture.json")"; fi
SIMCTL_CHILD_SIDEX_TEST_FEED="$input" xcrun simctl launch "$udid" studio.sidex.player
for attempt in {1..250}; do
    if test -s "$result"; then
        cat "$result"
        xcrun simctl io "$udid" screenshot "$dest/$fixture.png"
        xcrun simctl terminate "$udid" studio.sidex.player
        grep -q '^PASS ' "$result"
        return 0
    fi
    sleep 1
done
echo "No playback report within 250 seconds" >&2
exit 1
}

check_playback cinema
check_playback detour
check_playback robin
