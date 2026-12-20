#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/build"
xcrun swiftc App/Model.swift Tests/CoreChecks.swift -o "${TMPDIR:-/tmp}/sidex-core-checks"
"${TMPDIR:-/tmp}/sidex-core-checks" App/Resources/catalog.json
xcodebuild -project SidexPlayer.xcodeproj -scheme SidexPlayer -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$dest/Derived" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build
app="$dest/Derived/Build/Products/Release-iphoneos/SidexPlayer.app"
test -f "$app/SidexPlayer"; test -f "$app/catalog.json"
python3 - "$app" <<'PYTEST'
import json, sys
from pathlib import Path
root = Path(sys.argv[1])
assert json.loads((root / "catalog.json").read_text()) == []
assert not any(f.suffix.lower() in {".mp4",".m4v",".mov",".webm",".m3u8",".avi",".mkv",".jpg",".jpeg",".poster"}
               for f in root.rglob("*") if f.is_file())
assert not (root / "example-catalog.json").exists()
print("IPA app bundle: empty catalog and no bundled films, posters or demo.")
PYTEST
test "$(/usr/libexec/PlistBuddy -c 'Print :DTPlatformName' "$app/Info.plist")" = iphoneos
test ! -e "$app/embedded.mobileprovision"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
ditto "$app" "$stage/Payload/SidexPlayer.app"
(cd "$stage" && ditto -c -k --norsrc --keepParent Payload "$dest/SidexPlayer-unsigned.ipa")
unzip -tq "$dest/SidexPlayer-unsigned.ipa"
shasum -a 256 "$dest/SidexPlayer-unsigned.ipa"
