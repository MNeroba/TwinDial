#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/cache
stage=$(mktemp -d "${TMPDIR:-/tmp}/TwinDial.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/TwinDial.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -X Info.plist "$app/Contents/"
cp -X NOTICE LICENSE "$app/Contents/Resources/"
cp -X Tools/Update.sh "$app/Contents/Resources/"
swift -module-cache-path .build/cache Tools/Icon.swift Assets/TwinDial.png "$app/Contents/Resources/TwinDial.icns"
swiftc -j 3 -parse-as-library -O -swift-version 6 -target arm64-apple-macos14.0 -module-cache-path .build/cache Sources/*.swift -o "$app/Contents/MacOS/TwinDial"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
ditto -c -k --norsrc --keepParent "$app" .build/TwinDial.zip
