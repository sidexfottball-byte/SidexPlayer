#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/build/Simulator"; mkdir -p "$dest"
udid="$(xcrun simctl list devices available --json | python3 -c 'import json,sys; j=json.load(sys.stdin)["devices"]; print(next(d["udid"] for r in sorted(j,reverse=True) if ".iOS-" in r for d in j[r] if d["name"].startswith("iPhone") and d.get("isAvailable",True)))')"
xcrun simctl boot "$udid" || xcrun simctl bootstatus "$udid" -b
xcrun simctl bootstatus "$udid" -b
xcodebuild -project SidexPlayer.xcodeproj -scheme SidexPlayer -configuration Debug -destination "id=$udid" -derivedDataPath "$dest/Derived" build
xcrun simctl install "$udid" "$dest/Derived/Build/Products/Debug-iphonesimulator/SidexPlayer.app"
xcrun simctl launch "$udid" studio.sidex.player
sleep 5
xcrun simctl io "$udid" screenshot "$dest/catalog.png"
test -s "$dest/catalog.png"
xcrun simctl terminate "$udid" studio.sidex.player
