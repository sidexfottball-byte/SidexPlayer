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

# DEBUG-only controls, never substituted for a requested film in Release.
probe_playback() {
  local mode="$1" deadline="$2" marker="$3" output="$4"
  printf '%s\n' "INCONCLUSIVE: no native playback time observed ($mode)." > "$output"
  if container="$(xcrun simctl get_app_container "$udid" studio.sidex.player data)" && [ -n "$container" ]; then
    marker="$container/Library/Caches/$marker"
    rm -f -- "$marker"
    if xcrun simctl launch "$udid" studio.sidex.player "$mode"; then
      for ((i=0;i<deadline;i++)); do
        if [ -s "$marker" ]; then
          printf 'PASS: native AVPlayer playback time advanced (%s).\n' "$mode" > "$output"
          cat "$marker" >> "$output"
          break
        fi
        sleep 2
      done
      xcrun simctl terminate "$udid" studio.sidex.player || true
    fi
  fi
  cat "$output"
}
if [ "${SIDEX_AUTOPLAY_SMOKE:-0}" = "1" ]; then
  probe_playback '--sidex-local-smoke' 9 sidex-local-smoke.txt "$dest/local-playback.txt"
  probe_playback '--sidex-autoplay-smoke' 24 sidex-autoplay-smoke.txt "$dest/autoplay.txt"
fi
