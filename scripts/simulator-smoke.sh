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
local input="$fixture"
if [[ "$fixture" != online && "$fixture" != spider && "$fixture" != cinema && "$fixture" != fullhd && "$fixture" != anime && "$fixture" != postal ]]; then input="$(cat "Tests/$fixture.json")"; fi
SIMCTL_CHILD_SIDEX_TEST_FEED="$input" xcrun simctl launch "$udid" studio.sidex.player
for attempt in {1..250}; do
    if test -s "$result"; then
        cat "$result"
        xcrun simctl io "$udid" screenshot "$dest/$fixture.png"
        xcrun simctl terminate "$udid" studio.sidex.player
        grep -q '^PASS ' "$result" || return 1
        return 0
    fi
    sleep 1
done
echo "No playback report within 250 seconds" >&2
xcrun simctl terminate "$udid" studio.sidex.player || true
return 1
}

failed=0
check_playback online || failed=1
check_playback spider || failed=1
check_playback fullhd || failed=1
check_playback anime || failed=1
check_playback cinema || failed=1
check_playback detour || failed=1
check_playback robin || failed=1
# Optional AV1/Opus path. The iPhone simulator may lack an AV1 decoder.
(check_playback postal) || echo "::warning::Postal 1080p or alternate track unavailable on simulator"
exit "$failed"
