#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/build/WKViewportProbe"
mkdir -p "$dest"
app="$dest/WKViewportProbe.app"
mkdir -p "$app"
bundle="studio.sidex.wkviewportprobe"
xcode="$(python3 - <<'PY'
import glob, plistlib, re
paths = []
for path in glob.glob('/Applications/Xcode*.app'):
    try:
        version = plistlib.load(open(path+'/Contents/Info.plist','rb'))['CFBundleShortVersionString']
        paths.append((tuple(map(int,re.findall(r'\d+',version))),path))
    except (OSError, KeyError): pass
print(max(paths)[1] + '/Contents/Developer' if paths else '')
PY
)"
if [ -n "$xcode" ]; then export DEVELOPER_DIR="$xcode"; fi
xcodebuild -version | tee "$dest/xcode.txt"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -parse-as-library -O -sdk "$sdk" \
    -target "$(uname -m)-apple-ios16.0-simulator" -framework UIKit -framework WebKit \
    scripts/fixtures/WKViewportProbe.swift -o "$app/WKViewportProbe"
cp scripts/fixtures/WKViewportProbe-Info.plist "$app/Info.plist"
codesign --force --sign - "$app"
xcrun simctl list devices available --json > "$dest/devices.json"
udid="$(python3 - "$dest/devices.json" <<'PY'
import json,re,sys
entries=[]
for runtime,ds in json.load(open(sys.argv[1]))['devices'].items():
    if '.iOS-' not in runtime: continue
    ver=tuple(map(int,re.findall(r'\d+',runtime.split('.iOS-')[-1])))
    for d in ds:
        name=d['name']
        if d.get('isAvailable',True) and name.startswith('iPhone') and 'SE' not in name:
            entries.append((ver, ' Pro' in name and 'Max' not in name, d['udid']))
if not entries: sys.exit('No available notch iPhone simulator')
print(max(entries)[2])
PY
)"
xcrun simctl boot "$udid" || true
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$app"
data="$(xcrun simctl get_app_container "$udid" "$bundle" data)"
xcrun simctl launch "$udid" "$bundle"
last_stage=""
for attempt in {1..120}; do
    if test -s "$data/Documents/probe-error.txt"; then
        cp "$data/Documents/probe-error.txt" "$dest/error.txt"
        cat "$dest/error.txt"
        exit 1
    fi
    if test -s "$data/Documents/probe-stage.txt"; then
        stage="$(tr -d '\r\n' < "$data/Documents/probe-stage.txt")"
        if [[ "$stage" =~ ^[0-9][0-9]-[a-z-]+$ && "$stage" != "$last_stage" ]]; then
            xcrun simctl io "$udid" screenshot "$dest/$stage.png"
            printf '%s\n' "$stage" > "$data/Documents/probe-ack.txt"
            last_stage="$stage"
        fi
    fi
    if test -s "$data/Documents/probe-result.json"; then
        cp "$data/Documents/probe-result.json" "$dest/result.json"
        cp "$data/Documents/probe-steps.json" "$dest/steps.json"
        xcrun simctl terminate "$udid" "$bundle" || true
        break
    fi
    sleep 1
done
if ! test -s "$dest/result.json"; then
    cp "$data/Documents/probe-steps.json" "$dest/steps.json" 2>/dev/null || true
    echo "Probe did not complete before timeout"; exit 1
fi
python3 - "$dest/result.json" <<'PY'
import json,sys
result=json.load(open(sys.argv[1]))
for k,v in result.items():
    if k!='steps': print(f"{k}: {v}")
for step in result['steps']:
    wh=step['page']['w'], step['page']['h']
    print(f"{step['name']}: {step['orientation']} web={wh} adjusted={step['adjusted']} "
          f"policy={step['policy']} safeControls={step['controlsInsideSafeArea']}")
assert result['baselineReproduced'], "Fixture did not reproduce genuine WKWebView auto insets"
assert result['samePageDuringComparisons'], "The page changed while comparing APIs"
PY
