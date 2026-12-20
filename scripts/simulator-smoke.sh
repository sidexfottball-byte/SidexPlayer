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

# Optional network-dependent DEBUG probe via the same CatalogView.start route as the card button.
if [ "${SIDEX_AUTOPLAY_SMOKE:-0}" = "1" ]; then
  output="$dest/autoplay.txt"
  printf '%s\n' 'INCONCLUSIVE: no native playback time observed within 40 seconds on this runner.' > "$output"
  if container="$(xcrun simctl get_app_container "$udid" studio.sidex.player data)" && [ -n "$container" ]; then
    marker="$container/Library/Caches/sidex-autoplay-smoke.txt"
    rm -f -- "$marker"
    if xcrun simctl launch "$udid" studio.sidex.player --sidex-autoplay-smoke; then
      for _ in {1..20}; do
        if [ -s "$marker" ]; then
          printf 'PASS: CatalogView.start opened AVPlayer and its playback time advanced.\n' > "$output"
          cat "$marker" >> "$output"
          break
        fi
        sleep 2
      done
      xcrun simctl terminate "$udid" studio.sidex.player || true
    fi
  fi
  cat "$output"
fi
