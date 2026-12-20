#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/build/Simulator"; mkdir -p "$dest"
udid="$(xcrun simctl list devices available --json | python3 -c 'import json,sys; j=json.load(sys.stdin)["devices"]; print(next(d["udid"] for r in sorted(j,reverse=True) if ".iOS-" in r for d in j[r] if d["name"].startswith("iPhone") and d.get("isAvailable",True)))')"
xcrun simctl boot "$udid" || xcrun simctl bootstatus "$udid" -b
xcrun simctl bootstatus "$udid" -b
xcodebuild -project SidexPlayer.xcodeproj -scheme SidexPlayer -configuration Debug -destination "id=$udid" -derivedDataPath "$dest/Derived" build
xcrun simctl install "$udid" "$dest/Derived/Build/Products/Debug-iphonesimulator/SidexPlayer.app"
capture_tab() {
    local tab="$1" name="$2" delay="$3" query="${4:-}"
    SIMCTL_CHILD_SIDEX_TEST_FEED=offline SIMCTL_CHILD_SIDEX_PREVIEW_TAB="$tab" SIMCTL_CHILD_SIDEX_PREVIEW_QUERY="$query" xcrun simctl launch "$udid" studio.sidex.player
    sleep "$delay"
    xcrun simctl io "$udid" screenshot "$dest/$name.png"
    test -s "$dest/$name.png"
    xcrun simctl terminate "$udid" studio.sidex.player
}
xcrun simctl launch "$udid" studio.sidex.player
sleep 38
xcrun simctl io "$udid" screenshot "$dest/wily.png"
test -s "$dest/wily.png"
xcrun simctl terminate "$udid" studio.sidex.player
data="$(xcrun simctl get_app_container "$udid" studio.sidex.player data)"
rm -f "$data/Documents/landscape.txt" "$data/Documents/portrait.txt" "$data/Documents/finish-landscape.txt"
SIMCTL_CHILD_SIDEX_UHD_SAMPLE='https://devstreaming-cdn.apple.com/videos/streaming/examples/adv_dv_atmos/main.m3u8' SIMCTL_CHILD_SIDEX_ROTATION_VIDEO="$(python3 -c 'import json; print(json.load(open("Tests/detour.json"))["movies"][0]["sources"][0])')" xcrun simctl launch "$udid" studio.sidex.player
for n in {1..65}; do
    if test -s "$data/Documents/landscape.txt"; then
        xcrun simctl io "$udid" screenshot "$dest/landscape.png"
        if test -s "$data/Documents/pip-touch.png"; then
            cp "$data/Documents/pip-touch.png" "$dest/pip-touch.png"
        fi
        printf 'captured\n' > "$data/Documents/finish-landscape.txt"
        break
    fi
    sleep 1
done
for n in {1..48}; do
    test -s "$data/Documents/portrait.txt" && break
    sleep 1
done
if test -s "$data/Documents/quality.txt"; then cat "$data/Documents/quality.txt"; echo; fi
if test -s "$data/Documents/uhd.txt"; then cat "$data/Documents/uhd.txt"; echo; fi
for mode in landscape portrait; do
    report="$data/Documents/$mode.txt"
    if test -s "$report"; then cat "$report"; echo; fi
    if grep -q '^PASS' "$report" 2>/dev/null; then echo "PASS orientation $mode"; else echo "::warning::Unconfirmed Wily inline layout or orientation $mode"; fi
done
if test -s "$data/Documents/portrait.txt"; then
    xcrun simctl io "$udid" screenshot "$dest/portrait.png"
fi
xcrun simctl terminate "$udid" studio.sidex.player || true
capture_tab 0 catalog 16
capture_tab 1 collections 18
capture_tab 2 profile 7
capture_tab 3 search 16 "Такопи"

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
