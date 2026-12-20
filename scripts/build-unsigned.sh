#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/build"
xcrun swiftc App/Model.swift App/Storefront.swift Tests/CoreChecks.swift -o "${TMPDIR:-/tmp}/sidex-core-checks"
"${TMPDIR:-/tmp}/sidex-core-checks" App/Resources/catalog.json
xcodebuild -project SidexPlayer.xcodeproj -scheme SidexPlayer -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$dest/Derived" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build
app="$dest/Derived/Build/Products/Release-iphoneos/SidexPlayer.app"
test -f "$app/SidexPlayer"; test -f "$app/catalog.json"
test "$(/usr/libexec/PlistBuddy -c 'Print :DTPlatformName' "$app/Info.plist")" = iphoneos
test ! -e "$app/embedded.mobileprovision"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
ditto "$app" "$stage/Payload/SidexPlayer.app"
(cd "$stage" && ditto -c -k --norsrc --keepParent Payload "$dest/SidexPlayer-unsigned.ipa")
unzip -tq "$dest/SidexPlayer-unsigned.ipa"
shasum -a 256 "$dest/SidexPlayer-unsigned.ipa"
