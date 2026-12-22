#!/bin/bash
# Real end-to-end simulator test. Requires a Mac with Xcode, an iPhone runtime,
# XcodeGen, and Python 3; creates and deletes only its own temporary simulator.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
ARTIFACTS="$ROOT/voice-studio-ui-artifacts"
mkdir -p "$ARTIFACTS"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/sidex-voice-studio-XXXXXX")"
UDID=""
cleanup() {
  if [ -n "$UDID" ]; then
    xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
    xcrun simctl delete "$UDID" >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT
xcodegen generate

# Choose the newest available runtime and an actual supported iPhone device.
read -r RUNTIME DEVICE_TYPE < <(xcrun simctl list -j | python3 -c '
import json, sys
d = json.load(sys.stdin)
runtimes = sorted(
    [r for r in d["runtimes"] if r.get("isAvailable") and "iOS-" in r["identifier"]],
    key=lambda r: tuple(int(x) for x in r["version"].split(".")), reverse=True)
for runtime in runtimes:
    devices = [x for x in d["devices"].get(runtime["identifier"], []) if
               x.get("isAvailable") and x["name"].startswith("iPhone") and x.get("deviceTypeIdentifier")]
    if devices:
        preferred = [x for x in devices if "Pro" in x["name"] and "Max" not in x["name"]]
        print(runtime["identifier"], (preferred or devices)[-1]["deviceTypeIdentifier"])
        break
else:
    raise SystemExit("No supported iPhone simulator/runtime")
')
UDID="$(xcrun simctl create "SIDEX Voice Studio QA" "$DEVICE_TYPE" "$RUNTIME")"
xcrun simctl boot "$UDID"
xcrun simctl bootstatus "$UDID" -b
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryLevel 100 --cellularBars 4
xcodebuild -project SidexPlayer.xcodeproj -scheme VoiceStudioQA -configuration Debug \
  -destination "id=$UDID" -derivedDataPath "$WORK/build" \
  CODE_SIGNING_ALLOWED=NO -parallel-testing-enabled NO build-for-testing 2>&1 | tee "$ARTIFACTS/build.log"

xcrun simctl install "$UDID" "$WORK/build/Build/Products/Debug-iphonesimulator/SidexPlayer.app"
CONTAINER="$(xcrun simctl get_app_container "$UDID" com.sidex.player data)"
export WORK CONTAINER ARTIFACTS

# Seed a real local media-library item, NOT app's placeholder demo mode.
# Only this freshly created simulator is touched. Deterministic generated PCM has
# low/high transients so audible processing should change the samples.
python3 - <<'PY'
import os, json, math, struct, wave, hashlib
from pathlib import Path
p = Path(os.environ["CONTAINER"]) / "Documents"
media = p / "Media"
media.mkdir(parents=True, exist_ok=True)
original = media / "qa-beatbox-original.wav"
rate = 44100
frames = 36 * rate
with wave.open(str(original), "wb") as w:
    w.setparams((1, 2, rate, frames, "NONE", "not compressed"))
    output = bytearray()
    for i in range(frames):
        t = i / rate
        phase = (t * 3) % 1
        kick = math.exp(-phase*9) * math.sin(2*math.pi*85*t)
        hat = math.exp(-phase*20) * math.sin(2*math.pi*6500*t)
        value = int(32767 * (0.53*kick + .08*hat + .07*math.sin(2*math.pi*440*t)))
        output += struct.pack("<h", value)
    w.writeframes(output)
fixture = {"id":"1C4E9AB6-57C4-41A4-9C9C-385D05618A01",
           "title":"Проверка голоса","fileName":original.name,
           "kind":"voice","dateAdded":700000000.0,"duration":36.0}
(p / "library.json").write_text(json.dumps({"tracks":[fixture],"playlists":[]},ensure_ascii=False))
(Path(os.environ["WORK"]) / "source.sha256").write_text(hashlib.sha256(original.read_bytes()).hexdigest())
PY

# Xcode installs the built app without clearing its data. Disable parallel runs
# so XCTest uses the exact simulator seeded above rather than a clone.
set +e
xcodebuild -project SidexPlayer.xcodeproj -scheme VoiceStudioQA -configuration Debug \
  -destination "id=$UDID" -derivedDataPath "$WORK/build" \
  -resultBundlePath "$WORK/VoiceStudio.xcresult" \
  -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1 \
  CODE_SIGNING_ALLOWED=NO test-without-building 2>&1 | tee "$ARTIFACTS/test.log"
RESULT=${PIPESTATUS[0]}
set -e

if [ -d "$WORK/VoiceStudio.xcresult" ]; then
  xcrun xcresulttool export attachments --path "$WORK/VoiceStudio.xcresult" \
    --output-path "$ARTIFACTS/attachments"
  python3 - <<'PY'
import json, os, shutil
from pathlib import Path
root = Path(os.environ["ARTIFACTS"])
folder = root / "attachments"
manifest = folder / "manifest.json"
if manifest.exists():
    def walk(v):
        if isinstance(v, dict):
            yield v
            for x in v.values(): yield from walk(x)
        elif isinstance(v, list):
            for x in v: yield from walk(x)
    for record in walk(json.loads(manifest.read_text())):
        name = record.get("suggestedHumanReadableName", "")
        file = record.get("exportedFileName", "")
        for prefix in ("00-context-menu","01-voice-studio-overview","02-voice-studio-effects","03-voice-studio-saved-copy","04-voice-studio-advanced"):
            if prefix in name and file.endswith(".png") and (folder/file).is_file():
                shutil.copyfile(folder/file, root/(prefix+".png"))
PY
fi
CONTAINER="$(xcrun simctl get_app_container "$UDID" com.sidex.player data)"
if [ -f "$CONTAINER/Documents/voice-qa.log" ]; then
  cp "$CONTAINER/Documents/voice-qa.log" "$ARTIFACTS/timings.txt"
  cat "$ARTIFACTS/timings.txt"
fi
if [ "$RESULT" -ne 0 ]; then
  xcrun simctl io "$UDID" screenshot "$ARTIFACTS/failure-screen.png" || true
  exit "$RESULT"
fi

# Re-read the current container path: ensure reinstall/relaunch persistence was
# actually exercised. Check that the input's content is byte-identical.
CONTAINER="$(xcrun simctl get_app_container "$UDID" com.sidex.player data)"
export CONTAINER
python3 - <<'PY' | tee "$ARTIFACTS/persistence.txt"
import json, os, hashlib, subprocess, wave, array
from pathlib import Path
p = Path(os.environ["CONTAINER"]) / "Documents"
tracks = json.loads((p/"library.json").read_text())["tracks"]
trace=(Path(os.environ["ARTIFACTS"])/"timings.txt").read_text().splitlines()
assert len([l for l in trace if "wet.clock" in l]) >= 2, "Two wet auditions did not advance their hardware playback clock"
assert any("advanced.open" in l for l in trace), "No actual disclosure tap"
assert any("dry.play" in l for l in trace), "No original audition"
assert len(tracks)==2, f"Expected exactly two recordings, got {len(tracks)}"
original = next(t for t in tracks if t["id"].lower()=="1c4e9ab6-57c4-41a4-9c9c-385d05618a01")
copy = next(t for t in tracks if t is not original)
src = p/"Media"/original["fileName"]
dst = p/"Media"/copy["fileName"]
assert original["title"]=="Проверка голоса"
assert copy["title"] != original["title"]
assert copy["id"] != original["id"] and copy["kind"] == original["kind"] == "voice"
assert src != dst and dst.suffix.lower()==".wav" and dst.exists()
assert hashlib.sha256(src.read_bytes()).hexdigest()==(Path(os.environ["WORK"])/"source.sha256").read_text()
assert copy["duration"] >= 35.9
# Apple's afconvert handles both PCM and float WAV. Decode before checking
# actual samples rather than relying on a changed header/hash alone.
decoded = Path(os.environ["WORK"])/"decoded.wav"
subprocess.run(["afconvert","-f","WAVE","-d","LEI16",str(dst),str(decoded)], check=True)
with wave.open(str(src), "rb") as a, wave.open(str(decoded), "rb") as b:
    assert a.getframerate() == b.getframerate(), "Unexpected rate change"
    assert a.getnchannels() == b.getnchannels(), "Unexpected channel change"
    aa = array.array("h", a.readframes(a.getnframes()))
    bb = array.array("h", b.readframes(b.getnframes()))
assert len(bb) >= int(len(aa)*.985), "Output audio truncated"
assert max(abs(i) for i in bb)>100, "Output audio silent"
assert max(abs(i) for i in bb)<32767, "Processed output clipped"
rms_delta = (sum((a-b)**2 for a,b in zip(aa,bb))/min(len(aa),len(bb)))**.5
assert rms_delta > 10, "No meaningful audio sample change"
print("PASS: original hash preserved; unique persisted voice WAV; output decodes; duration preserved; nonzero changed samples; sample peaks below clipping.")
print(f"{copy['title']} | {copy['duration']:.3f}s | RMS sample delta={rms_delta:.1f}")
PY
